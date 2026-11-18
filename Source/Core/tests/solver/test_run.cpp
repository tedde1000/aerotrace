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

// ---- D-025: in "auto" mode the case's reference values must be those recorded beside the mesh

namespace {

/// An auto-mode case holding the values of auto_record(): length 2, planform 6, frontal 1.5, origin (0.5, 0, 0.1).
Case auto_case() {
    Case value = tracer_case();
    value.reference.mode = ReferenceMode::Auto;
    value.reference.areaKind = "planform";
    value.reference.length = 2.0;
    value.reference.area = 6.0;
    value.reference.momentOrigin = {0.5, 0.0, 0.1};
    return value;
}

/// mesh-inputs.json as aero_meshing_prepare writes it (the parts the check reads), for a mesh made from `made`.
json auto_record(const Case& made) {
    json reference = json::object();
    reference["length"] = 2.0;
    reference["area"] = made.reference.areaKind == "frontal" ? 1.5 : 6.0;
    reference["areaKind"] = made.reference.areaKind;
    reference["momentOrigin"] = json::array({0.5, 0.0, 0.1});
    json domain = json::object();
    domain["reference"] = reference;
    domain["planformArea"] = 6.0;
    domain["frontalArea"] = 1.5;
    json record = json::object();
    record["case"] = case_to_json(made);
    record["domain"] = domain;
    return record;
}

/// A mesh with mesh-inputs.json beside it (none when `record` is null).
std::string recorded_mesh(const std::string& root, const json& record) {
    const std::string mesh = make_mesh(join_path(root, "kept mesh/mesh.su2"), "NDIME= 3\n");
    if (!record.is_null()) write_file(join_path(root, "kept mesh/mesh-inputs.json"), record.dump(2));
    return mesh;
}

void expect_refused(const Case& value, const std::string& mesh, const std::string& runDir, aero_status code,
                    const std::string& fragment) {
    try {
        prepare_run(value, mesh, runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == code);
        CHECK_MESSAGE(std::string(e.what()).find(fragment) != std::string::npos, e.what());
    }
    CHECK_FALSE(directory_exists(runDir));
}

} // namespace

TEST_CASE("D-025: auto reference values equal to the mesh's record are accepted") {
    const std::string root = fresh_dir("solver-auto-ok");
    const std::string mesh = recorded_mesh(root, auto_record(auto_case()));
    Case value = auto_case();
    value.reference.area = 6.0 * (1 + 1e-12);  // a JSON round trip's worth of difference
    value.reference.momentOrigin.y = 1e-12;    // compared on the body's scale, not relative to 0
    prepare_run(value, mesh, join_path(root, "run"));
    CHECK(file_exists(join_path(root, "run/config.cfg")));
}

TEST_CASE("D-025: auto reference values that differ from the mesh's record are refused, nothing written") {
    const std::string root = fresh_dir("solver-auto-differ");
    const std::string mesh = recorded_mesh(root, auto_record(auto_case()));
    const std::string runDir = join_path(root, "run");

    Case area = auto_case();
    area.reference.area = 1.0;  // the session-10 mistake: the default area left in the case
    expect_refused(area, mesh, runDir, AERO_ERR_INVALID_CASE, "planform area 6 m^2");

    Case origin = auto_case();
    origin.reference.momentOrigin.x = 0.25;
    expect_refused(origin, mesh, runDir, AERO_ERR_INVALID_CASE, "moment origin (0.25, 0, 0.1) m");

    Case length = auto_case();
    length.reference.length = 2.001;
    expect_refused(length, mesh, runDir, AERO_ERR_INVALID_CASE, "switch to manual reference values");
}

TEST_CASE("D-025: the area is compared by the current area kind") {
    const std::string root = fresh_dir("solver-auto-area-kind");
    const std::string mesh = recorded_mesh(root, auto_record(auto_case()));  // meshed with planform
    Case frontal = auto_case();
    frontal.reference.areaKind = "frontal";
    expect_refused(frontal, mesh, join_path(root, "run1"), AERO_ERR_INVALID_CASE, "frontal area 1.5 m^2");
    frontal.reference.area = 1.5;
    prepare_run(frontal, mesh, join_path(root, "run2"));
    CHECK(file_exists(join_path(root, "run2/config.cfg")));
}

TEST_CASE("D-025: a mesh without a record, a manual-mode mesh or a malformed record is refused in auto mode") {
    const std::string runDir = join_path(fresh_dir("solver-auto-runs"), "run");

    const std::string bare = recorded_mesh(fresh_dir("solver-auto-bare"), json());
    expect_refused(auto_case(), bare, runDir, AERO_ERR_INVALID_CASE, "Use manual reference values for this mesh");

    Case madeManual = auto_case();
    madeManual.reference.mode = ReferenceMode::Manual;
    const std::string manualMesh = recorded_mesh(fresh_dir("solver-auto-made-manual"), auto_record(madeManual));
    expect_refused(auto_case(), manualMesh, runDir, AERO_ERR_INVALID_CASE, "was made with manual reference values");

    const std::string brokenRoot = fresh_dir("solver-auto-broken");
    const std::string broken = recorded_mesh(brokenRoot, json());
    write_file(join_path(brokenRoot, "kept mesh/mesh-inputs.json"), "{ not json");
    expect_refused(auto_case(), broken, runDir, AERO_ERR_FORMAT, "mesh-inputs.json cannot be read");

    json noArea = auto_record(auto_case());
    noArea["domain"].erase("planformArea");
    const std::string incomplete = recorded_mesh(fresh_dir("solver-auto-incomplete"), noArea);
    expect_refused(auto_case(), incomplete, runDir, AERO_ERR_FORMAT, "domain.planformArea");

    // Manual mode reads nothing: the bare mesh is fine.
    Case manual = auto_case();
    manual.reference.mode = ReferenceMode::Manual;
    prepare_run(manual, bare, runDir);
    CHECK(file_exists(join_path(runDir, "config.cfg")));
}
