#include <doctest/doctest.h>

#include <filesystem>
#include <string>

#include "common/files.hpp"
#include "common/json_util.hpp"
#include "solver/run.hpp"
#include "solver/su2_config.hpp"
#include "solver_test_support.hpp"

using namespace aero;
using namespace solver_test;

namespace {

json read_json(const std::string& path) { return parse_json(read_file(path).c_str(), "test file"); }

std::string make_mesh(const std::string& path, const std::string& content) {
    ensure_directory(fs::u8path(path).parent_path().u8string());
    write_file(path, content);
    return path;
}

} // namespace

TEST_CASE("prepare_run writes the configuration, the snapshots and links the mesh") {
    const std::string root = fresh_dir("solver-prepare");
    const std::string mesh = make_mesh(join_path(root, "mesh source/wing mesh.su2"), "NDIME= 3\n");
    const std::string runDir = join_path(root, "runs/run 1");
    const Case value = tracer_case();

    prepare_run(value, mesh, runDir);

    const std::string link = join_path(runDir, "mesh.su2");
    REQUIRE(fs::is_symlink(fs::symlink_status(fs::u8path(link))));
    CHECK(fs::read_symlink(fs::u8path(link)).u8string() == absolute_path(mesh));
    CHECK(read_file(link) == "NDIME= 3\n");

    const std::string config = read_file(join_path(runDir, "config.cfg"));
    CHECK(config == su2_config(value, flow_state(value), "mesh.su2"));
    CHECK(config.find(root) == std::string::npos);  // no absolute path

    CHECK(read_json(join_path(runDir, "case.snapshot.json")).dump() == case_to_json(value).dump());

    const json inputs = read_json(join_path(runDir, "run-inputs.json"));
    CHECK(inputs["engine"] == "su2");
    CHECK(inputs["mesh"] == absolute_path(mesh));
    CHECK(inputs["meshInRunDirectory"] == "symbolicLink");
    CHECK(inputs.at("previousOutputsRemoved").empty());
    CHECK(inputs["flow"].dump() == flow_state_to_json(value, flow_state(value)).dump());
    CHECK(inputs["flow"]["speed"] == doctest::Approx(30.0));
}

TEST_CASE("preparing again relinks the mesh and removes the outputs of the earlier run") {
    const std::string root = fresh_dir("solver-prepare-again");
    const std::string first = make_mesh(join_path(root, "first.su2"), "first\n");
    const std::string second = make_mesh(join_path(root, "second.su2"), "second\n");
    const std::string runDir = join_path(root, "run");
    prepare_run(tracer_case(), first, runDir);
    write_file(join_path(runDir, "history.csv"), "\"Inner_Iter\"\n0\n");
    write_file(join_path(runDir, "solver.log"), "old log\n");
    write_file(join_path(runDir, "forces_breakdown.dat"), "old forces\n");
    write_file(join_path(runDir, "flow.vtu"), "old volume\n");
    write_file(join_path(runDir, "surface_flow.vtu"), "old surface\n");
    write_file(join_path(runDir, "restart_flow.dat"), "old restart\n");

    prepare_run(tracer_case(), second, runDir);

    CHECK(read_file(join_path(runDir, "mesh.su2")) == "second\n");
    CHECK_FALSE(file_exists(join_path(runDir, "history.csv")));
    CHECK_FALSE(file_exists(join_path(runDir, "solver.log")));
    CHECK_FALSE(file_exists(join_path(runDir, "forces_breakdown.dat")));
    CHECK_FALSE(file_exists(join_path(runDir, "flow.vtu")));
    CHECK_FALSE(file_exists(join_path(runDir, "surface_flow.vtu")));
    CHECK_FALSE(file_exists(join_path(runDir, "restart_flow.dat")));
    const json inputs = read_json(join_path(runDir, "run-inputs.json"));
    CHECK(inputs.at("previousOutputsRemoved") == json::array({"solver.log", "history.csv", "forces_breakdown.dat",
                                                              "flow.vtu", "surface_flow.vtu", "restart_flow.dat"}));
    CHECK(inputs["mesh"] == absolute_path(second));
}

TEST_CASE("a relative mesh path is linked by its absolute path") {
    const std::string root = fresh_dir("solver-prepare-relative");
    make_mesh(join_path(root, "meshes/relative mesh.su2"), "relative\n");
    std::error_code error;
    const fs::path previous = fs::current_path(error);
    fs::current_path(fs::u8path(root));
    prepare_run(tracer_case(), "meshes/relative mesh.su2", "run");
    fs::current_path(error ? fs::u8path(test_tmp_dir()) : previous);

    const std::string runDir = join_path(root, "run");
    const json inputs = read_json(join_path(runDir, "run-inputs.json"));
    const fs::path recorded = fs::u8path(inputs.at("mesh").get<std::string>());
    CHECK(recorded.is_absolute());  // spelled via the canonical working directory (/private/var/...)
    CHECK(fs::equivalent(recorded, fs::u8path(join_path(root, "meshes/relative mesh.su2"))));
    CHECK(read_file(join_path(runDir, "mesh.su2")) == "relative\n");
}

TEST_CASE("a mesh already in the run directory under the fixed name is used as it is") {
    const std::string runDir = fresh_dir("solver-prepare-in-place");
    const std::string mesh = make_mesh(join_path(runDir, "mesh.su2"), "in place\n");

    prepare_run(tracer_case(), mesh, runDir);

    CHECK_FALSE(fs::is_symlink(fs::symlink_status(fs::u8path(mesh))));
    CHECK(read_file(mesh) == "in place\n");
    CHECK(read_json(join_path(runDir, "run-inputs.json"))["meshInRunDirectory"] == "original");
}

TEST_CASE("a mesh.su2 that AeroCore did not put there is never deleted") {
    const std::string runDir = fresh_dir("solver-prepare-mesher-mesh");
    write_file(join_path(runDir, "mesh.su2"), "written by the mesher\n");
    write_file(join_path(runDir, "history.csv"), "\"Inner_Iter\"\n0\n");
    const std::string other = make_mesh(join_path(fresh_dir("solver-prepare-other-mesh"), "other.su2"), "other\n");
    try {
        prepare_run(tracer_case(), other, runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_IO);
        CHECK(std::string(e.what()).find("does not delete a mesh it did not put there") != std::string::npos);
    }
    CHECK(read_file(join_path(runDir, "mesh.su2")) == "written by the mesher\n");
    CHECK(file_exists(join_path(runDir, "history.csv")));  // nothing was changed
    CHECK_FALSE(file_exists(join_path(runDir, "config.cfg")));

    // A copy recorded by an earlier preparation is AeroCore's own and is replaced.
    write_file(join_path(runDir, "run-inputs.json"), R"({"meshInRunDirectory":"copy"})");
    prepare_run(tracer_case(), other, runDir);
    CHECK(read_file(join_path(runDir, "mesh.su2")) == "other\n");
    CHECK(fs::is_symlink(fs::symlink_status(fs::u8path(join_path(runDir, "mesh.su2")))));
    const json inputs = read_json(join_path(runDir, "run-inputs.json"));
    CHECK(inputs.at("previousOutputsRemoved") == json::array({"history.csv", "mesh.su2"}));
}

TEST_CASE("prepare_run refuses a missing mesh or an invalid case without writing anything") {
    const std::string root = fresh_dir("solver-prepare-errors");
    const std::string runDir = join_path(root, "run");
    const std::string missing = join_path(root, "no such mesh.su2");
    try {
        prepare_run(tracer_case(), missing, runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_IO);
        CHECK(std::string(e.what()).find(missing) != std::string::npos);
    }
    CHECK_FALSE(directory_exists(runDir));

    const std::string mesh = make_mesh(join_path(root, "mesh.su2"), "mesh\n");
    Case invalid = tracer_case();
    invalid.solver.iterations = 0;
    try {
        prepare_run(invalid, mesh, runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_CASE);
    }
    CHECK_FALSE(directory_exists(runDir));

    try {
        prepare_run(tracer_case(), mesh, "");
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_ARGUMENT);
    }
}
