#include "solver/run.hpp"

#include <algorithm>
#include <cmath>
#include <exception>
#include <filesystem>
#include <optional>
#include <string>
#include <system_error>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "common/text.hpp"
#include "solver/su2_config.hpp"

namespace aero {
namespace {

namespace fs = std::filesystem;

// Files an earlier SU2 run may have left in the directory.
const char* const kRunOutputs[] = {su2_files::kLog,     su2_files::kHistory, su2_files::kForces,
                                   su2_files::kVolume,  su2_files::kSurface, su2_files::kRestart};

/// True for anything at `path`, including a dangling symbolic link.
bool entry_exists(const fs::path& path) {
    std::error_code error;
    const fs::file_status status = fs::symlink_status(path, error);
    return status.type() != fs::file_type::not_found && status.type() != fs::file_type::none;
}

bool is_link(const fs::path& path) {
    std::error_code error;
    return fs::is_symlink(fs::symlink_status(path, error));
}

void remove_entry(const fs::path& path, const std::string& what) {
    std::error_code error;
    fs::remove(path, error);
    if (error) {
        fail(AERO_ERR_IO, "Could not remove " + what + " " + path.u8string() + ": " + error.message() + ".");
    }
}

/// Whether the previous preparation of `runDir` copied the mesh (run-inputs.json).
bool mesh_was_copied_before(const std::string& runDir) {
    const std::string path = join_path(runDir, su2_files::kRunInputs);
    if (!file_exists(path)) return false;
    try {
        const json inputs = parse_json(read_file(path).c_str(), "run-inputs.json");
        return inputs.is_object() && inputs.value("meshInRunDirectory", std::string()) == "copy";
    } catch (const std::exception&) {
        return false;  // unreadable: do not assume the file is ours
    }
}

/// Fails before anything is changed if preparing would delete a mesh.su2 that AeroCore
/// did not put there, for example one the mesher wrote into the same directory.
void check_mesh_target(const std::string& meshPath, const std::string& runDir) {
    const std::string targetPath = join_path(runDir, su2_files::kMesh);
    const fs::path target = fs::u8path(targetPath);
    std::error_code error;
    if (!entry_exists(target) || fs::equivalent(fs::u8path(meshPath), target, error)) return;
    if (is_link(target) || mesh_was_copied_before(runDir)) return;
    fail(AERO_ERR_IO, "The run directory already contains a different mesh file, " + targetPath +
                          ". Move it away or choose another run directory: AeroCore does not delete a mesh it "
                          "did not put there.");
}

json remove_previous_outputs(const std::string& runDir) {
    json removed = json::array();
    for (const char* name : kRunOutputs) {
        const fs::path path = fs::u8path(join_path(runDir, name));
        if (!entry_exists(path)) continue;
        remove_entry(path, "the output of an earlier run");
        removed.push_back(name);
    }
    return removed;
}

/// Makes the mesh available as runDir/mesh.su2 and returns how. Replaces only a link or
/// a copy of an earlier preparation (check_mesh_target ran first); a replaced copy is
/// listed in `removed`.
const char* place_mesh(const std::string& meshPath, const std::string& runDir, json& removed) {
    const std::string targetPath = join_path(runDir, su2_files::kMesh);
    const fs::path mesh = fs::u8path(meshPath);
    const fs::path target = fs::u8path(targetPath);
    std::error_code error;
    if (fs::equivalent(mesh, target, error)) {
        // Already there: the mesher wrote it here, or an earlier preparation linked it.
        return is_link(target) ? "symbolicLink" : "original";
    }
    if (entry_exists(target)) {
        const bool link = is_link(target);
        remove_entry(target, link ? "the mesh link of an earlier preparation" : "the mesh copy of an earlier preparation");
        if (!link) removed.push_back(su2_files::kMesh);
    }
    error.clear();
    fs::create_symlink(mesh, target, error);
    if (!error) return "symbolicLink";
    error.clear();
    fs::copy_file(mesh, target, error);
    if (error) {
        fail(AERO_ERR_IO, "Could not make the mesh available in the run directory as " + targetPath + ": " +
                              error.message() + ".");
    }
    return "copy";
}

// ---- D-025: reference values in "auto" mode are checked against the mesh's record

/// A number at `key` of `object`, or AERO_ERR_FORMAT naming the file and the key.
double record_number(const json& object, const char* key, const std::string& file, const std::string& path) {
    const auto it = object.is_object() ? object.find(key) : object.end();
    if (it == object.end() || !it->is_number()) {
        fail(AERO_ERR_FORMAT, file + " has no number at " + path + "." + key + ".");
    }
    return it->get<double>();
}

const json& record_object(const json& object, const char* key, const std::string& file, const std::string& path) {
    const auto it = object.is_object() ? object.find(key) : object.end();
    if (it == object.end() || !it->is_object()) fail(AERO_ERR_FORMAT, file + " has no object at " + path + "." + key + ".");
    return *it;
}

bool same_value(double a, double b, double length) {
    return std::fabs(a - b) <= 1e-9 * std::max({std::fabs(a), std::fabs(b), std::fabs(length)});
}

std::string vec_text(const Vec3& v) {
    return "(" + format_number(v.x) + ", " + format_number(v.y) + ", " + format_number(v.z) + ")";
}

/// mesh-inputs.json beside the mesh, as aero_meshing_prepare wrote it.
struct MeshRecord {
    std::string file;
    bool present = false;  ///< read and parsed as JSON
    json data;
};

/// Reads the record once. In "auto" mode a missing record is refused, one that is not
/// JSON is AERO_ERR_FORMAT and one that cannot be read stays AERO_ERR_IO (D-025). In
/// "manual" mode a missing or unreadable record counts as none: manual mode never read
/// the file before D-032, so an error here would refuse runs that work.
MeshRecord read_mesh_record(const Case& value, const std::string& meshPath) {
    MeshRecord record;
    std::string directory = fs::u8path(meshPath).parent_path().u8string();
    if (directory.empty()) directory = ".";
    record.file = join_path(directory, "mesh-inputs.json");
    const bool automatic = value.reference.mode == ReferenceMode::Auto;
    if (!file_exists(record.file)) {
        if (automatic) {
            fail(AERO_ERR_INVALID_CASE,
                 "The case's reference values are in \"auto\" mode, but the mesh " + meshPath +
                     " has no mesh-inputs.json beside it, so it was not made by AeroTrace and there is nothing to "
                     "check the reference values against. Use manual reference values for this mesh.");
        }
        return record;
    }
    try {
        record.data = parse_json(read_file(record.file).c_str(), "mesh-inputs.json");
    } catch (const Error& e) {
        if (!automatic) return record;
        if (e.code() != AERO_ERR_INVALID_JSON) throw;  // an unreadable file stays AERO_ERR_IO (review, session 17)
        fail(AERO_ERR_FORMAT, record.file + " cannot be read: " + e.what());
    }
    record.present = true;
    return record;
}

bool three_numbers(const json& value) {
    return value.is_array() && value.size() == 3 &&
           std::all_of(value.begin(), value.end(), [](const json& n) { return n.is_number(); });
}

Vec3 to_vec3(const json& value) { return {value[0].get<double>(), value[1].get<double>(), value[2].get<double>()}; }

/// "meshFrame": "model": the body was meshed without its rotation (D-032).
bool in_model_frame(const json& record) {
    const auto it = record.find("meshFrame");
    return it != record.end() && it->is_string() && it->get<std::string>() == "model";
}

/// D-032: a record without "meshFrame" is from before the rotation became a flow angle,
/// when the body was meshed with its rotation. Such a mesh is refused when its own case
/// had a rotation; one made at rotation 0 is the same body as today's and is used.
void check_mesh_frame(const Case& value, const MeshRecord& record, const std::string& meshPath) {
    if (!record.present || !record.data.is_object() || in_model_frame(record.data)) return;
    const json* rotation = nullptr;
    const auto madeCase = record.data.find("case");
    if (madeCase != record.data.end() && madeCase->is_object()) {
        const auto geometry = madeCase->find("geometry");
        if (geometry != madeCase->end() && geometry->is_object()) {
            const auto found = geometry->find("rotationDeg");
            if (found != geometry->end()) rotation = &*found;
        }
    }
    if (rotation == nullptr || !three_numbers(*rotation)) {
        if (value.reference.mode != ReferenceMode::Auto) return;  // manual mode: counts as no record
        fail(AERO_ERR_FORMAT, record.file + " has no three numbers at case.geometry.rotationDeg.");
    }
    GeometryPlacement made;
    made.rotationDeg = to_vec3(*rotation);
    if (!has_rotation(made)) return;
    fail(AERO_ERR_INVALID_CASE,
         "The mesh " + meshPath + " was made with the rotation " + vec_text(made.rotationDeg) +
             " deg applied to the body (" + record.file +
             " has no \"meshFrame\": \"model\"). AeroTrace now meshes the body unrotated and turns the flow "
             "instead (D-032), so this mesh does not fit: mesh again.");
}

/// In "auto" mode the case must hold the values the core derived for the mesh, as aero_meshing_prepare recorded
/// them in mesh-inputs.json beside the mesh (D-025, m4-closeout.md section 3). The moment origin is compared in the
/// model frame: the case's (wind axes) mapped back with W^-1 against the record's domain.reference.momentOriginModel,
/// or, in a record from before D-032 (made at rotation 0, check_mesh_frame), its domain.reference.momentOrigin.
/// Returns that recorded model-frame origin. Throws before anything is written.
Vec3 check_auto_reference(const Case& value, const MeshRecord& record, const std::string& meshPath) {
    const std::string& file = record.file;
    const json& madeCase = record_object(record.data, "case", file, "");
    const json& madeReference = record_object(madeCase, "reference", file, "case");
    const auto mode = madeReference.find("mode");
    if (mode == madeReference.end() || !mode->is_string()) {
        fail(AERO_ERR_FORMAT, file + " has no text at case.reference.mode.");
    }
    if (mode->get<std::string>() != "auto") {
        fail(AERO_ERR_INVALID_CASE,
             "The case's reference values are in \"auto\" mode, but the mesh " + meshPath +
                 " was made with manual reference values (" + file +
                 "). Make the mesh again in auto mode, or switch the case to manual reference values.");
    }
    const json& domain = record_object(record.data, "domain", file, "");
    const json& derived = record_object(domain, "reference", file, "domain");
    const double length = record_number(derived, "length", file, "domain.reference");
    const char* originKey = in_model_frame(record.data) ? "momentOriginModel" : "momentOrigin";
    const auto origin = derived.find(originKey);
    if (origin == derived.end() || !three_numbers(*origin)) {
        fail(AERO_ERR_FORMAT, file + " has no three numbers at domain.reference." + originKey + ".");
    }
    const Vec3 expectedModel = to_vec3(*origin);
    const bool frontal = value.reference.areaKind == "frontal";
    const double area = record_number(domain, frontal ? "frontalArea" : "planformArea", file, "domain");

    const ReferenceValues& ref = value.reference;
    const bool rotated = has_rotation(value.geometry);
    const Vec3 caseModel = rotated ? wind_to_mesh_matrix(value.geometry).transform_point(ref.momentOrigin)
                                   : ref.momentOrigin;
    if (same_value(ref.length, length, length) && same_value(ref.area, area, length) &&
        same_value(caseModel.x, expectedModel.x, length) && same_value(caseModel.y, expectedModel.y, length) &&
        same_value(caseModel.z, expectedModel.z, length)) {
        return expectedModel;
    }
    const Vec3 expected = rotated ? mesh_to_wind_matrix(value.geometry).transform_point(expectedModel) : expectedModel;
    fail(AERO_ERR_INVALID_CASE,
         "The case's reference values (length " + format_number(ref.length) + " m, area " + format_number(ref.area) +
             " m^2, moment origin " + vec_text(ref.momentOrigin) + " m) differ from the ones the core derived for the "
             "mesh in \"auto\" mode (length " + format_number(length) + " m, " + (frontal ? "frontal" : "planform") +
             " area " + format_number(area) + " m^2, moment origin " + vec_text(expected) + " m; " + file +
             "). Copy aero_domain_json's \"reference\" into the case, or switch to manual reference values.");
}

} // namespace

void require_run_directory(const std::string& runDir) {
    if (!directory_exists(runDir)) fail(AERO_ERR_IO, "The run directory " + runDir + " does not exist.");
}

void prepare_run(const Case& value, const std::string& meshPath, const std::string& runDir) {
    if (runDir.empty()) fail(AERO_ERR_INVALID_ARGUMENT, "The run directory must not be empty.");
    const FlowState flow = flow_state(value);
    std::string config = su2_config(value, flow, su2_files::kMesh);  // validates the case first
    if (!file_exists(meshPath)) {
        fail(AERO_ERR_IO,
             "The mesh file " + meshPath + " does not exist; generate the mesh before preparing the solver.");
    }
    const MeshRecord record = read_mesh_record(value, meshPath);
    check_mesh_frame(value, record, meshPath);  // D-032
    std::optional<Vec3> recordedOrigin;
    if (value.reference.mode == ReferenceMode::Auto) recordedOrigin = check_auto_reference(value, record, meshPath);
    const bool rotated = has_rotation(value.geometry);
    if (rotated) {
        // D-032: the mesh holds the body unrotated, so SU2 gets the free stream turned by R^T and the moment
        // origin in the mesh frame: the record's own value in auto mode (digit for digit the alpha path's),
        // W^-1 of the case's in manual mode.
        const MeshFlow seen = mesh_flow(value);
        MeshFrameInputs meshInputs;
        meshInputs.velocity = seen.direction * flow.speed;
        meshInputs.alphaDeg = seen.alphaDeg;
        meshInputs.betaDeg = seen.betaDeg;
        meshInputs.momentOrigin = recordedOrigin ? *recordedOrigin
                                                 : wind_to_mesh_matrix(value.geometry).transform_point(
                                                       value.reference.momentOrigin);
        config = su2_config(value, flow, meshInputs, su2_files::kMesh);
    }
    const std::string mesh = absolute_path(meshPath);
    ensure_directory(runDir);
    check_mesh_target(mesh, runDir);
    json removed = remove_previous_outputs(runDir);
    const char* placement = place_mesh(mesh, runDir, removed);
    write_file(join_path(runDir, su2_files::kConfig), config);
    write_file(join_path(runDir, su2_files::kCaseSnapshot), dump_json_pretty(case_to_json(value)) + "\n");

    json inputs = json::object();
    inputs["engine"] = "su2";
    inputs["mesh"] = mesh;
    inputs["meshInRunDirectory"] = placement;
    inputs["previousOutputsRemoved"] = std::move(removed);
    inputs["flow"] = flow_state_to_json(value, flow);
    if (rotated) inputs["meshToWind"] = mesh_to_wind_json(value.geometry);  // D-032: results and forces turn by it
    write_file(join_path(runDir, su2_files::kRunInputs), dump_json_pretty(inputs) + "\n");
}

} // namespace aero
