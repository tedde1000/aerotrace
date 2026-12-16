#include <doctest/doctest.h>

#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "solver/forces.hpp"
#include "solver/history.hpp"
#include "solver/status.hpp"
#include "solver_test_support.hpp"

// D-032, tilt-as-flow-angle.md section 7 and test 5: CL, CD and CSF on the case's wind
// axes. Synthetic SU2 files with known mesh-frame F_m and M_m; the expected values come
// from hand-written rotations, never from the core's matrices.

using namespace aero;
using namespace solver_test;

namespace {

constexpr double kDeg = 3.14159265358979323846 / 180.0;

struct Parts {
    double total, pressure, friction, momentum;
};

/// Mesh-frame totals and parts; CL, CD, CSF and CL/CD as SU2 printed them on its own axes.
const std::map<std::string, Parts> kMesh = {
    {"CFx", {0.010000, 0.008000, 0.002000, 0.0}},   {"CFy", {0.020000, 0.020000, 0.0, 0.0}},
    {"CFz", {0.300000, 0.299000, 0.001000, 0.0}},   {"CMx", {0.001000, 0.001000, 0.0, 0.0}},
    {"CMy", {-0.050000, -0.050000, 0.0, 0.0}},      {"CMz", {0.004000, 0.004000, 0.0, 0.0}},
    {"CL", {0.111111, 0.111111, 0.0, 0.0}},         {"CD", {0.222222, 0.222222, 0.0, 0.0}},
    {"CSF", {0.333333, 0.333333, 0.0, 0.0}},        {"CL/CD", {0.500000, 0.500000, 0.0, 0.0}}};

std::string breakdown_text() {
    std::string text = "Surface forces breakdown:\n\n";
    char line[256];
    for (const auto& [name, p] : kMesh) {
        std::snprintf(line, sizeof line,
                      "Total %s: %10.6f | Pressure (  0%%): %10.6f | Friction (  0%%): %10.6f | Momentum (  0%%): %10.6f\n",
                      name.c_str(), p.total, p.pressure, p.friction, p.momentum);
        text += line;
    }
    return text;
}

const char* const kHistory =
    "\"Inner_Iter\",\"rms[P]\",\"CD\",\"CL\",\"CSF\",\"CMx\",\"CMy\",\"CMz\",\"CFx\",\"CFy\",\"CFz\",\"CEff\",\"relrms[P]\"\n"
    "0,-1.5,0.2,0.1,0.3,0.002,-0.04,0.005,0.02,0.03,0.25,0.5,0\n"
    "1,-2.5,0.222222,0.111111,0.333333,0.001,-0.05,0.004,0.01,0.02,0.3,0.5,-1\n";

json literal_record(const std::vector<double>& matrix) {
    json record = json::object();
    record["rotationDeg"] = json::array({0.0, 0.0, 0.0});
    record["about"] = json::array({0.0, 0.0, 0.0});
    record["matrix"] = matrix;
    return record;
}

/// A finished run (solver.log of the tiny run) with the synthetic files, the snapshot and,
/// when given, a meshToWind record.
std::string make_run(const std::string& name, const Case& snapshot, const json& record) {
    const std::string dir = fresh_dir(name);
    copy_tiny_run(dir, {"solver.log"});
    write_file(join_path(dir, "forces_breakdown.dat"), breakdown_text());
    write_file(join_path(dir, "history.csv"), kHistory);
    write_file(join_path(dir, "case.snapshot.json"), dump_json_pretty(case_to_json(snapshot)));
    json inputs = json::object();
    inputs["engine"] = "su2";
    if (!record.is_null()) inputs["meshToWind"] = record;
    write_file(join_path(dir, "run-inputs.json"), dump_json_pretty(inputs));
    return dir;
}

Case angles(double alphaDeg, double betaDeg, Vec3 rotationDeg = {}) {
    Case value = tracer_case();
    value.flow.alphaDeg = alphaDeg;
    value.flow.betaDeg = betaDeg;
    value.geometry.rotationDeg = rotationDeg;
    return value;
}

double coefficient(const json& forces, const char* name, const char* part = "total") {
    return forces.at("coefficients").at(name).at(part).get<double>();
}

bool same_bits(double a, double b) { return std::memcmp(&a, &b, sizeof a) == 0; }

bool has_note(const json& forces, const std::string& fragment) {
    for (const json& note : forces.at("notes")) {
        if (note.get<std::string>().find(fragment) != std::string::npos) return true;
    }
    return false;
}

} // namespace

TEST_CASE("D-032: a roll of +90 deg takes a mesh-frame +Z force to wind -Y; each part is turned and projected") {
    // Rx(90) column-major: (x, y, z) -> (x, -z, y).
    const json roll = literal_record({1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1});
    const std::string dir = make_run("wind-axes-roll", angles(0.0, 0.0, {90.0, 0.0, 0.0}), roll);
    const json forces = run_forces(angles(0.0, 0.0), dir);
    CHECK(forces.at("source") == "solver");
    CHECK(coefficient(forces, "cfx") == doctest::Approx(0.01));
    CHECK(coefficient(forces, "cfy") == doctest::Approx(-0.3));
    CHECK(coefficient(forces, "cfz") == doctest::Approx(0.02));
    CHECK(coefficient(forces, "cmy") == doctest::Approx(-0.004));
    CHECK(coefficient(forces, "cmz") == doctest::Approx(-0.05));
    // At alpha = beta = 0: lift +Z, drag +X, side +Y.
    CHECK(coefficient(forces, "cl") == doctest::Approx(0.02));
    CHECK(coefficient(forces, "cd") == doctest::Approx(0.01));
    CHECK(coefficient(forces, "csf") == doctest::Approx(-0.3));
    CHECK(coefficient(forces, "csf", "friction") == doctest::Approx(-0.001));
    CHECK(coefficient(forces, "cd", "friction") == doctest::Approx(0.002));
    CHECK(coefficient(forces, "cl", "pressure") == doctest::Approx(0.02));
    CHECK(forces.at("liftToDrag").get<double>() == doctest::Approx(2.0));  // the new ratio, never turned
    CHECK(has_note(forces, "projected on the case's wind axes by AeroCore"));
    CHECK(has_note(forces, "Model meshed unrotated; the flow was turned by the rotation (D-032)"));
}

TEST_CASE("D-032: yaw with pitch and a translation, at alpha 3 and beta -2: R written out by hand") {
    GeometryPlacement placement;
    placement.rotationDeg = {0.0, 10.0, 20.0};
    placement.translation = {0.3, -0.2, 0.1};  // moves points, never vectors
    const std::string dir = make_run("wind-axes-yaw-pitch", angles(3.0, -2.0, placement.rotationDeg),
                                     mesh_to_wind_json(placement));
    const json forces = run_forces(angles(3.0, -2.0), dir);
    // Rz(20)·Ry(10) = [[cz cy, -sz, cz sy], [sz cy, cz, sz sy], [-sy, 0, cy]].
    const double cz = std::cos(20 * kDeg), sz = std::sin(20 * kDeg), cy = std::cos(10 * kDeg), sy = std::sin(10 * kDeg);
    const auto turn = [&](double x, double y, double z) {
        return Vec3{cz * cy * x - sz * y + cz * sy * z, sz * cy * x + cz * y + sz * sy * z, -sy * x + cy * z};
    };
    const Vec3 f = turn(0.01, 0.02, 0.3);
    const Vec3 m = turn(0.001, -0.05, 0.004);
    const double a = 3 * kDeg, b = -2 * kDeg;
    const Vec3 lift{-std::sin(a), 0.0, std::cos(a)};
    const Vec3 drag{std::cos(a) * std::cos(b), std::sin(b), std::sin(a) * std::cos(b)};
    const Vec3 side{-std::sin(b) * std::cos(a), std::cos(b), -std::sin(b) * std::sin(a)};
    CHECK(coefficient(forces, "cfx") == doctest::Approx(f.x).epsilon(1e-12));
    CHECK(coefficient(forces, "cfy") == doctest::Approx(f.y).epsilon(1e-12));
    CHECK(coefficient(forces, "cfz") == doctest::Approx(f.z).epsilon(1e-12));
    CHECK(coefficient(forces, "cmx") == doctest::Approx(m.x).epsilon(1e-12));
    CHECK(coefficient(forces, "cmy") == doctest::Approx(m.y).epsilon(1e-12));
    CHECK(coefficient(forces, "cmz") == doctest::Approx(m.z).epsilon(1e-12));
    CHECK(coefficient(forces, "cl") == doctest::Approx(dot(f, lift)).epsilon(1e-12));
    CHECK(coefficient(forces, "cd") == doctest::Approx(dot(f, drag)).epsilon(1e-12));
    CHECK(coefficient(forces, "csf") == doctest::Approx(dot(f, side)).epsilon(1e-12));
    CHECK(forces.at("liftToDrag").get<double>() == doctest::Approx(dot(f, lift) / dot(f, drag)).epsilon(1e-12));
    const double q = forces.at("reference").at("dynamicPressure").get<double>();
    CHECK(forces.at("forces").at("drag").get<double>() == doctest::Approx(dot(f, drag) * q * 4.0).epsilon(1e-12));
}

TEST_CASE("D-032: the pass-through predicate: SU2's values bit for bit only without a record and with alpha or beta 0") {
    for (const Case& run : {angles(4.0, 0.0), angles(0.0, 3.0), angles(5.0, 0.0, {0.0, 5.0, 0.0})}) {
        // The last: a run from before D-032 whose snapshot has a rotation and no record; R never comes from it.
        const std::string dir = make_run("wind-axes-pass", run, json());
        const json forces = run_forces(run, dir);
        CHECK(same_bits(coefficient(forces, "cl"), 0.111111));
        CHECK(same_bits(coefficient(forces, "cd"), 0.222222));
        CHECK(same_bits(coefficient(forces, "csf"), 0.333333));
        CHECK(same_bits(coefficient(forces, "cfz"), 0.3));
        CHECK(same_bits(forces.at("liftToDrag").get<double>(), 0.5));
        CHECK_FALSE(has_note(forces, "projected on the case's wind axes"));
        const History history = read_wind_history(dir, nullptr);
        CHECK(same_bits(history.find("cl")->values.back(), 0.111111));
        CHECK(same_bits(history.find("liftToDrag")->values.back(), 0.5));
    }

    // R = I with alpha and beta both non-zero: recomputed from SU2's components, which stay as they are.
    const Case both = angles(4.0, 3.0, {0.0, 5.0, 0.0});  // the snapshot's rotation is not applied (no record)
    const std::string dir = make_run("wind-axes-both", both, json());
    const json forces = run_forces(both, dir);
    const double a = 4 * kDeg, b = 3 * kDeg;
    const Vec3 f{0.01, 0.02, 0.3};
    CHECK(same_bits(coefficient(forces, "cfz"), 0.3));
    CHECK(same_bits(coefficient(forces, "cmy"), -0.05));
    CHECK(coefficient(forces, "cl") == doctest::Approx(-std::sin(a) * f.x + std::cos(a) * f.z).epsilon(1e-12));
    CHECK(coefficient(forces, "cd") ==
          doctest::Approx(std::cos(a) * std::cos(b) * f.x + std::sin(b) * f.y + std::sin(a) * std::cos(b) * f.z)
              .epsilon(1e-12));
    CHECK(coefficient(forces, "csf") ==
          doctest::Approx(-std::sin(b) * std::cos(a) * f.x + std::cos(b) * f.y - std::sin(b) * std::sin(a) * f.z)
              .epsilon(1e-12));
    CHECK(has_note(forces, "projected on the case's wind axes by AeroCore"));
    CHECK_FALSE(has_note(forces, "Model meshed unrotated"));
}

TEST_CASE("D-032: history and status are turned row by row; residuals stay; CEff is the new ratio") {
    const json roll = literal_record({1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1});
    const std::string dir = make_run("wind-axes-history", angles(0.0, 0.0, {90.0, 0.0, 0.0}), roll);
    const json series = history_json(read_wind_history(dir, nullptr), 0).at("series");
    // Row 0: F_m = (0.02, 0.03, 0.25) -> (0.02, -0.25, 0.03); M_m = (0.002, -0.04, 0.005) -> (0.002, -0.005, -0.04).
    CHECK(series.at("cfy")[0].get<double>() == doctest::Approx(-0.25));
    CHECK(series.at("cfz")[0].get<double>() == doctest::Approx(0.03));
    CHECK(series.at("cmz")[0].get<double>() == doctest::Approx(-0.04));
    CHECK(series.at("cl")[0].get<double>() == doctest::Approx(0.03));
    CHECK(series.at("cd")[0].get<double>() == doctest::Approx(0.02));
    CHECK(series.at("csf")[0].get<double>() == doctest::Approx(-0.25));
    CHECK(series.at("liftToDrag")[0].get<double>() == doctest::Approx(1.5));
    CHECK(series.at("rmsPressure")[1].get<double>() == -2.5);
    CHECK(series.at("cl")[1].get<double>() == doctest::Approx(0.02));

    const json status = run_status(angles(0.0, 0.0), dir);
    CHECK(status.at("coefficients").at("cl").get<double>() == doctest::Approx(0.02));
    CHECK(status.at("coefficients").at("csf").get<double>() == doctest::Approx(-0.3));
    CHECK(status.at("coefficients").at("cmy").get<double>() == doctest::Approx(-0.004));
    CHECK(status.at("coefficients").at("liftToDrag").get<double>() == doctest::Approx(2.0));
    // The live fallback of the forces reads the same turned row.
    write_file(join_path(dir, "solver.log"), "running\n");
    const json live = run_forces(angles(0.0, 0.0), dir);
    CHECK(live.at("source") == "history");
    CHECK(coefficient(live, "cl") == doctest::Approx(0.02));
    CHECK(coefficient(live, "cfy") == doctest::Approx(-0.3));

    // Never only some components: a missing column is a format error; no row yet is no error.
    write_file(join_path(dir, "history.csv"), "\"Inner_Iter\",\"CL\",\"CD\",\"CFx\",\"CFy\",\"CFz\",\"CMx\",\"CMy\"\n0,1,1,1,1,1,1,1\n");
    try {
        read_wind_history(dir, nullptr);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_FORMAT);
        CHECK(std::string(e.what()).find("CMz") != std::string::npos);
    }
    write_file(join_path(dir, "history.csv"), "");
    CHECK(read_wind_history(dir, nullptr).rows == 0);
}

TEST_CASE("D-032: a malformed record, or a record without a snapshot, is a format error, never the identity") {
    const json roll = literal_record({1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1});
    const std::string dir = make_run("wind-axes-malformed", angles(0.0, 0.0), literal_record({1, 2, 3}));
    const auto expect_format = [&](const std::string& fragment) {
        try {
            read_wind_history(dir, nullptr);
            FAIL("expected an error");
        } catch (const Error& e) {
            CHECK(e.code() == AERO_ERR_FORMAT);
            CHECK_MESSAGE(std::string(e.what()).find(fragment) != std::string::npos, e.what());
        }
    };
    expect_format("meshToWind.matrix");
    json scaled = roll;
    scaled["matrix"][0] = 2.0;  // not a rotation
    write_file(join_path(dir, "run-inputs.json"), json{{"meshToWind", scaled}}.dump());
    expect_format("meshToWind.matrix");
    json mirror = roll;
    mirror["matrix"] = json::array({1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1});  // orthogonal, det -1
    write_file(join_path(dir, "run-inputs.json"), json{{"meshToWind", mirror}}.dump());
    expect_format("meshToWind.matrix");
    write_file(join_path(dir, "run-inputs.json"), "{ not json");
    expect_format("run-inputs.json cannot be read");
    write_file(join_path(dir, "run-inputs.json"), json{{"meshToWind", roll}}.dump());
    std::filesystem::remove(std::filesystem::u8path(join_path(dir, "case.snapshot.json")));
    expect_format("no case.snapshot.json");
}
