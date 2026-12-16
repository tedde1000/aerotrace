#include "meshing/mesh_job.hpp"

#include <filesystem>
#include <string>
#include <system_error>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "meshing/gmsh_script.hpp"
#include "meshing/mesh_names.hpp"

namespace aero {
namespace {

namespace fs = std::filesystem;

bool entry_exists(const fs::path& path) {
    std::error_code error;
    return fs::exists(fs::symlink_status(path, error));
}

} // namespace

json mesh_job_spec(const std::string& workDirectory, const MeshPlan& plan, const Tools& tools) {
    return make_job_spec("gmsh", tools.gmsh,
                         {mesh_files::kScript, "-nt", std::to_string(plan.threads), "-log", mesh_files::kLog, "-"},
                         workDirectory, {}, mesh_files::kOutput, {{"mesh", mesh_files::kMesh}});
}

json prepare_mesh_directory(const std::string& workDirectory) {
    ensure_directory(workDirectory);
    std::vector<std::string> present;
    for (const char* name : {mesh_files::kMesh, mesh_files::kLog, mesh_files::kOutput}) {
        if (entry_exists(fs::u8path(join_path(workDirectory, name)))) present.emplace_back(name);
    }
    if (!present.empty() && !file_exists(join_path(workDirectory, mesh_files::kInputs))) {
        fail(AERO_ERR_IO, "The work directory already contains " + join_path(workDirectory, present.front()) +
                              " but no " + mesh_files::kInputs +
                              ", so AeroCore did not put it there. Move it away or choose another work "
                              "directory: AeroCore does not delete files it did not write.");
    }
    json removed = json::array();
    for (const std::string& name : present) {
        const fs::path path = fs::u8path(join_path(workDirectory, name));
        std::error_code error;
        fs::remove(path, error);
        if (error) {
            fail(AERO_ERR_IO, "Could not remove the output of an earlier mesh run " + path.u8string() + ": " +
                                  error.message() + ".");
        }
        removed.push_back(name);
    }
    return removed;
}

void write_mesh_inputs(const std::string& workDirectory, const Case& value, const DomainInfo& domain,
                       const MeshPlan& plan, const json& surface, const json& previousOutputsRemoved) {
    json inputs = json::object();
    // The body is meshed in the model frame (D-032); a record without this key is from
    // before that change, when the rotation was meshed.
    inputs["meshFrame"] = "model";
    inputs["case"] = case_to_json(value);
    inputs["surface"] = surface;
    inputs["domain"] = domain_to_json(domain);
    inputs["plan"] = plan_to_json(plan);
    inputs["previousOutputsRemoved"] = previousOutputsRemoved;
    write_file(join_path(workDirectory, mesh_files::kScript), gmsh_script(plan));
    write_file(join_path(workDirectory, mesh_files::kInputs), dump_json_pretty(inputs));
}

} // namespace aero
