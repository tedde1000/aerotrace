#include <doctest/doctest.h>

#include <string>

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

void check_parts(const json& coefficient, double value) {
    CHECK(coefficient["total"] == value);
    CHECK(coefficient["pressure"] == value);
    CHECK(coefficient["friction"] == 0.0);
    CHECK(coefficient["momentum"] == 0.0);
}

} // namespace

TEST_CASE("forces from the real forces_breakdown.dat") {
    const std::string runDir = fresh_dir("solver-forces-tiny");
    copy_tiny_run(runDir, {"forces_breakdown.dat", "history.csv"});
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
}

TEST_CASE("without forces_breakdown.dat the last history row is used") {
    const std::string runDir = fresh_dir("solver-forces-history");
    copy_tiny_run(runDir, {"history.csv"});
    const Case value = tracer_case();
    const json forces = run_forces(value, runDir);

    CHECK(forces["source"] == "history");
    CHECK(forces["coefficients"]["cl"]["total"] == 0.3895449394);
    CHECK(forces["coefficients"]["cl"]["pressure"].is_null());
    CHECK(forces["coefficients"]["cl"]["friction"].is_null());
    CHECK(forces["coefficients"]["cd"]["total"] == 0.00611111365);
    CHECK(forces["coefficients"]["cfz"]["total"] == 0.3885952221);
    CHECK(forces["liftToDrag"] == 63.74369087);
    const double q = flow_state(value).dynamicPressure;
    CHECK(forces["forces"]["lift"].get<double>() == doctest::Approx(0.3895449394 * q * 4.0).epsilon(1e-12));
    CHECK(any_note_contains(forces["notes"], "last row of history.csv (38 iterations)"));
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

TEST_CASE("the first occurrence of each coefficient counts") {
    const auto parts = parse_forces_breakdown(read_file(data_path("solver/tiny/forces_breakdown.dat")));
    CHECK(parts.size() == 10);
    CHECK(parts.at("CL").total == 0.389545);
    CHECK(parts.at("CL/CD").total == 63.743691);
    CHECK(parts.at("CMz").pressure == 0.009854);
}

TEST_CASE("notes follow the physics and SU2's sideslip definition") {
    const std::string runDir = fresh_dir("solver-forces-notes");
    copy_tiny_run(runDir, {"forces_breakdown.dat"});
    Case value = tracer_case();
    value.solver.physics = Physics::RansSA;
    value.flow.betaDeg = 5.0;
    const json forces = run_forces(value, runDir);
    CHECK_FALSE(any_note_contains(forces["notes"], "friction is zero"));
    CHECK(any_note_contains(forces["notes"], "SU2 used a sideslip angle of 5.0190 deg, not the case's 5 deg"));
}
