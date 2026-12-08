#include <doctest/doctest.h>

#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <functional>
#include <sstream>
#include <string>
#include <vector>

#include "../results/results_test_support.hpp"
#include "cli.hpp"
#include "internal.hpp"

namespace fs = std::filesystem;
using aerotrace::json;
using results_test::contains;

namespace {

struct Outcome {
    int code;
    std::string out;
    std::string err;
    json value() const { return json::parse(out); }
};

Outcome cli(const std::vector<std::string>& args, const aerotrace::Environment& env = {}) {
    std::ostringstream out;
    std::ostringstream err;
    const int code = aerotrace::run_cli(args, out, err, env);
    return {code, out.str(), err.str()};
}

/// What the core itself returns.
json core(const std::function<aero_status(char**)>& call) {
    char* text = nullptr;
    REQUIRE(call(&text) == AERO_OK);
    const json value = json::parse(text);
    aero_string_free(text);
    return value;
}

std::string write_file(const std::string& path, const std::string& text) {
    std::ofstream(path, std::ios::binary) << text;
    return path;
}

/// The box [0,a] x [0,b] x [0,c] as an ASCII STL with outward triangles; `open` drops the last.
std::string box_stl(const std::string& path, double a, double b, double c, bool open = false) {
    const double corner[8][3] = {{0, 0, 0}, {a, 0, 0}, {a, b, 0}, {0, b, 0},
                                 {0, 0, c}, {a, 0, c}, {a, b, c}, {0, b, c}};
    const int triangles[12][3] = {{0, 2, 1}, {0, 3, 2}, {4, 5, 6}, {4, 6, 7}, {0, 1, 5}, {0, 5, 4},
                                  {3, 7, 6}, {3, 6, 2}, {0, 4, 7}, {0, 7, 3}, {1, 2, 6}, {1, 6, 5}};
    std::ostringstream stl;
    stl << "solid box\n";
    for (int t = 0; t < (open ? 11 : 12); ++t) {
        stl << " facet normal 0 0 0\n  outer loop\n";
        for (int k = 0; k < 3; ++k) {
            const double* p = corner[triangles[t][k]];
            stl << "   vertex " << p[0] << ' ' << p[1] << ' ' << p[2] << '\n';
        }
        stl << "  endloop\n endfacet\n";
    }
    stl << "endsolid box\n";
    return write_file(path, stl.str());
}

std::string default_case_text() { return core(aero_case_default_json).dump(); }

const char* kTools = R"({"gmsh":"/usr/bin/true","su2":"/usr/bin/true","threads":2})";

aerotrace::GeometryHandle load(const std::string& path) {
    aero_geometry* geometry = nullptr;
    REQUIRE(aero_geometry_load(path.c_str(), nullptr, &geometry) == AERO_OK);
    return {geometry, aero_geometry_release};
}

/// The number after "NAME=" on its line in an SU2 configuration file.
double config_value(const std::string& path, const std::string& name) {
    std::ifstream file(path);
    std::string line;
    while (std::getline(file, line)) {
        if (line.rfind(name + "=", 0) == 0) return std::stod(line.substr(name.size() + 1));
    }
    FAIL("no " << name << " in " << path);
    return 0.0;
}

} // namespace

TEST_CASE("[A] cli: help, version and usage errors") {
    const Outcome help = cli({"help"});
    CHECK(help.code == 0);
    CHECK(contains(help.out, "results streamlines RUN"));
    CHECK(contains(help.out, "solve prepare --case CASE --mesh MESH --dir RUN [--tools TOOLS] [--geometry FILE]"));
    CHECK(help.err.empty());
    CHECK(cli({}).code == 0);
    const Outcome version = cli({"version"});
    REQUIRE(version.code == 0);
    CHECK(version.value()["version"] == aero_version());
    CHECK(version.value()["build"] == core(aero_build_info_json));

    struct Bad {
        std::vector<std::string> args;
        const char* part;
    };
    const std::vector<Bad> bad = {
        {{"bogus"}, "unknown command 'bogus'"},
        {{"case"}, "'case' needs one of: default, normalize, validate, derived"},
        {{"case", "check", "x"}, "unknown command 'case check'"},
        {{"help", "me"}, "unexpected argument 'me'"},
        {{"case", "validate"}, "missing CASE"},
        {{"atmosphere", "0", "--bogus", "1"}, "unknown option '--bogus'"},
        {{"atmosphere", "0", "1"}, "unexpected argument '1'"},
        {{"atmosphere", "abc"}, "ALTITUDE: 'abc' is not a finite number"},
        {{"atmosphere", "1e999"}, "ALTITUDE: '1e999' is not a finite number"},
        {{"atmosphere", "5m"}, "ALTITUDE: '5m' is not a finite number"},
        {{"atmosphere", "0", "--offset"}, "option '--offset' needs a value"},
        {{"atmosphere", "0", "--offset", "1", "--offset", "2"}, "option '--offset' is given twice"},
        {{"solve", "history", "run", "--from", "-1"}, "--from: '-1' is not a whole number of 0 or more"},
        {{"solve", "prepare", "--case", "c.json"}, "missing --mesh MESH"},
        {{"results", "slice", "run", "--origin", "0", "0"}, "option '--origin' needs three numbers"},
        {{"results", "probe", "run", "0", "0"}, "missing Z"},
        {{"mesh", "prepare", "box.stl", "--case", "c.json", "--dir", "d"},
         "give --tools FILE or set AEROTRACE_TOOLS"},
    };
    for (const Bad& b : bad) {
        const Outcome outcome = cli(b.args);
        CHECK_MESSAGE(outcome.code == 2, b.part);
        CHECK_MESSAGE(contains(outcome.err, b.part), outcome.err);
        CHECK_MESSAGE(contains(outcome.err, "Run 'aerotrace help' for the commands."), outcome.err);
        CHECK(outcome.out.empty());
    }
}

TEST_CASE("[A] cli: commands without files print the core's JSON") {
    CHECK(cli({"capabilities"}).value() == core(aero_capabilities_json));
    CHECK(cli({"case", "default"}).value() == core(aero_case_default_json));
    const Outcome sea = cli({"atmosphere", "0"});
    REQUIRE(sea.code == 0);
    CHECK(sea.value()["temperature"].get<double>() == doctest::Approx(288.15));
    CHECK(cli({"atmosphere", "1000", "--offset", "-10"}).value() ==
          core([](char** out) { return aero_atmosphere_json(1000.0, -10.0, out); }));
}

TEST_CASE("[A] cli: case files") {
    const std::string dir = results_test::fresh_dir("cli-case");
    const std::string text = default_case_text();
    const std::string good = write_file(dir + "/case.json", text);
    CHECK(cli({"case", "normalize", good}).value() ==
          core([&](char** out) { return aero_case_normalize_json(text.c_str(), out); }));
    CHECK(cli({"case", "derived", good}).value() ==
          core([&](char** out) { return aero_case_derived_json(text.c_str(), out); }));
    CHECK(cli({"case", "validate", good}).code == 0);

    json bad = json::parse(text);
    bad["flow"]["speed"] = -30.0;
    const Outcome invalid = cli({"case", "validate", write_file(dir + "/bad.json", bad.dump())});
    CHECK(invalid.code == 3);
    CHECK(invalid.value()["ok"] == false);
    CHECK(invalid.value()["errors"].get<int>() > 0);

    const Outcome missing = cli({"case", "validate", dir + "/none.json"});
    CHECK(missing.code == 1);
    CHECK_MESSAGE(contains(missing.err, "/none.json: IO: No such file or directory"), missing.err);
    CHECK(missing.out.empty());
    const Outcome notJson = cli({"case", "validate", write_file(dir + "/junk.json", "{")});
    CHECK(notJson.code == 1);
    CHECK_MESSAGE(contains(notJson.err, "aerotrace: aero_case_validate_json: INVALID_JSON: "), notJson.err);
    CHECK(cli({"case", "validate", dir}).code == 1); // a directory is not a case file
}

TEST_CASE("[A] cli: geometry, domain and the mesher's inputs") {
    const std::string dir = results_test::fresh_dir("cli-geometry");
    const std::string box = box_stl(dir + "/box.stl", 2.0, 3.0, 1.0);
    const std::string open = box_stl(dir + "/open.stl", 2.0, 3.0, 1.0, true);
    const std::string text = default_case_text();
    const std::string casePath = write_file(dir + "/case.json", text);
    const aerotrace::GeometryHandle geometry = load(box);

    CHECK(cli({"geometry", "info", box}).value() ==
          core([&](char** out) { return aero_geometry_info_json(geometry.get(), out); }));
    const Outcome valid = cli({"geometry", "validate", box});
    CHECK(valid.code == 0);
    CHECK(valid.value()["meshable"] == true);
    const Outcome leaky = cli({"geometry", "validate", open});
    CHECK(leaky.code == 3);
    CHECK(leaky.value()["meshable"] == false);
    CHECK(cli({"geometry", "info", box, "--weld", "0.001"}).value()["weld"]["tolerance"].get<double>() ==
          doctest::Approx(0.001));
    const Outcome missing = cli({"geometry", "info", dir + "/none.stl"});
    CHECK(missing.code == 1);
    CHECK_MESSAGE(contains(missing.err, "aerotrace: aero_geometry_load: IO: "), missing.err);

    CHECK(cli({"domain", box, "--case", casePath}).value() ==
          core([&](char** out) { return aero_domain_json(geometry.get(), text.c_str(), out); }));
    CHECK(cli({"mesh", "estimate", box, "--case", casePath}).value() ==
          core([&](char** out) { return aero_meshing_estimate_json(geometry.get(), text.c_str(), out); }));

    const Outcome exported = cli({"geometry", "export", box, "--case", casePath, "--out", dir + "/placed.stl"});
    REQUIRE(exported.code == 0);
    CHECK(exported.value()["bytes"].get<std::uintmax_t>() == fs::file_size(dir + "/placed.stl"));
    CHECK(fs::path(exported.value()["path"].get<std::string>()).is_absolute());

    // Tools: AEROTRACE_TOOLS is used, --tools wins over it.
    const aerotrace::Environment env{kTools};
    const Outcome prepared = cli({"mesh", "prepare", box, "--case", casePath, "--dir", dir + "/mesh"}, env);
    REQUIRE(prepared.code == 0);
    CHECK(prepared.value()["tool"] == "gmsh");
    CHECK(prepared.value()["executable"] == "/usr/bin/true");
    for (const char* name : {"surface.stl", "domain.geo", "mesh-inputs.json"}) {
        CHECK_MESSAGE(fs::exists(dir + "/mesh/" + name), name);
    }
    const std::string tools = write_file(dir + "/tools.json", R"({"gmsh":"/usr/bin/false","su2":"/usr/bin/false"})");
    const Outcome own = cli({"mesh", "prepare", box, "--case", casePath, "--dir", dir + "/mesh2", "--tools", tools}, env);
    REQUIRE(own.code == 0);
    CHECK(own.value()["executable"] == "/usr/bin/false");

    const Outcome noMesh = cli({"mesh", "report", dir + "/mesh"});
    CHECK(noMesh.code == 1);
    CHECK_MESSAGE(contains(noMesh.err, "aerotrace: aero_meshing_report_json: IO: "), noMesh.err);
}

TEST_CASE("[A] cli: solve prepare copies the reference values in auto mode") {
    const std::string dir = results_test::fresh_dir("cli-solve");
    const std::string box = box_stl(dir + "/box.stl", 2.0, 3.0, 1.0);
    const std::string text = default_case_text();
    const std::string casePath = write_file(dir + "/case.json", text);
    const aerotrace::GeometryHandle geometry = load(box);
    const json domain = core([&](char** out) { return aero_domain_json(geometry.get(), text.c_str(), out); });
    // A mesh "made by AeroTrace" in auto mode for the box: mesh-inputs.json beside it records the derived values,
    // which aero_solver_prepare checks (D-025).
    fs::create_directories(dir + "/mesh");
    fs::copy_file(results_test::data_path("su2-tiny/tiny.su2"), dir + "/mesh/mesh.su2");
    json record = json::object();
    record["case"] = json::parse(text);
    record["domain"] = domain;
    write_file(dir + "/mesh/mesh-inputs.json", record.dump());
    const std::string mesh = dir + "/mesh/mesh.su2";
    const aerotrace::Environment env{kTools};

    const Outcome refused = cli({"solve", "prepare", "--case", casePath, "--mesh", mesh, "--dir", dir + "/run1"}, env);
    CHECK(refused.code == 2);
    CHECK_MESSAGE(contains(refused.err, "the case's reference mode is \"auto\": give --geometry FILE"), refused.err);
    CHECK(!fs::exists(dir + "/run1"));

    const Outcome prepared = cli(
        {"solve", "prepare", "--case", casePath, "--mesh", mesh, "--dir", dir + "/run2", "--geometry", box}, env);
    REQUIRE_MESSAGE(prepared.code == 0, prepared.err);
    CHECK(prepared.value()["tool"] == "su2");
    CHECK_MESSAGE(contains(prepared.err, "reference values copied from the geometry"), prepared.err);
    const double area = domain["reference"]["area"].get<double>();
    CHECK(area == doctest::Approx(6.0)); // planform 2 x 3: differs from the default case's 1
    CHECK(config_value(dir + "/run2/config.cfg", "REF_AREA") == doctest::Approx(area));
    CHECK(config_value(dir + "/run2/config.cfg", "REF_LENGTH") ==
          doctest::Approx(domain["reference"]["length"].get<double>()));

    // The run's own snapshot is the default case for status and forces.
    const Outcome status = cli({"solve", "status", dir + "/run2"});
    REQUIRE_MESSAGE(status.code == 0, status.err);
    CHECK(status.value()["state"] == "notStarted");
    const Outcome history = cli({"solve", "history", dir + "/run2", "--from", "0"}); // prepared, not run
    REQUIRE_MESSAGE(history.code == 0, history.err);
    CHECK(history.value()["rows"] == 0);

    json manual = json::parse(text);
    manual["reference"]["mode"] = "manual";
    const std::string manualPath = write_file(dir + "/manual.json", manual.dump());
    const Outcome noted = cli(
        {"solve", "prepare", "--case", manualPath, "--mesh", mesh, "--dir", dir + "/run3", "--geometry", box}, env);
    CHECK(noted.code == 0);
    CHECK_MESSAGE(contains(noted.err, "reference mode is \"manual\", so --geometry is not used"), noted.err);
    CHECK(config_value(dir + "/run3/config.cfg", "REF_AREA") == doctest::Approx(1.0));
}

TEST_CASE("[A] D-032: aero_solver_prepare prepares a rotated case with its meshToWind record") {
    const std::string dir = results_test::fresh_dir("cli-tilt-prepare");
    const std::string runDir = dir + "/run";
    write_file(dir + "/mesh.su2", "NDIME= 3\n");
    char* out = nullptr;
    REQUIRE(aero_solver_prepare(R"({"geometry":{"rotationDeg":[0,5,0]},"reference":{"mode":"manual"}})",
                                (dir + "/mesh.su2").c_str(), runDir.c_str(), R"({"su2":"/usr/bin/true"})", &out) == AERO_OK);
    aero_string_free(out);
    std::ifstream inputs(runDir + "/run-inputs.json");
    const json record = json::parse(inputs).at("meshToWind");
    CHECK(record.at("rotationDeg") == json::array({0, 5, 0}));
    CHECK(record.at("matrix").size() == 16);
}

TEST_CASE("[A] D-032: aero_case_mesh_to_wind_matrix gives W, or the identity for a mesh made with its rotation") {
    const double kDeg = 3.14159265358979323846 / 180.0;
    const char* tilted = R"({"geometry":{"rotationDeg":[0,10,0],"translation":[1,0,0.5]}})";
    double w[16];
    REQUIRE(aero_case_mesh_to_wind_matrix(R"({})", nullptr, w) == AERO_OK);
    for (int i = 0; i < 16; ++i) CHECK(w[i] == (i % 5 == 0 ? 1.0 : 0.0));
    // R = Ry(10 deg) about t = (1, 0, 0.5): column-major, translation t - R t, written out by hand.
    const double c = std::cos(10 * kDeg), s = std::sin(10 * kDeg);
    const auto check_tilted = [&](const double* m) {
        CHECK(m[0] == doctest::Approx(c).epsilon(1e-15));
        CHECK(m[2] == doctest::Approx(-s).epsilon(1e-15));
        CHECK(m[8] == doctest::Approx(s).epsilon(1e-15));
        CHECK(m[12] == doctest::Approx(1.0 - (c * 1.0 + s * 0.5)).epsilon(1e-14));
        CHECK(m[14] == doctest::Approx(0.5 - (-s * 1.0 + c * 0.5)).epsilon(1e-14));
    };
    REQUIRE(aero_case_mesh_to_wind_matrix(tilted, nullptr, w) == AERO_OK);
    check_tilted(w);

    const std::string dir = results_test::fresh_dir("cli-mesh-to-wind");
    const auto with_record = [&](const std::string& text) {
        write_file(dir + "/mesh-inputs.json", text);
        REQUIRE(aero_case_mesh_to_wind_matrix(tilted, dir.c_str(), w) == AERO_OK);
    };
    with_record(R"({"case":{"geometry":{"rotationDeg":[0,5,0]}}})");  // made before D-032 with its rotation
    for (int i = 0; i < 16; ++i) CHECK(w[i] == (i % 5 == 0 ? 1.0 : 0.0));
    with_record(R"({"case":{"geometry":{"rotationDeg":[0,0,0]}}})");  // made before D-032 at rotation 0
    check_tilted(w);
    with_record(R"({"meshFrame":"model","case":{"geometry":{"rotationDeg":[0,5,0]}}})");
    check_tilted(w);
    with_record("{ not json");
    check_tilted(w);
    CHECK(aero_case_mesh_to_wind_matrix(nullptr, nullptr, w) == AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("[A] cli: results of su2-tiny print the core's JSON") {
    const std::string run = results_test::tiny_run("cli-results");
    const std::string snapshot = aerotrace::read_text(run + "/case.snapshot.json");
    aero_results* opened = nullptr;
    REQUIRE(aero_results_open(run.c_str(), &opened) == AERO_OK);
    const aerotrace::ResultsHandle results(opened, aero_results_release);

    CHECK(cli({"results", "info", run}).value() ==
          core([&](char** out) { return aero_results_info_json(results.get(), out); }));
    const json forces =
        core([&](char** out) { return aero_results_integrate_forces_json(results.get(), snapshot.c_str(), out); });
    CHECK(cli({"results", "forces", run}).value() == forces);
    CHECK(cli({"results", "forces", run, "--case", run + "/case.snapshot.json"}).value() == forces);
    const double point[3] = {0.5, 0.0, 1.0};
    CHECK(cli({"results", "probe", run, "0.5", "0", "1"}).value() ==
          core([&](char** out) { return aero_results_probe_json(results.get(), point, out); }));
    CHECK(cli({"results", "probe", run, "0.5", "x", "1"}).code == 2);

    const std::string vtk = run + "/slice.vtk";
    const Outcome slice =
        cli({"results", "slice", run, "--origin", "0.5", "0", "0", "--normal", "1", "0", "0", "--out", vtk});
    REQUIRE_MESSAGE(slice.code == 0, slice.err);
    const json summary = slice.value();
    CHECK(summary["primitive"] == "triangles");
    CHECK(summary["vertices"].get<int>() > 0);
    CHECK(summary["bounds"]["min"][0].get<double>() == doctest::Approx(0.5));
    CHECK(summary["written"] == aerotrace::absolute_path(vtk));
    std::ifstream file(vtk);
    std::string line;
    int points = -1;
    int scalars = 0;
    while (std::getline(file, line)) {
        if (line.rfind("POINTS ", 0) == 0) points = std::stoi(line.substr(7));
        if (line.rfind("SCALARS ", 0) == 0) ++scalars;
    }
    CHECK(points == summary["vertices"].get<int>());
    CHECK(scalars == static_cast<int>(summary["fields"].size()));

    const Outcome iso = cli({"results", "isosurface", run, "--field", "pressureCoefficient", "--value", "0"});
    REQUIRE_MESSAGE(iso.code == 0, iso.err);
    CHECK(iso.value()["primitive"] == "triangles");
    const Outcome unknown = cli({"results", "isosurface", run, "--field", "noSuchField", "--value", "0"});
    CHECK(unknown.code == 1);
    CHECK_MESSAGE(contains(unknown.err, "aerotrace: aero_results_isosurface: NOT_FOUND: "), unknown.err);
    const Outcome lines = cli({"results", "streamlines", run});
    REQUIRE_MESSAGE(lines.code == 0, lines.err);
    CHECK(lines.value()["primitive"] == "lines");
    CHECK(lines.value()["vertices"].get<int>() > 0);
    const Outcome surface = cli({"results", "surface", run});
    REQUIRE(surface.code == 0);
    CHECK(surface.value()["elements"].get<int>() > 0);

    const Outcome nothing = cli({"results", "info", run + "/none"});
    CHECK(nothing.code == 1);
    CHECK_MESSAGE(contains(nothing.err, "aerotrace: aero_results_open: IO: "), nothing.err);
}

TEST_CASE("[B] cli: an engine that fails gives exit 3 and the document") {
    const std::string dir = results_test::fresh_dir("cli-failing-engines");
    const std::string box = box_stl(dir + "/box.stl", 2.0, 3.0, 1.0);
    const std::string casePath = write_file(dir + "/case.json", default_case_text());
    const aerotrace::Environment env{R"({"gmsh":"/usr/bin/false","su2":"/usr/bin/false","threads":1})"};

    const Outcome help = cli({"help"});
    CHECK(contains(help.out, "mesh run FILE --case CASE --dir DIR [--tools TOOLS]"));
    CHECK(contains(help.out, "solve run --case CASE --mesh MESH --dir RUN [--tools TOOLS] [--geometry FILE]"));
    CHECK(contains(help.out, "run FILE --case CASE --dir WORK [--tools TOOLS]"));
    CHECK(contains(help.out, "130 stopped"));

    const Outcome mesh = cli({"mesh", "run", box, "--case", casePath, "--dir", dir + "/mesh"}, env);
    CHECK_MESSAGE(mesh.code == 3, mesh.err);
    const json meshValue = mesh.value();
    CHECK(meshValue["job"]["tool"] == "gmsh");
    CHECK(meshValue["exit"] == 1);
    CHECK(meshValue["signal"].is_null());
    CHECK(meshValue["report"].is_null());
    CHECK(meshValue["events"]["errors"].empty());
    CHECK_MESSAGE(contains(mesh.err, "gmsh exited with code 1"), mesh.err);
    CHECK(fs::exists(dir + "/mesh/gmsh-output.log"));  // the capture; Gmsh never ran, so no gmsh.log (item 14)

    json manual = json::parse(default_case_text());
    manual["reference"]["mode"] = "manual";
    const std::string manualPath = write_file(dir + "/manual.json", manual.dump());
    const Outcome solve = cli({"solve", "run", "--case", manualPath, "--mesh", results_test::data_path("su2-tiny/tiny.su2"),
                               "--dir", dir + "/run"},
                              env);
    CHECK_MESSAGE(solve.code == 3, solve.err);
    const json solveValue = solve.value();
    CHECK(solveValue["job"]["tool"] == "su2");
    CHECK(solveValue["exit"] == 1);
    CHECK(solveValue["forces"].is_null());
    CHECK(solveValue["labels"]["meshPreset"] == "draft");
    CHECK(solveValue["labels"]["physics"] == "inviscid");
    CHECK(solveValue["labels"]["indicative"] == true);
    CHECK(solveValue["labels"]["dragReliable"] == false);
    CHECK_MESSAGE(contains(solve.err, "su2 exited with code 1"), solve.err);

    // run stops at the failed mesh step and prints what it has, the copied reference included.
    const Outcome run = cli({"run", box, "--case", casePath, "--dir", dir + "/work"}, env);
    CHECK_MESSAGE(run.code == 3, run.err);
    const json runValue = run.value();
    CHECK(runValue["stoppedAt"] == "mesh");
    CHECK(runValue["geometry"]["meshable"] == true);
    CHECK(runValue["domain"]["reference"]["area"].get<double>() == doctest::Approx(6.0));
    CHECK(runValue["case"]["reference"]["area"].get<double>() == doctest::Approx(6.0));
    CHECK(runValue["mesh"]["exit"] == 1);
    CHECK(runValue["solver"].is_null());
    CHECK(runValue["crossCheck"].is_null());
    CHECK(runValue["labels"]["convergence"].is_null());

    // An open box is not meshable: run stops before any engine.
    const std::string open = box_stl(dir + "/open.stl", 2.0, 3.0, 1.0, true);
    const Outcome refused = cli({"run", open, "--case", casePath, "--dir", dir + "/work2"}, env);
    CHECK(refused.code == 3);
    CHECK(refused.value()["stoppedAt"] == "geometry");
    CHECK(refused.value()["mesh"].is_null());
    CHECK(!fs::exists(dir + "/work2/mesh"));
}

TEST_CASE("[B] cli: run stopped during the mesh step prints what it has and exits 130") {
    const std::string dir = results_test::fresh_dir("cli-run-stopped");
    const std::string box = box_stl(dir + "/box.stl", 2.0, 3.0, 1.0);
    const std::string casePath = write_file(dir + "/case.json", default_case_text());
    // The "mesher" sends SIGINT to its parent, the CLI, and then waits to be stopped.
    const aerotrace::Environment env{
        R"({"gmsh":["/bin/sh","-c","kill -INT $PPID; sleep 20"],"su2":"/usr/bin/false","threads":1})"};
    const auto start = std::chrono::steady_clock::now();
    const Outcome run = cli({"run", box, "--case", casePath, "--dir", dir + "/work"}, env);
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    CHECK_MESSAGE(run.code == 130, run.err);
    const json value = run.value();
    CHECK(value["stoppedAt"] == "mesh");
    CHECK(value["mesh"]["stopped"] == true);
    CHECK(value["mesh"]["report"].is_null());
    CHECK(value["geometry"]["meshable"] == true);
    CHECK(value["solver"].is_null());
    CHECK_MESSAGE(contains(run.err, "aerotrace: stopped"), run.err);
    CHECK(seconds < 10.0);
}
