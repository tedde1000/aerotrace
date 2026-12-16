#include <doctest/doctest.h>

#include <string>
#include <utility>
#include <vector>

#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/history.hpp"
#include "solver/solver_log.hpp"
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

namespace {

// The reasons SU2 8.6.0 prints in its "Solver Exit" block (CSinglezoneDriver::Monitor).
const char* const kCriteriaSatisfied = "All convergence criteria satisfied.";
const char* const kInterrupted = "Interrupt signal received, exiting before the convergence criteria were satisfied.";
const char* const kLimitReached = "\nMaximum number of iterations reached (ITER = 20000) before convergence.";

/// The end of solver.log as SU2 8.6.0 prints it: the reason, the summary table and the
/// success line. The table shows relrms[P] of the last row and marks it against the
/// criterion at that moment (COutput::PrintConvergenceSummary), so it says "No" on a run
/// that SU2 stopped on the row before.
std::string su2_exit(const std::string& reason, const std::string& value, const std::string& criterion,
                     const std::string& mark) {
    return "\n----------------------------- Solver Exit -------------------------------\n" + reason +
           "\n+-----------------------------------------------------------------------+\n"
           "|      Convergence Field     |     Value    |   Criterion  |  Converged |\n"
           "+-----------------------------------------------------------------------+\n"
           "|                   relrms[P]|" + value + "|" + criterion + "|" + mark + "|\n"
           "+-----------------------------------------------------------------------+\n"
           "-------------------------------------------------------------------------\n"
           "\n------------------------- Exit Success (SU2_CFD) ------------------------\n\n";
}

/// SU2's exit after it stopped a 10-order run whose last row shows -9.973.
std::string su2_exit_at_target() {
    return su2_exit(kCriteriaSatisfied, "      -9.97300", "         < -10", "          No");
}

/// A history.csv as SU2 writes it: relrms[P] by the rule of COutput::PostprocessHistoryData
/// (the reference is the row's own rms[P] on rows 0 and 1, then the largest so far), CD
/// constant, CL of row i equal to clStep * i.
std::string su2_history(const std::vector<double>& rmsPressure, double clStep = 0.0) {
    std::string text = "\"Inner_Iter\",\"rms[P]\",\"relrms[P]\",\"CD\",\"CL\"\n";
    double reference = 0.0;
    for (std::size_t i = 0; i < rmsPressure.size(); ++i) {
        if (i < 2 || rmsPressure[i] > reference) reference = rmsPressure[i];
        text += std::to_string(i) + ", " + format_number(rmsPressure[i]) + ", " +
                format_number(rmsPressure[i] - reference) + ", 0.0142, " +
                format_number(clStep * static_cast<double>(i)) + "\n";
    }
    return text;
}

/// rms[P] of a run shaped like P14's A-L1 (validation-p14.md, section 9 item 10): machine
/// zero at iteration 0 (a zero-thickness plate), the largest value at iteration 1, 0.1
/// orders lower per iteration down to a floor 9.93 orders below it, then the last two rows
/// at the given relrms[P]. 122 rows.
std::vector<double> plate_rms(double beforeLast, double last) {
    const double largest = -6.5;
    std::vector<double> rms = {-17.0, largest};
    for (int i = 1; i <= 118; ++i) rms.push_back(largest - std::min(0.1 * i, 9.93));
    rms.push_back(largest + beforeLast);
    rms.push_back(largest + last);
    return rms;
}

/// The plate's case as P14 ran it: a 10-order target, a cap far above the rows used here.
Case plate_case() {
    Case value = tracer_case();
    value.solver.convergence.residualReduction = 10.0;
    value.solver.iterations = 20000;
    return value;
}

/// The plate's history with relrms[P] of the last two rows written as given, digit for digit:
/// su2_history computes relrms[P] by subtraction, which turns -9.9 into -9.8999999999999986.
std::string plate_history_exact(const std::string& beforeLast, const std::string& last) {
    double before = 0.0;
    double after = 0.0;
    REQUIRE(parse_double(beforeLast, before));
    REQUIRE(parse_double(last, after));
    const std::vector<double> rms = plate_rms(before, after);
    std::string text = su2_history({rms.begin(), rms.end() - 2});
    text += "120, " + format_number(rms[120]) + ", " + beforeLast + ", 0.0142, 0\n";
    text += "121, " + format_number(rms[121]) + ", " + last + ", 0.0142, 0\n";
    return text;
}

} // namespace

TEST_CASE("SU2 tests its residual target one row late (the real tiny run)") {
    // The premise of D-036, on SU2 8.6.0's own output: COutput::SetHistoryOutput calls
    // ConvergenceMonitoring before PostprocessHistoryData sets relrms[P], so the test at
    // an iteration reads the row before it. The tiny run's target is 4 orders: its first
    // row at the target is the one before the last, and SU2 stopped one row later.
    const std::string runDir = fresh_dir("solver-status-tiny-stop-row");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    const History history = read_history(runDir);
    const HistoryColumn* relative = history.find("relRmsPressure");
    REQUIRE(relative != nullptr);
    REQUIRE(history.rows == 38);
    std::size_t firstAtTarget = history.rows;
    for (std::size_t row = history.rows; row-- > 0;) {
        if (relative->values[row] <= -4.0) firstAtTarget = row;
    }
    CHECK(firstAtTarget == 36);
    CHECK(relative->values[36] == doctest::Approx(-4.061036138));
    CHECK(relative->values[37] == doctest::Approx(-4.157879649));

    // SU2 says why it stopped, in one of three sentences; only the first is its stop test.
    CHECK(read_solver_log(runDir).criteriaSatisfied);
    CHECK(read_solver_log(runDir).finished);
    CHECK_FALSE(read_solver_log(runDir).interrupted);
    for (const char* reason : {kInterrupted, kLimitReached}) {
        write_file(join_path(runDir, "solver.log"), su2_exit(reason, "      -9.97300", "         < -10", "          No"));
        CHECK_FALSE(read_solver_log(runDir).criteriaSatisfied);
        CHECK(read_solver_log(runDir).finished);
        CHECK(read_solver_log(runDir).interrupted == (std::string(reason) == kInterrupted));
    }
}

TEST_CASE("a run SU2 stopped at its residual target is converged when its last row lies above the target") {
    // P14's A-L1 (target 10 orders): relrms[P] was -10.002 on the row before the last and
    // -9.973 on the last, SU2 printed "All convergence criteria satisfied", and the core
    // said maxIterations ("NOT converged: SU2 stopped after 12342 of 20000 iterations").
    const std::string runDir = fresh_dir("solver-status-stopped-at-target");
    write_file(join_path(runDir, "solver.log"), su2_exit_at_target());

    {  // 122 rows, so CL and CD are judged too
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.973)));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(status.at("iterations") == 122);
        CHECK(status.at("finished") == true);
        // residualDrop stays the last row's measure; the message also gives the row SU2 judged.
        CHECK(status.at("residualDrop").get<double>() == doctest::Approx(9.973));
        CHECK(status.at("message") ==
              "The run converged: SU2 stopped at its residual target after 122 iterations; the pressure residual was "
              "10.00 orders of magnitude below its largest value at the iteration before the last, the one SU2's stop "
              "test reads, and is 9.97 at the last (target 10.00). CL changed by 0 and CD by 0 over the last 100 "
              "iterations (tolerance 1.00e-5).");
    }
    {  // 12 rows: SU2 can stop from iteration 10 on (CONV_STARTITER); CL and CD are not judged
        write_file(join_path(runDir, "history.csv"),
                   su2_history({-17, -6.5, -8, -10, -12, -14, -15.5, -16.2, -16.4, -16.45, -16.502, -16.473}));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(status.at("coefficientChange").at("judged") == false);
        CHECK(contains(status.at("message"), "and is 9.97 at the last (target 10.00). The change of CL and CD is judged "
                                             "over 100 iterations and the run has 12, so it was not judged;"));
    }
}

TEST_CASE("the real tiny run, its last row raised above the target, is still the run SU2 stopped at its target") {
    // SU2's own history and log with the last row changed in the copy, as if the residual
    // had risen in the last iteration: relrms[P] -4.157879649 becomes -3.99, and rms[P]
    // -6.314487622 becomes -6.146607973 (the largest, -2.156607973, minus 3.99).
    const std::string runDir = fresh_dir("solver-status-tiny-raised");
    copy_tiny_run(runDir, {"history.csv", "solver.log"});
    const std::string path = join_path(runDir, "history.csv");
    std::string text = read_file(path);
    for (const auto& [recorded, raised] : {std::pair<std::string, std::string>{"-4.157879649", "-3.99"},
                                           {"-6.314487622", "-6.146607973"}}) {
        const std::size_t at = text.rfind(recorded);
        REQUIRE(at != std::string::npos);
        REQUIRE(text.find('\n', at) == text.size() - 1);  // in the last row
        text.replace(at, recorded.size(), raised);
    }
    write_file(path, text);

    const json status = run_status(tracer_case(), runDir);  // 4 orders, as the run's config.cfg
    INFO(status.at("message"));
    CHECK(status.at("state") == "converged");
    CHECK(status.at("iterations") == 38);
    CHECK(status.at("residualDrop").get<double>() == doctest::Approx(3.99));
    CHECK(status.at("coefficients").at("cl") == 0.3895449394);
    CHECK(contains(status.at("message"),
                   "SU2 stopped at its residual target after 38 iterations; the pressure residual was 4.06 orders of "
                   "magnitude below its largest value at the iteration before the last, the one SU2's stop test reads, "
                   "and is 3.99 at the last (target 4.00). The change of CL and CD is judged over 100 iterations"));
}

TEST_CASE("the row before the last counts only on SU2's statement and against the caller's target") {
    const std::string runDir = fresh_dir("solver-status-stop-row-limits");
    write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.973)));

    {  // SU2 still running (no exit block yet): the latest row decides
        write_file(join_path(runDir, "solver.log"), "Iterating...\n");
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "running");
    }
    {  // a 12-order run stopped by a signal, judged with 10 orders: SU2 did not stop on its test
        write_file(join_path(runDir, "solver.log"),
                   "Interrupt signal (15) received, saving files and exiting.\n" +
                       su2_exit(kInterrupted, "      -9.97300", "         < -12", "          No"));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(status.at("finished") == true);
        CHECK(contains(status.at("message"), "NOT converged: SU2 stopped after 122 of 20000 iterations and the pressure "
                                             "residual has dropped 9.97 orders of magnitude from its largest value "
                                             "(target 10.00)"));
    }
    {  // SU2 stopped at its own 10 orders; the caller asks for 12, which neither row meets
        write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
        Case stricter = plate_case();
        stricter.solver.convergence.residualReduction = 12.0;
        const json status = run_status(stricter, runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(contains(status.at("message"), "has dropped 9.97 orders of magnitude from its largest value (target 12.00)"));
    }
    {  // the last row at the target as well: the usual message, on the last row
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -10.03)));
        write_file(join_path(runDir, "solver.log"),
                   su2_exit(kCriteriaSatisfied, "      -10.0300", "         < -10", "         Yes"));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(starts_with(status.at("message").get<std::string>(),
                          "The run converged: after 122 iterations the pressure residual has dropped 10.03 orders of "
                          "magnitude from its largest value (target 10.00), and CL changed by"));
    }
    {  // one row has no row before it (a sanitizer build catches a read before the column's start)
        write_file(join_path(runDir, "history.csv"), su2_history({-17}));
        write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(status.at("residualDrop").get<double>() == 0.0);
    }
}

TEST_CASE("a run SU2 stopped at its residual target still needs steady coefficients") {
    // CL climbs 1e-4 per iteration: 0.0099 over the window of 100, far above the tolerance.
    const std::string runDir = fresh_dir("solver-status-stopped-at-target-moving");
    write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.973), 1e-4));
    write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
    const json status = run_status(plate_case(), runDir);
    INFO(status.at("message"));
    CHECK(status.at("state") == "maxIterations");
    CHECK(status.at("coefficientChange").at("judged") == true);
    CHECK(status.at("coefficientChange").at("cl").get<double>() == doctest::Approx(0.0099));
    // The residual is reported as SU2 judged it, so the message shows what kept the verdict back.
    CHECK(starts_with(status.at("message").get<std::string>(),
                      "The result is NOT converged: SU2 stopped after 122 of 20000 iterations and the pressure residual "
                      "was 10.00 orders of magnitude below its largest value at the iteration before the last, the one "
                      "SU2's stop test reads, and is 9.97 at the last (target 10.00); CL changed by 0.00990 and CD by 0 "
                      "over the last 100 iterations (tolerance 1.00e-5)."));
}

TEST_CASE("a run SU2 stopped at its target on its last allowed iteration is converged") {
    // CSinglezoneDriver::Monitor tests the criteria before the limit, so a stop test that
    // passes on the last allowed iteration prints SU2's sentence, not the limit's.
    const std::string runDir = fresh_dir("solver-status-stop-at-limit");
    write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.973)));
    Case capped = plate_case();
    capped.solver.iterations = 122;  // the history's rows: the limit and the stop in one iteration
    {
        write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
        const json status = run_status(capped, runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(starts_with(status.at("message").get<std::string>(),
                          "The run converged: SU2 stopped at its residual target after 122 iterations; the pressure "
                          "residual was 10.00 orders"));
    }
    {  // a 12-order run that reached its limit, judged with 10 orders: the row before the last has no say
        write_file(join_path(runDir, "solver.log"),
                   su2_exit("\nMaximum number of iterations reached (ITER = 122) before convergence.", "      -9.97300",
                            "         < -12", "          No"));
        const json status = run_status(capped, runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(starts_with(status.at("message").get<std::string>(),
                          "The result is NOT converged: the solver reached its limit of 122 iterations and the pressure "
                          "residual has dropped 9.97 orders of magnitude from its largest value (target 10.00)"));
    }
}

TEST_CASE("the residual may rise at most 0.1 orders in the iteration after SU2's stop test") {
    // A larger rise keeps the verdict on the last row (D-036). The rise is bounded, not only
    // how far the last row lies short of the target.
    const std::string runDir = fresh_dir("solver-status-stop-row-allowance");
    write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
    {  // a rise of 0.092: within the allowance
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.91)));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(contains(status.at("message"), "and is 9.91 at the last (target 10.00)."));
    }
    {  // a rise of 0.112, with CL and CD steady: NOT converged, and the message says why
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.89)));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(status.at("residualDrop").get<double>() == doctest::Approx(9.89));
        CHECK(status.at("message") ==
              "The result is NOT converged: SU2 stopped after 122 of 20000 iterations and the pressure residual was "
              "10.00 orders of magnitude below its largest value at the iteration before the last, the one SU2's stop "
              "test reads, but is 9.89 at the last, a rise of 0.11 orders in one iteration, more than the 0.10 allowed "
              "(target 10.00); CL changed by 0 and CD by 0 over the last 100 iterations (tolerance 1.00e-5). Treat the "
              "coefficients as indicative only.");
    }
    for (const double last : {-9.0, -8.0}) {  // one and two orders short
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, last)));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(contains(status.at("message"), "but is " + format_fixed(-last, 2) + " at the last, a rise of " +
                                                 format_fixed(10.002 + last, 2) + " orders in one iteration"));
    }
    {  // only 0.05 short, after a rise of 0.55: the row SU2 stopped on overshot the target
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.5, -9.95)));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(contains(status.at("message"), "the pressure residual was 10.50 orders of magnitude below its largest "
                                             "value at the iteration before the last, the one SU2's stop test reads, "
                                             "but is 9.95 at the last, a rise of 0.55 orders in one iteration, more "
                                             "than the 0.10 allowed (target 10.00)"));
    }
    {  // SU2 stopped at its own 12 orders; judged with 10 the last row lies 0.05 short, after a jump of 2.06
        write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-12.01, -9.95)));
        write_file(join_path(runDir, "solver.log"),
                   su2_exit(kCriteriaSatisfied, "      -9.95000", "         < -12", "          No"));
        const json status = run_status(plate_case(), runDir);
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(contains(status.at("message"), "was 12.01 orders of magnitude below its largest value at the iteration "
                                             "before the last, the one SU2's stop test reads, but is 9.95 at the "
                                             "last, a rise of 2.06 orders in one iteration"));
    }
}

TEST_CASE("the stop row's limits hold at their boundaries") {
    // relrms[P] written digit for digit (plate_history_exact). SU2's test passes at the target
    // itself (monitor <= minLogResidual in COutput::ConvergenceMonitoring, 8.0.0 to 8.6.0), and
    // a rise of exactly 0.1 is within the allowance whatever the binary rounding of the rows:
    // -10.002 then -9.902 differ by 0.10000000000000142 in binary.
    const std::string runDir = fresh_dir("solver-status-stop-row-boundaries");
    write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
    const auto status_of = [&](const std::string& beforeLast, const std::string& last) {
        write_file(join_path(runDir, "history.csv"), plate_history_exact(beforeLast, last));
        return run_status(plate_case(), runDir);
    };
    {  // the row SU2 stopped on exactly at the target
        const json status = status_of("-10", "-9.95");
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(contains(status.at("message"), "was 10.00 orders of magnitude below its largest value at the iteration "
                                             "before the last, the one SU2's stop test reads, and is 9.95 at the last "
                                             "(target 10.00)"));
    }
    for (const auto& rows : {std::pair<std::string, std::string>{"-10", "-9.9"}, {"-10.002", "-9.902"},
                             {"-10.05", "-9.95"}}) {  // a rise of exactly 0.1
        // Named references, not structured bindings: INFO captures them in a lambda (C++20 for bindings).
        const std::string& beforeLast = rows.first;
        const std::string& last = rows.second;
        const json status = status_of(beforeLast, last);
        INFO(beforeLast << " then " << last);
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
    }
    {  // a rise of 0.1001: the message gives the rise with the decimals that show it
        const json status = status_of("-10.002", "-9.9019");
        INFO(status.at("message"));
        CHECK(status.at("state") == "maxIterations");
        CHECK(contains(status.at("message"), "but is 9.90 at the last, a rise of 0.1001 orders in one iteration, more "
                                             "than the 0.10 allowed (target 10.00)"));
    }
    {  // a last row 0.004 short reads 9.996, not 10.00 against a target of 10.00
        const json status = status_of("-10", "-9.996");
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(contains(status.at("message"), "and is 9.996 at the last (target 10.00)"));
    }
    {  // a last row exactly at the target: the usual message, with two decimals
        const json status = status_of("-9.99", "-10");
        INFO(status.at("message"));
        CHECK(status.at("state") == "converged");
        CHECK(contains(status.at("message"), "after 122 iterations the pressure residual has dropped 10.00 orders of "
                                             "magnitude from its largest value (target 10.00), and CL changed by"));
    }
    {  // the same in the usual message, while SU2 runs
        write_file(join_path(runDir, "solver.log"), "Iterating...\n");
        const json status = status_of("-10", "-9.996");
        INFO(status.at("message"));
        CHECK(status.at("state") == "running");
        CHECK(contains(status.at("message"), "and the pressure residual has dropped 9.996 orders of magnitude from its "
                                             "largest value (target 10.00)."));
    }
}

TEST_CASE("after a signal SU2's sentence does not say it stopped at its target") {
    // SU2 8.1 to 8.5 answer a signal by setting their convergence flag (COutput::
    // ConvergenceMonitoring: "if (STOP) convergence = true;") and print "All convergence
    // criteria satisfied." after the signal handler's line. A 12-order run cancelled so and
    // judged with 10 orders must not read as stopped at its target.
    const std::string runDir = fresh_dir("solver-status-signal-sentence");
    write_file(join_path(runDir, "history.csv"), su2_history(plate_rms(-10.002, -9.973)));
    write_file(join_path(runDir, "solver.log"),
               "Interrupt signal (15) received, saving files and exiting.\n" +
                   su2_exit(kCriteriaSatisfied, "      -9.97300", "         < -12", "          No"));
    const SolverLog solverLog = read_solver_log(runDir);
    CHECK(solverLog.criteriaSatisfied);
    CHECK(solverLog.interrupted);
    const json status = run_status(plate_case(), runDir);
    INFO(status.at("message"));
    CHECK(status.at("state") == "maxIterations");
    CHECK(contains(status.at("message"), "NOT converged: SU2 stopped after 122 of 20000 iterations and the pressure "
                                         "residual has dropped 9.97 orders of magnitude from its largest value "
                                         "(target 10.00)"));
}

TEST_CASE("without relrms[P] the row before the last has no say") {
    // The fallback measure (first minus latest rms[P], D-015) is not the one SU2's stop test
    // reads, so SU2's sentence does not give the row before the last a say.
    const std::string runDir = fresh_dir("solver-status-stop-row-no-relative");
    const std::vector<double> rms = {-6.5,  -8.0,  -10.0, -12.0,   -14.0,   -15.5,
                                     -16.0, -16.3, -16.45, -16.5, -16.502, -16.473};
    std::string text = "\"Inner_Iter\",\"rms[P]\",\"CD\",\"CL\"\n";
    for (std::size_t i = 0; i < rms.size(); ++i) {
        text += std::to_string(i) + ", " + format_number(rms[i]) + ", 0.0142, 0\n";
    }
    write_file(join_path(runDir, "history.csv"), text);
    write_file(join_path(runDir, "solver.log"), su2_exit_at_target());
    const json status = run_status(plate_case(), runDir);
    INFO(status.at("message"));
    CHECK(status.at("state") == "maxIterations");
    CHECK(status.at("residualDrop").get<double>() == doctest::Approx(9.973));
    CHECK(contains(status.at("message"), "SU2 stopped after 12 of 20000 iterations and the pressure residual has dropped "
                                         "9.97 orders of magnitude from its first value (target 10.00)"));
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

TEST_CASE("D-037: the iteration limit is the run's own, the convergence targets are the caller's") {
    std::vector<double> rms;
    for (int i = 0; i < 50; ++i) rms.push_back(i < 10 ? -3.0 - 0.1 * i : -4.0);  // one order, then flat
    const std::string runDir = fresh_dir("solver-status-run-limit");
    write_file(join_path(runDir, "history.csv"), synthetic_history(numbers(rms), 0.3, 0.02));
    Case prepared = tracer_case();  // 4 orders, window 100
    prepared.solver.iterations = 50;
    write_file(join_path(runDir, "case.snapshot.json"), case_to_json(prepared).dump(2));

    SUBCASE("a case edited to more iterations: the run still reached its own limit") {
        Case edited = prepared;
        edited.solver.iterations = 1000;
        const json status = run_status(edited, runDir);
        CHECK(status["state"] == "maxIterations");
        INFO(status["message"]);
        CHECK(contains(status["message"], "the solver reached its limit of 50 iterations"));
    }
    SUBCASE("a case edited to fewer iterations: a running run is still running") {
        prepared.solver.iterations = 1000;
        write_file(join_path(runDir, "case.snapshot.json"), case_to_json(prepared).dump(2));
        Case edited = prepared;
        edited.solver.iterations = 30;
        const json status = run_status(edited, runDir);
        CHECK(status["state"] == "running");
        INFO(status["message"]);
        CHECK(contains(status["message"], "50 of 1000 iterations"));
    }
    SUBCASE("a run without a snapshot takes the caller's limit, as before") {
        fs::remove(fs::u8path(join_path(runDir, "case.snapshot.json")));
        Case edited = prepared;
        edited.solver.iterations = 1000;
        const json status = run_status(edited, runDir);
        CHECK(status["state"] == "running");
        INFO(status["message"]);
        CHECK(contains(status["message"], "50 of 1000 iterations"));
    }
    SUBCASE("the targets are the caller's, whatever the snapshot says") {
        // The run dropped 1 order: the snapshot's 4 are missed, a caller's 0.5 are met.
        Case looser = prepared;
        looser.solver.convergence.residualReduction = 0.5;
        json status = run_status(looser, runDir);
        CHECK(status["state"] == "converged");
        INFO(status["message"]);
        CHECK(contains(status["message"], "dropped 1.00 orders of magnitude from its first value (target 0.50)"));

        // A snapshot whose own target was met is judged by the caller's stricter one.
        write_file(join_path(runDir, "case.snapshot.json"), case_to_json(looser).dump(2));
        status = run_status(prepared, runDir);
        CHECK(status["state"] == "maxIterations");
        INFO(status["message"]);
        CHECK(contains(status["message"], "(target 4.00)"));
        CHECK(contains(status["message"], "the solver reached its limit of 50 iterations"));
    }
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
