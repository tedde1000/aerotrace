#include <doctest/doctest.h>

#include <filesystem>
#include <string>

#include "../test_support.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "meshing/gmsh_script.hpp"
#include "meshing/mesh_job.hpp"
#include "meshing/mesh_names.hpp"
#include "meshing/mesh_plan.hpp"
#include "meshing_test_support.hpp"
#include "model/tools.hpp"

using namespace aero;
using namespace meshing_test;

namespace {

namespace fs = std::filesystem;

/// A fresh, empty directory under the test scratch directory.
std::string fresh_directory(const std::string& name) {
    const std::string path = join_path(join_path(test_tmp_dir(), "meshing"), name);
    std::error_code error;
    fs::remove_all(fs::u8path(path), error);
    return path;
}

Tools wrapper_tools() {
    return parse_tools(R"({"gmsh":["/usr/bin/python3","-I","/opt/aerotrace/gmsh-run.py"],"threads":8})");
}

} // namespace

TEST_CASE("job spec runs the script in the work directory") {
    const Case value = tracer_case();
    const MeshPlan plan = plan_mesh(wing_domain(value), value, 8);
    const json job = mesh_job_spec("/abs/work dir", plan, wrapper_tools());
    std::string keys;
    for (const auto& item : job.items()) keys += item.key() + ",";
    CHECK(keys == "tool,executable,arguments,workingDirectory,environment,log,outputs,");
    CHECK(job["tool"] == "gmsh");
    CHECK(job["executable"] == "/usr/bin/python3");
    CHECK(job["arguments"] ==
          json::parse(R"(["-I","/opt/aerotrace/gmsh-run.py","domain.geo","-nt","8","-log","gmsh.log","-"])"));
    CHECK(job["workingDirectory"] == "/abs/work dir");
    CHECK(job["environment"] == json::object());
    CHECK(job["log"] == "gmsh-output.log");  // not Gmsh's own -log file (item 14)
    CHECK(job["outputs"] == json::parse(R"({"mesh":"mesh.su2"})"));

    // A single executable path; the case's thread count wins.
    Case six = tracer_case();
    six.mesh.threads = 6;
    const json direct =
        mesh_job_spec("/w", plan_mesh(wing_domain(six), six, 8), parse_tools(R"({"gmsh":"/opt/gmsh/bin/gmsh"})"));
    CHECK(direct["executable"] == "/opt/gmsh/bin/gmsh");
    CHECK(direct["arguments"] == json::parse(R"(["domain.geo","-nt","6","-log","gmsh.log","-"])"));
}

TEST_CASE("job spec without a Gmsh command fails") {
    const Case value = tracer_case();
    const MeshPlan plan = plan_mesh(wing_domain(value), value, 8);
    const Failure f = failure_of([&] { mesh_job_spec("/w", plan, parse_tools(R"({"su2":"/opt/su2"})")); });
    CHECK(f.code == AERO_ERR_INVALID_ARGUMENT);
    CHECK(contains(f.message, "gmsh"));
}

TEST_CASE("work directory: created, earlier outputs removed, foreign files kept") {
    // Created when missing.
    const std::string fresh = fresh_directory("fresh/nested");
    CHECK(prepare_mesh_directory(fresh) == json::array());
    CHECK(directory_exists(fresh));

    // An earlier mesh run of AeroCore's: its outputs go, its inputs stay until rewritten.
    const std::string earlier = fresh_directory("earlier");
    ensure_directory(earlier);
    write_file(join_path(earlier, "mesh-inputs.json"), "{}");
    write_file(join_path(earlier, "mesh.su2"), "NDIME= 3\n");
    write_file(join_path(earlier, "gmsh.log"), "Info    : Meshing 1D...\n");
    write_file(join_path(earlier, "gmsh-output.log"), "Info    : Meshing 1D...\n");
    write_file(join_path(earlier, "notes.txt"), "kept");
    CHECK(prepare_mesh_directory(earlier) == json::parse(R"(["mesh.su2","gmsh.log","gmsh-output.log"])"));
    CHECK_FALSE(file_exists(join_path(earlier, "gmsh-output.log")));
    CHECK_FALSE(file_exists(join_path(earlier, "mesh.su2")));
    CHECK_FALSE(file_exists(join_path(earlier, "gmsh.log")));
    CHECK(file_exists(join_path(earlier, "mesh-inputs.json")));
    CHECK(file_exists(join_path(earlier, "notes.txt")));
    CHECK(prepare_mesh_directory(earlier) == json::array());

    // A mesh AeroCore did not write: refused, nothing removed.
    const std::string foreign = fresh_directory("foreign");
    ensure_directory(foreign);
    write_file(join_path(foreign, "gmsh.log"), "theirs");
    write_file(join_path(foreign, "mesh.su2"), "theirs");
    Failure f = failure_of([&] { prepare_mesh_directory(foreign); });
    CHECK(f.code == AERO_ERR_IO);
    CHECK(contains(f.message, "mesh.su2"));
    CHECK(read_file(join_path(foreign, "mesh.su2")) == "theirs");
    CHECK(read_file(join_path(foreign, "gmsh.log")) == "theirs");

    const std::string logOnly = fresh_directory("log-only");
    ensure_directory(logOnly);
    write_file(join_path(logOnly, "gmsh.log"), "theirs");
    f = failure_of([&] { prepare_mesh_directory(logOnly); });
    CHECK(f.code == AERO_ERR_IO);
    CHECK(contains(f.message, "gmsh.log"));
    CHECK(file_exists(join_path(logOnly, "gmsh.log")));
}

TEST_CASE("mesh inputs: the script and mesh-inputs.json") {
    const std::string dir = fresh_directory("inputs");
    ensure_directory(dir);
    const Case value = tracer_case();
    const DomainInfo domain = wing_domain(value);
    const MeshPlan plan = plan_mesh(domain, value, 8);
    // The shape surface_export_to_json gives (geometry module); the volmesh report reads
    // surface.enclosedVolume.
    const json surface = json::parse(
        R"({"triangles":25600,"removedTriangles":0,"patches":4,"unresolvedSharpEdges":0,"flipped":false,)"
        R"("enclosedVolume":0.32674,"surfaceArea":8.3119,"bounds":[0,1,-2,2,-0.06,0.06]})");
    write_mesh_inputs(dir, value, domain, plan, surface, json::parse(R"(["mesh.su2"])"));

    CHECK(read_file(join_path(dir, mesh_files::kScript)) == gmsh_script(plan));
    const json inputs = parse_json(read_file(join_path(dir, mesh_files::kInputs)).c_str(), "mesh-inputs.json");
    std::string keys;
    for (const auto& item : inputs.items()) keys += item.key() + ",";
    CHECK(keys == "meshFrame,case,surface,domain,plan,previousOutputsRemoved,");  // D-032
    CHECK(inputs["meshFrame"] == "model");
    CHECK(inputs["case"] == case_to_json(value));
    CHECK(inputs["surface"] == surface);
    CHECK(inputs["surface"]["enclosedVolume"].get<double>() == doctest::Approx(0.32674));
    CHECK(inputs["domain"] == domain_to_json(domain));
    CHECK(inputs["plan"] == plan_to_json(plan));
    CHECK(inputs["previousOutputsRemoved"] == json::parse(R"(["mesh.su2"])"));
    // The normalised case reads back to the same case.
    CHECK(case_to_json(case_from_json(inputs["case"])) == inputs["case"]);
}

TEST_CASE("the prepare sequence without the geometry module") {
    // aero_meshing_prepare's order with a stand-in for the surface export: job spec,
    // directory, surface.stl, inputs. A second preparation replaces the first run's outputs.
    const std::string dir = fresh_directory("sequence");
    const Case value = tracer_case();
    const DomainInfo domain = wing_domain(value);
    const MeshPlan plan = plan_mesh(domain, value, 8);
    for (int pass = 0; pass < 2; ++pass) {
        CAPTURE(pass);
        const json job = mesh_job_spec(dir, plan, wrapper_tools());
        const json removed = prepare_mesh_directory(dir);
        CHECK(removed == (pass == 0 ? json::array() : json::parse(R"(["mesh.su2","gmsh.log"])")));
        write_file(join_path(dir, mesh_files::kSurface), "solid stand-in\nendsolid stand-in\n");
        write_mesh_inputs(dir, value, domain, plan, json::parse(R"({"enclosedVolume":0.32674})"), removed);
        CHECK(job["workingDirectory"] == dir);
        for (const char* name : {mesh_files::kSurface, mesh_files::kScript, mesh_files::kInputs}) {
            CHECK(file_exists(join_path(dir, name)));
        }
        // What Gmsh would leave behind.
        write_file(join_path(dir, mesh_files::kMesh), "NDIME= 3\n");
        write_file(join_path(dir, mesh_files::kLog), "Info    : Done meshing 3D\n");
    }
}
