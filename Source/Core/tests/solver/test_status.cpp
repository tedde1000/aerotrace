#include <doctest/doctest.h>

#include <string>
#include <vector>

#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/status.hpp"
#include "solver_test_support.hpp"

using namespace aero;
using namespace solver_test;

namespace {

/// A history.csv in SU2's layout with the columns status reads.
std::string synthetic_history(const std::vector<std::string>& rmsPressure, double cl, double cd) {
    std::string text = "\"Inner_Iter\",     \"rms[P]\"     ,       \"CD\"       ,       \"CL\"       \n";
    for (std::size_t i = 0; i < rmsPressure.size(); ++i) {
        text += std::to_string(i) + ", " + rmsPressure[i] + ", " + format_number(cd) + ", " + format_number(cl) + "\n";
    }
    return text;
}

std::vector<std::string> numbers(const std::vector<double>& values) {
    std::vector<std::string> result;
    for (double v : values) result.push_back(format_number(v));
    return result;
}

std::string su2_error_block(const std::string& message) {
    return "\n\nError in \"void CDriver::Something()\": \n"
           "-------------------------------------------------------------------------\n" +
           message +
           "\n------------------------------ Error Exit -------------------------------\n\n\n";
}

bool contains(const json& text, const std::string& part) {
    return text.get<std::string>().find(part) != std::string::npos;
}

} // namespace

TEST_CASE("the real tiny run converged by SU2's own residual measure") {
    const std::string runDir = fresh_dir("solver-status-tiny");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    const json status = run_status(tracer_case(), runDir);  // 4 orders, window 100, tolerance 1e-5

    CHECK(status["state"] == "converged");
    CHECK(status["iterations"] == 38);
    CHECK(status["finished"] == true);
    // relrms[P] of the last row: -4.157879649, measured from the largest rms[P] (-2.156607973,
    // iteration 1). First minus latest would be only 3.493037552.
    CHECK(status["residualDrop"].get<double>() == doctest::Approx(4.157879649).epsilon(1e-9));
    CHECK(status["coefficients"]["cl"] == 0.3895449394);
    CHECK(status["coefficients"]["cd"] == 0.00611111365);
    CHECK(status["coefficients"]["cmy"] == -0.07904080036);
    CHECK(status["coefficients"]["liftToDrag"] == 63.74369087);
    CHECK(status["coefficientChange"]["window"] == 38);
    CHECK(status.at("coefficientChange").at("judged") == false);  // 38 rows < window of 100
    CHECK(status["coefficientChange"]["cl"].get<double>() == doctest::Approx(0.192241192).epsilon(1e-8));
    CHECK(status["coefficientChange"]["cd"].get<double>() == doctest::Approx(0.181844574).epsilon(1e-8));
    INFO(status["message"]);
    CHECK(contains(status["message"], "4.16 orders of magnitude from its largest value (target 4.00)"));
    CHECK(contains(status["message"], "judged over 100 iterations and the run has 38, so it was not judged"));
    CHECK(contains(status["message"], "CL changed by 1.09e-7 and CD by 2.22e-8 over the last 10 iterations"));
}

TEST_CASE("the real tiny run is converged by criteria its data meets") {
    const std::string runDir = fresh_dir("solver-status-tiny-converged");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    Case value = tracer_case();
    value.solver.convergence.residualReduction = 3.0;
    value.solver.convergence.coefficientWindow = 10;
    const json status = run_status(value, runDir);

    CHECK(status["state"] == "converged");
    CHECK(status["coefficientChange"]["window"] == 10);
    CHECK(status.at("coefficientChange").at("judged") == true);
    CHECK(status["coefficientChange"]["cl"].get<double>() == doctest::Approx(1.093e-7).epsilon(1e-3));
    CHECK(status["coefficientChange"]["cd"].get<double>() == doctest::Approx(2.2159e-8).epsilon(1e-3));
    INFO(status["message"]);
    CHECK(starts_with(status["message"].get<std::string>(), "The run converged"));
}

TEST_CASE("the coefficient criterion decides once the residual target is met") {
    const std::string runDir = fresh_dir("solver-status-tiny-moving");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    Case value = tracer_case();
    value.solver.convergence.residualReduction = 3.0;  // met: 4.16 orders
    value.solver.convergence.coefficientWindow = 30;   // the last 30 rows still move
    const json status = run_status(value, runDir);
    CHECK(status.at("state") == "maxIterations");
    CHECK(status.at("coefficientChange").at("window") == 30);
    CHECK(status.at("coefficientChange").at("judged") == true);
    CHECK(status.at("coefficientChange").at("cl").get<double>() == doctest::Approx(0.0055802844).epsilon(1e-6));
    INFO(status.at("message"));
    CHECK(contains(status.at("message"), "NOT converged: SU2 stopped after 38 of 1000 iterations"));
    CHECK(contains(status.at("message"), "CL changed by 0.00558 and CD by 4.61e-4 over the last 30 iterations"));
}

TEST_CASE("diverging runs") {
    const std::string runDir = fresh_dir("solver-status-diverging");

    write_file(join_path(runDir, "history.csv"), synthetic_history(numbers({-3, -4, -5, -6, -2.5}), 0.3, 0.02));
    json status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "diverged");
    CHECK(contains(status["message"], "risen 3.50 orders of magnitude"));

    write_file(join_path(runDir, "history.csv"), synthetic_history({"-3", "-4", "nan"}, 0.3, 0.02));
    status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "diverged");
    CHECK(status.at("residualDrop").is_null());
    CHECK(contains(status["message"], "at iteration 2"));

    // A non-finite coefficient with a falling residual is divergence too.
    write_file(join_path(runDir, "history.csv"), "\"Inner_Iter\",\"rms[P]\",\"CD\",\"CL\"\n"
                                                 "0, -1, 0.02, 0.3\n1, -3, 0.02, 0.3\n2, -5.5, 0.02, nan\n");
    status = run_status(tracer_case(), runDir);
    CHECK(status.at("state") == "diverged");
    CHECK(status.at("coefficients").at("cl").is_null());
    CHECK(contains(status.at("message"), "at iteration 2"));

    write_file(join_path(runDir, "history.csv"), synthetic_history(numbers({-3, -3.5}), 0.3, 0.02));
    write_file(join_path(runDir, "solver.log"), "Iterating...\n" + su2_error_block("SU2 has diverged (NaN detected)."));
    status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "diverged");
    CHECK(status["finished"] == false);
    CHECK(contains(status["message"], "SU2 has diverged (NaN detected)."));
}

namespace {

/// A history.csv with rms[P] and SU2's relrms[P] (rms[P] minus its running largest value,
/// COutput.cpp), as SU2 writes it, CL and CD constant.
std::string history_with_relative(const std::vector<double>& rmsPressure) {
    std::string text = "\"Inner_Iter\",\"rms[P]\",\"relrms[P]\",\"CD\",\"CL\"\n";
    double largest = rmsPressure.front();
    for (std::size_t i = 0; i < rmsPressure.size(); ++i) {
        largest = std::max(largest, rmsPressure[i]);
        text += std::to_string(i) + ", " + format_number(rmsPressure[i]) + ", " +
                format_number(rmsPressure[i] - largest) + ", 0.0013, 0\n";
    }
    return text;
}

} // namespace

TEST_CASE("a zero-thickness body's machine-zero first residual is not divergence") {
    // P14's slit plate: the free stream already satisfies the discrete equations at
    // iteration 0, so SU2's first rms[P] is 1e-17; the run then behaves normally.
    const std::string runDir = fresh_dir("solver-status-zero-thickness");
    Case value = tracer_case();  // 4 orders, 1000 iterations

    {  // still running, residual falling normally after the start
        write_file(join_path(runDir, "history.csv"), history_with_relative({-17, -2.2, -2.6, -3.1, -3.8, -4.5}));
        const json status = run_status(value, runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "running");
    }
    {  // the target reached: 4.1 orders below SU2's largest, -2.2
        write_file(join_path(runDir, "history.csv"), history_with_relative({-17, -2.2, -2.6, -3.1, -4.5, -6.3}));
        const json status = run_status(value, runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "converged");
        CHECK(status.at("residualDrop").get<double>() == doctest::Approx(4.1));
    }
    {  // the same body diverging after its residual first fell is still caught
        write_file(join_path(runDir, "history.csv"), history_with_relative({-17, -2.2, -3.5, -5.0, -1.5}));
        const json status = run_status(value, runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "diverged");
        CHECK(contains(status.at("message"), "risen 3.50 orders of magnitude"));
    }
    {  // two rows, the first moment the old measure went wrong (a rise of 14.8 orders)
        write_file(join_path(runDir, "history.csv"), history_with_relative({-17, -2.2}));
        const json status = run_status(value, runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "running");
    }
    {  // the message names the measure used
        write_file(join_path(runDir, "history.csv"), history_with_relative({-17, -2.2, -3.5, -5.0, -1.5}));
        const json status = run_status(value, runDir);
        CHECK(contains(status.at("message"), "above its lowest value after the first iteration."));
    }
}

TEST_CASE("a closed body's first row stays in the divergence test") {
    // Only a first row more than 3 orders below the second is left out (D-035); a closed
    // body's start keeps the old sensitivity.
    const std::string runDir = fresh_dir("solver-status-closed-start");
    {  // a first row 3 orders or less below the second stays in: 3.2 above it
        write_file(join_path(runDir, "history.csv"), history_with_relative({-2.8, 0.1, 0.3, 0.4}));
        const json status = run_status(tracer_case(), runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "diverged");
        CHECK(contains(status.at("message"), "risen 3.20 orders of magnitude above its lowest value."));
    }
    {  // D-035's accepted cost: a jump of more than 3 orders in the first iteration, then a
       // plateau, reads like a machine-zero start; it is not flagged, and it cannot read as
       // converged while it stays near its largest residual
        write_file(join_path(runDir, "history.csv"), history_with_relative({-2.8, 0.5, 0.7, 0.9}));
        const json status = run_status(tracer_case(), runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "running");
    }
    {  // a steady climb from the start, flagged at the fifth row as before
        write_file(join_path(runDir, "history.csv"), history_with_relative({-2.5, -1.8, -1.0, -0.2, 0.7}));
        const json status = run_status(tracer_case(), runDir);
        INFO(status["message"]);
        CHECK(status.at("state") == "diverged");
        CHECK(contains(status.at("message"), "risen 3.20 orders"));
    }
}

TEST_CASE("a stalled residual is not converged") {
    std::vector<double> rms;
    for (int i = 0; i < 50; ++i) rms.push_back(i < 10 ? -3.0 - 0.1 * i : -4.0);  // one order, then flat
    const std::string runDir = fresh_dir("solver-status-stalled");
    write_file(join_path(runDir, "history.csv"), synthetic_history(numbers(rms), 0.3, 0.02));

    Case value = tracer_case();
    value.solver.iterations = 50;
    value.solver.outputEvery = 50;
    json status = run_status(value, runDir);
    CHECK(status["state"] == "maxIterations");
    CHECK(status["residualDrop"].get<double>() == doctest::Approx(1.0));
    INFO(status["message"]);
    CHECK(contains(status["message"], "NOT converged"));
    CHECK(contains(status["message"], "reached its limit of 50 iterations"));
    CHECK(contains(status["message"], "1.00 orders of magnitude"));

    value.solver.iterations = 1000;  // still iterating: no verdict yet
    status = run_status(value, runDir);
    CHECK(status["state"] == "running");
    CHECK(contains(status["message"], "50 of 1000 iterations"));
}

TEST_CASE("few iterations: converged on the residual alone") {
    const std::string runDir = fresh_dir("solver-status-few");
    write_file(join_path(runDir, "history.csv"), synthetic_history(numbers({-1, -3, -5.5}), 0.3, 0.02));
    const json status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "converged");
    CHECK(status["residualDrop"].get<double>() == doctest::Approx(4.5));
    CHECK(contains(status["message"], "so it was not judged"));
    CHECK(contains(status["message"], "from its first value"));  // no relrms[P] column
}

TEST_CASE("nothing written yet, a failed start, a missing directory") {
    const std::string runDir = fresh_dir("solver-status-empty");
    json status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "notStarted");
    CHECK(status["iterations"] == 0);
    CHECK(status.at("residualDrop").is_null());
    CHECK(status.at("coefficients").at("cl").is_null());
    CHECK(status["coefficientChange"]["window"] == 0);
    CHECK(status["finished"] == false);

    write_file(join_path(runDir, "solver.log"), "Reading mesh...\n" +
                                                    su2_error_block("There is no mesh file named mesh.su2."));
    status = run_status(tracer_case(), runDir);
    CHECK(status["state"] == "failed");
    INFO(status["message"]);
    CHECK(contains(status["message"], "stopped with an error: There is no mesh file named mesh.su2."));

    try {
        run_status(tracer_case(), join_path(runDir, "missing"));
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_IO);
    }
}
