#include "solver/run.hpp"

#include <exception>
#include <filesystem>
#include <system_error>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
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
