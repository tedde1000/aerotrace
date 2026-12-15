#include <doctest/doctest.h>

#include <initializer_list>
#include <string>
#include <string_view>

#include "common/files.hpp"
#include "solver/forces.hpp"
#include "solver_test_support.hpp"

using namespace aero;
using namespace solver_test;

namespace {

bool any_note_contains(const json& notes, const std::string& part) {
    for (const json& note : notes) {
        if (note.get<std::string>().find(part) != std::string::npos) return true;
    }
    return false;
}

// Distinct parts per coefficient, then a per-surface block with other values that
// must not be used (SU2 repeats every coefficient per monitored surface).
const char* const kSyntheticBreakdown = R"(Forces breakdown:

Total CL:       0.500000 | Pressure (   90%):    0.450000 | Friction (    8%):    0.040000 | Momentum (    2%):    0.010000
Total CD:       0.020000 | Pressure (   60%):    0.012000 | Friction (   39%):    0.007800 | Momentum (    1%):    0.000200
Total CSF:     -0.003000 | Pressure (   70%):   -0.002100 | Friction (   30%):   -0.000900 | Momentum (    0%):    0.000000
Total CL/CD:   25.000000 | Pressure (   90%):   37.500000 | Friction (    5%):    5.128205 | Momentum (    5%):   50.000000
Total CMx:      0.001000 | Pressure (   80%):    0.000800 | Friction (   20%):    0.000200 | Momentum (    0%):    0.000000
Total CMy:     -0.100000 | Pressure (   90%):   -0.090000 | Friction (   10%):   -0.010000 | Momentum (    0%):    0.000000
Total CMz:      0.002000 | Pressure (   75%):    0.001500 | Friction (   25%):    0.000500 | Momentum (    0%):    0.000000
Total CFx:      0.018000 | Pressure (   61%):    0.011000 | Friction (   38%):    0.006800 | Momentum (    1%):    0.000200
Total CFy:     -0.003000 | Pressure (   70%):   -0.002100 | Friction (   30%):   -0.000900 | Momentum (    0%):    0.000000
Total CFz:      0.510000 | Pressure (   90%):    0.460000 | Friction (    8%):    0.040000 | Momentum (    2%):    0.010000

Surface name: wall

Total CL    (   99%):    0.111111 | Pressure (   99%):    0.111111 | Friction (    0%):    0.000000 | Momentum (    0%):    0.000000
Total CD    (   99%):    0.222222 | Pressure (   99%):    0.222222 | Friction (    0%):    0.000000 | Momentum (    0%):    0.000000
)";

/// `text` without the "Total NAME" lines of `names`, in the totals and in every surface
/// block. SU2 8.6.0 writes CSF, CMx, CMy and CFz only for a three-dimensional mesh
/// (CFlowOutput::WriteForcesBreakdown puts each under `if (nDim == 3)`), so the real
/// tiny breakdown without those four has the layout of a two-dimensional run's file.
std::string without_totals(const std::string& text, std::initializer_list<const char*> names) {
    std::string kept;
    for (const std::string& line : split(text, '\n')) {
        const std::string_view trimmed = trim(line);
        bool drop = false;
        for (const char* name : names) {
            const std::string start = std::string("Total ") + name;
            drop = drop || (starts_with(trimmed, start) && trimmed.size() > start.size() &&
                            (trimmed[start.size()] == ':' || trimmed[start.size()] == ' '));
        }
        if (!drop) kept += line + "\n";
    }
    return kept;
}

void check_parts(const json& coefficient, double value) {
    CHECK(coefficient["total"] == value);
    CHECK(coefficient["pressure"] == value);
    CHECK(coefficient["friction"] == 0.0);
    CHECK(coefficient["momentum"] == 0.0);
}

} // namespace

TEST_CASE("forces from the real forces_breakdown.dat") {
    const std::string runDir = fresh_dir("solver-forces-tiny");
    copy_tiny_run(runDir, {"forces_breakdown.dat", "history.csv", "solver.log"});
    const Case value = tracer_case();
    const json forces = run_forces(value, runDir);

    CHECK(forces["source"] == "solver");
    check_parts(forces["coefficients"]["cl"], 0.389545);
    check_parts(forces["coefficients"]["cd"], 0.006111);
    check_parts(forces["coefficients"]["csf"], -0.002125);
    check_parts(forces["coefficients"]["cmx"], -0.004786);
    check_parts(forces["coefficients"]["cmy"], -0.079041);
    check_parts(forces["coefficients"]["cmz"], 0.009854);
    check_parts(forces["coefficients"]["cfx"], -0.027863);
    check_parts(forces["coefficients"]["cfy"], -0.002125);
    check_parts(forces["coefficients"]["cfz"], 0.388595);
    CHECK(forces["liftToDrag"] == 63.743691);

    // SU2 reports "Reference pressure: 1102.5 Pa" (rho V^2) for this run: q is half of it.
    const double q = flow_state(value).dynamicPressure;
    CHECK(q == doctest::Approx(1102.5 / 2.0).epsilon(1e-6));
    CHECK(forces["reference"]["dynamicPressure"].get<double>() == q);
    CHECK(forces["reference"]["area"] == 4.0);
    CHECK(forces["reference"]["length"] == 1.0);
    CHECK(forces["reference"]["momentOrigin"] == json::array({0.25, 0.0, 0.0}));
    CHECK(forces["forces"]["lift"].get<double>() == doctest::Approx(0.389545 * q * 4.0).epsilon(1e-12));
    CHECK(forces["forces"]["drag"].get<double>() == doctest::Approx(0.006111 * q * 4.0).epsilon(1e-12));
    CHECK(forces["forces"]["side"].get<double>() == doctest::Approx(-0.002125 * q * 4.0).epsilon(1e-12));
    CHECK(forces["forces"]["lift"].get<double>() == doctest::Approx(858.947).epsilon(1e-5));

    REQUIRE(forces["notes"].size() == 1);
    CHECK(any_note_contains(forces["notes"], "friction is zero by construction"));
    CHECK(any_note_contains(forces["notes"], "Pressure drag on coarse meshes is unreliable"));
}

TEST_CASE("without forces_breakdown.dat the last history row is used") {
    const std::string runDir = fresh_dir("solver-forces-history");
    copy_tiny_run(runDir, {"history.csv"});
    const Case value = tracer_case();
    const json forces = run_forces(value, runDir);

    CHECK(forces["source"] == "history");
    CHECK(forces["coefficients"]["cl"]["total"] == 0.3895449394);
    CHECK(forces.at("coefficients").at("cl").at("pressure").is_null());
    CHECK(forces.at("coefficients").at("cl").at("friction").is_null());
    CHECK(forces.at("coefficients").at("cl").at("momentum").is_null());
    CHECK(forces["coefficients"]["cd"]["total"] == 0.00611111365);
    CHECK(forces["coefficients"]["cfz"]["total"] == 0.3885952221);
    CHECK(forces["liftToDrag"] == 63.74369087);
    const double q = flow_state(value).dynamicPressure;
    CHECK(forces["forces"]["lift"].get<double>() == doctest::Approx(0.3895449394 * q * 4.0).epsilon(1e-12));
    CHECK(any_note_contains(forces["notes"], "last row of history.csv (38 iterations)"));
}

TEST_CASE("a Total line without a name is a format error, not an internal one") {
    try {
        parse_forces_breakdown("Total | x\n");
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_FORMAT);
    }
}

TEST_CASE("no forces yet, an incomplete breakdown, a malformed line") {
    const std::string runDir = fresh_dir("solver-forces-errors");
    try {
        run_forces(tracer_case(), runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_IO);
    }
    CHECK_THROWS_AS(run_forces(tracer_case(), join_path(runDir, "missing")), Error);

    const std::string full = read_file(data_path("solver/tiny/forces_breakdown.dat"));
    const std::string truncated = full.substr(0, full.find("Total CMz"));
    try {
        parse_forces_breakdown(truncated);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_FORMAT);
        CHECK(std::string(e.what()).find("no total for CMz") != std::string::npos);
    }
    try {
        parse_forces_breakdown("Total CL:  abc | Pressure ( 99%): 0.1 | Friction ( 0%): 0 | Momentum ( 0%): 0\n");
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_FORMAT);
        CHECK(std::string(e.what()).find("line 1") != std::string::npos);
    }
}

TEST_CASE("a two-dimensional run's breakdown is refused as unsupported, not called incomplete") {
    // NEXT_SESSION (P13, P14): `solve run` ended with "forces_breakdown.dat has no total for
    // CSF; the file is incomplete or was not written by SU2" on every 2-D run, although
    // the file was complete and SU2's.
    const std::string full = read_file(data_path("solver/tiny/forces_breakdown.dat"));
    const std::string planar = without_totals(full, {"CSF", "CMx", "CMy", "CFz"});
    REQUIRE(planar.find("Total CL:") != std::string::npos);
    REQUIRE(planar.find("Total CFy:") != std::string::npos);
    REQUIRE(planar.find("CSF") == std::string::npos);
    REQUIRE(planar.find("CFz") == std::string::npos);
    try {
        parse_forces_breakdown(planar);
        FAIL("expected an error");
    } catch (const Error& e) {
        const std::string message = e.what();
        CHECK(e.code() == AERO_ERR_UNSUPPORTED);
        CHECK(message.find("two-dimensional") != std::string::npos);
        CHECK(message.find("incomplete") == std::string::npos);
    }

    // Through run_forces, once SU2 has finished: the same refusal, and no silent fall
    // back to the history (whose CSF, CMx, CMy and CFz columns SU2 writes in 2-D too).
    const std::string runDir = fresh_dir("solver-forces-planar");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    write_file(join_path(runDir, "forces_breakdown.dat"), planar);
    try {
        run_forces(tracer_case(), runDir);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_UNSUPPORTED);
        CHECK(std::string(e.what()).find("two-dimensional") != std::string::npos);
    }
}

TEST_CASE("a breakdown that is neither complete nor a two-dimensional run's stays a format error") {
    const std::string full = read_file(data_path("solver/tiny/forces_breakdown.dat"));
    const auto missing = [&](std::initializer_list<const char*> dropped, const char* reported) {
        try {
            parse_forces_breakdown(without_totals(full, dropped));
            FAIL("expected an error");
        } catch (const Error& e) {
            CHECK(e.code() == AERO_ERR_FORMAT);
            CHECK(std::string(e.what()).find(std::string("no total for ") + reported) != std::string::npos);
        }
    };
    missing({"CSF"}, "CSF");                              // a 3-D file short of one total
    missing({"CSF", "CMx", "CMy"}, "CSF");                // CFz present: not a 2-D file
    // A 2-D file short of one of its own totals is incomplete: the first missing name is reported.
    missing({"CSF", "CMx", "CMy", "CFz", "CMz"}, "CSF");
    missing({"CSF", "CMx", "CMy", "CFz", "CL"}, "CL");
    CHECK(parse_forces_breakdown(without_totals(full, {})).size() == 10);  // the helper keeps the rest
}

TEST_CASE("pressure, friction and momentum parts are kept apart, from the first block") {
    const auto parts = parse_forces_breakdown(kSyntheticBreakdown);
    CHECK(parts.at("CL").total == 0.5);
    CHECK(parts.at("CL").pressure == 0.45);
    CHECK(parts.at("CL").friction == 0.04);
    CHECK(parts.at("CL").momentum == 0.01);
    CHECK(parts.at("CD").total == 0.02);
    CHECK(parts.at("CD").pressure == 0.012);
    CHECK(parts.at("CD").friction == 0.0078);
    CHECK(parts.at("CD").momentum == 0.0002);
    CHECK(parts.at("CMy").friction == -0.01);
    CHECK(parts.at("CL/CD").total == 25.0);

    const std::string runDir = fresh_dir("solver-forces-parts");
    write_file(join_path(runDir, "forces_breakdown.dat"), kSyntheticBreakdown);
    write_file(join_path(runDir, "solver.log"), "------------------------- Exit Success (SU2_CFD) ------------------------\n");
    Case value = tracer_case();
    value.solver.physics = Physics::Laminar;
    const json forces = run_forces(value, runDir);
    const json& cd = forces.at("coefficients").at("cd");
    CHECK(cd.at("total") == 0.02);
    CHECK(cd.at("pressure") == 0.012);
    CHECK(cd.at("friction") == 0.0078);
    CHECK(cd.at("momentum") == 0.0002);
    const double q = flow_state(value).dynamicPressure;
    CHECK(forces.at("forces").at("drag").get<double>() == doctest::Approx(0.02 * q * 4.0).epsilon(1e-12));
    CHECK(forces.at("forces").at("lift").get<double>() == doctest::Approx(0.5 * q * 4.0).epsilon(1e-12));
    CHECK(forces.at("notes").empty());  // viscous, no sideslip
}

TEST_CASE("while SU2 runs, the breakdown may be old: the last history row is used") {
    const std::string runDir = fresh_dir("solver-forces-running");
    copy_tiny_run(runDir, {"forces_breakdown.dat", "history.csv"});
    write_file(join_path(runDir, "solver.log"), "Iterating...\n");  // no "Exit Success" yet
    const json forces = run_forces(tracer_case(), runDir);
    CHECK(forces.at("source") == "history");
    CHECK(forces.at("coefficients").at("cl").at("total") == 0.3895449394);
    CHECK(forces.at("coefficients").at("cl").at("pressure").is_null());
    CHECK(any_note_contains(forces.at("notes"),
                            "The run has not finished, and SU2 rewrites forces_breakdown.dat only every 250 iterations"));
}

TEST_CASE("forces use the case the run was prepared with") {
    const std::string runDir = fresh_dir("solver-forces-snapshot");
    copy_tiny_run(runDir, {"forces_breakdown.dat", "solver.log"});
    const Case prepared = tracer_case();
    write_file(join_path(runDir, "case.snapshot.json"), case_to_json(prepared).dump(2));
    Case edited = prepared;
    edited.reference.area = 2.0;
    edited.flow.speed = 40.0;

    const json forces = run_forces(edited, runDir);
    const double q = flow_state(prepared).dynamicPressure;
    CHECK(forces.at("reference").at("area") == 4.0);
    CHECK(forces.at("reference").at("dynamicPressure").get<double>() == q);
    CHECK(forces.at("forces").at("lift").get<double>() == doctest::Approx(0.389545 * q * 4.0).epsilon(1e-12));
    CHECK(any_note_contains(forces.at("notes"), "differs from the one this run was prepared with"));

    const json same = run_forces(prepared, runDir);
    CHECK_FALSE(any_note_contains(same.at("notes"), "differs from the one this run was prepared with"));
}

TEST_CASE("the first occurrence of each coefficient counts") {
    const auto parts = parse_forces_breakdown(read_file(data_path("solver/tiny/forces_breakdown.dat")));
    CHECK(parts.size() == 10);
    CHECK(parts.at("CL").total == 0.389545);
    CHECK(parts.at("CL/CD").total == 63.743691);
    CHECK(parts.at("CMz").pressure == 0.009854);
}

TEST_CASE("notes follow the physics; with alpha and beta both non-zero CL, CD and CSF are projected on the case's axes") {
    // Rewritten for D-032 (tilt-as-flow-angle.md section 7): the old note on SU2's sideslip is gone.
    const std::string runDir = fresh_dir("solver-forces-notes");
    copy_tiny_run(runDir, {"forces_breakdown.dat", "solver.log"});
    Case value = tracer_case();
    value.solver.physics = Physics::RansSA;
    value.flow.betaDeg = 5.0;
    const json forces = run_forces(value, runDir);
    CHECK_FALSE(any_note_contains(forces["notes"], "friction is zero"));
    CHECK(any_note_contains(forces["notes"], "projected on the case's wind axes by AeroCore from SU2's CFx-CFz"));
    CHECK_FALSE(any_note_contains(forces["notes"], "SU2 used a sideslip angle"));
    CHECK_FALSE(any_note_contains(forces["notes"], "Model meshed unrotated"));
    value.flow.betaDeg = 0.0;  // SU2's axes are the case's: SU2's values pass through, without the note
    CHECK_FALSE(any_note_contains(run_forces(value, runDir)["notes"], "projected on the case's wind axes"));
}
