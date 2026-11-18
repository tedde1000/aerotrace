#include "solver/run.hpp"

#include <algorithm>
#include <cmath>
#include <exception>
#include <filesystem>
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

/// In "auto" mode the case must hold the values the core derived for the mesh, as aero_meshing_prepare recorded
/// them in mesh-inputs.json beside the mesh (D-025, m4-closeout.md section 3). Throws before anything is written.
void check_auto_reference(const Case& value, const std::string& meshPath) {
    if (value.reference.mode != ReferenceMode::Auto) return;
    std::string directory = fs::u8path(meshPath).parent_path().u8string();
    if (directory.empty()) directory = ".";
    const std::string file = join_path(directory, "mesh-inputs.json");
    if (!file_exists(file)) {
        fail(AERO_ERR_INVALID_CASE,
             "The case's reference values are in \"auto\" mode, but the mesh " + meshPath +
                 " has no mesh-inputs.json beside it, so it was not made by AeroTrace and there is nothing to check "
                 "the reference values against. Use manual reference values for this mesh.");
    }
    json record;
    try {
        record = parse_json(read_file(file).c_str(), "mesh-inputs.json");
    } catch (const Error& e) {
        if (e.code() != AERO_ERR_INVALID_JSON) throw;  // an unreadable file stays AERO_ERR_IO (review, session 17)
        fail(AERO_ERR_FORMAT, file + " cannot be read: " + e.what());
    }
    const json& madeCase = record_object(record, "case", file, "");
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
    const json& domain = record_object(record, "domain", file, "");
    const json& derived = record_object(domain, "reference", file, "domain");
    const double length = record_number(derived, "length", file, "domain.reference");
    const auto origin = derived.find("momentOrigin");
    if (origin == derived.end() || !origin->is_array() || origin->size() != 3 ||
        !std::all_of(origin->begin(), origin->end(), [](const json& n) { return n.is_number(); })) {
        fail(AERO_ERR_FORMAT, file + " has no three numbers at domain.reference.momentOrigin.");
    }
    const Vec3 expectedOrigin{(*origin)[0].get<double>(), (*origin)[1].get<double>(), (*origin)[2].get<double>()};
    const bool frontal = value.reference.areaKind == "frontal";
    const double area = record_number(domain, frontal ? "frontalArea" : "planformArea", file, "domain");

    const ReferenceValues& ref = value.reference;
    if (same_value(ref.length, length, length) && same_value(ref.area, area, length) &&
        same_value(ref.momentOrigin.x, expectedOrigin.x, length) &&
        same_value(ref.momentOrigin.y, expectedOrigin.y, length) &&
        same_value(ref.momentOrigin.z, expectedOrigin.z, length)) {
        return;
    }
    fail(AERO_ERR_INVALID_CASE,
         "The case's reference values (length " + format_number(ref.length) + " m, area " + format_number(ref.area) +
             " m^2, moment origin " + vec_text(ref.momentOrigin) + " m) differ from the ones the core derived for the "
             "mesh in \"auto\" mode (length " + format_number(length) + " m, " + (frontal ? "frontal" : "planform") +
             " area " + format_number(area) + " m^2, moment origin " + vec_text(expectedOrigin) + " m; " + file +
             "). Copy aero_domain_json's \"reference\" into the case, or switch to manual reference values.");
}

} // namespace

void require_run_directory(const std::string& runDir) {
    if (!directory_exists(runDir)) fail(AERO_ERR_IO, "The run directory " + runDir + " does not exist.");
}

void prepare_run(const Case& value, const std::string& meshPath, const std::string& runDir) {
    if (runDir.empty()) fail(AERO_ERR_INVALID_ARGUMENT, "The run directory must not be empty.");
    const FlowState flow = flow_state(value);
    const std::string config = su2_config(value, flow, su2_files::kMesh);  // validates the case first
    if (!file_exists(meshPath)) {
        fail(AERO_ERR_IO,
             "The mesh file " + meshPath + " does not exist; generate the mesh before preparing the solver.");
    }
    check_auto_reference(value, meshPath);  // D-025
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
    write_file(join_path(runDir, su2_files::kRunInputs), dump_json_pretty(inputs) + "\n");
}

} // namespace aero
