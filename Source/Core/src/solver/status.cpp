#include "solver/status.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <vector>

#include "common/error.hpp"
#include "common/text.hpp"
#include "model/run_frame.hpp"
#include "solver/history.hpp"
#include "solver/solver_log.hpp"

namespace aero {
namespace {

constexpr double kDivergingRise = 3.0;  ///< orders of magnitude above the lowest pressure residual (see
                                         ///< measure_residual for when the first row is left out)
constexpr std::size_t kMinRowsForCoefficients = 10;
constexpr double kStopRowAllowance = 0.1;  ///< orders of magnitude the residual may rise in the iteration after
                                           ///< the row SU2 stopped at its target on (D-036)
constexpr double kRoundingSlack = 1e-12;   ///< history.csv has 10 significant digits: this absorbs only the binary
                                           ///< rounding of a difference of two of them, so a rise of 0.1 is 0.1

const char* const kCoefficientColumns[] = {"cl", "cd", "csf", "cmx", "cmy", "cmz", "cfx", "cfy", "cfz"};

struct Measures {
    std::size_t rows = 0;
    std::optional<double> residualDrop;
    bool dropFromLargest = false;          ///< from SU2's relrms[P]; otherwise first minus latest
    std::optional<double> previousDrop;    ///< -relrms[P] of the row before the latest (measure_residual)
    std::optional<double> residualRise;    ///< latest minus lowest (from row 1 when firstRowSkipped)
    bool firstRowSkipped = false;          ///< row 0 was a machine-zero start, left out of the lowest
    std::size_t window = 0;                ///< min(coefficientWindow, rows)
    bool coefficientsJudged = false;       ///< rows >= max(coefficientWindow, 10)
    std::optional<double> clChange;        ///< over `window`
    std::optional<double> cdChange;
    std::size_t tail = 0;                  ///< min(10, rows), reported when not judged
    std::optional<double> clTailChange;
    std::optional<double> cdTailChange;
    std::optional<std::size_t> firstNonFiniteRow;
};

bool watched_for_divergence(const std::string& column) {
    if (starts_with(column, "rms")) return true;
    for (const char* name : kCoefficientColumns) {
        if (column == name) return true;
    }
    return false;
}

std::optional<double> change_over_window(const HistoryColumn* column, std::size_t window) {
    if (column == nullptr || window == 0) return std::nullopt;
    const auto begin = column->values.end() - static_cast<std::ptrdiff_t>(window);
    if (!std::all_of(begin, column->values.end(), [](double v) { return std::isfinite(v); })) return std::nullopt;
    const auto [low, high] = std::minmax_element(begin, column->values.end());
    return *high - *low;
}

/// SU2 measures the relative residual from the largest residual it has recorded, and
/// the stop criterion written into config.cfg (CONV_RESIDUAL_MINVAL) uses that measure
/// (COutput.cpp), so the drop is read from relrms[P]. A history without that column
/// falls back to the first minus the latest residual (D-015).
///
/// SU2 applies the criterion one iteration late: COutput::SetHistoryOutput calls
/// ConvergenceMonitoring before PostprocessHistoryData sets relrms[P] (SU2 8.6.0), so
/// the test at an iteration reads the row before it; config.cfg asks for a row every
/// iteration (HISTORY_WRT_FREQ_INNER= 1). previousDrop is that value for the latest
/// iteration, the one that decided when SU2 stopped at its target (D-036).
void measure_residual(const History& history, Measures& m) {
    const HistoryColumn* pressure = history.find("rmsPressure");
    const HistoryColumn* relative = history.find("relRmsPressure");
    if (relative != nullptr && std::isfinite(relative->values.back())) {
        m.residualDrop = -relative->values.back();
        m.dropFromLargest = true;
        if (relative->values.size() >= 2) {
            const double previous = relative->values[relative->values.size() - 2];
            if (std::isfinite(previous)) m.previousDrop = -previous;
        }
    } else if (pressure != nullptr && std::isfinite(pressure->values.front()) &&
               std::isfinite(pressure->values.back())) {
        m.residualDrop = pressure->values.front() - pressure->values.back();
    }
    // The rise is the latest residual minus the lowest. The first row is left out of the
    // lowest only when it is a start-up anomaly: when the second row lies more than
    // kDivergingRise above it. On a zero-thickness body the free stream already satisfies
    // the discrete equations, so the first residual is machine zero (1e-17 on P14's slit
    // plate) and every later row would otherwise read as a rise of 10 or more orders. A
    // closed body's first rows differ by less (the tiny wing: -2.82, then -2.16), so its
    // first row stays in the lowest and the test is as sensitive as before (D-035).
    if (pressure != nullptr && std::isfinite(pressure->values.back())) {
        const std::vector<double>& values = pressure->values;
        m.firstRowSkipped = values.size() >= 2 && std::isfinite(values[0]) && std::isfinite(values[1]) &&
                            values[1] - values[0] > kDivergingRise;
        double lowest = values.back();
        for (std::size_t row = m.firstRowSkipped ? 1 : 0; row < values.size(); ++row) {
            if (std::isfinite(values[row])) lowest = std::min(lowest, values[row]);
        }
        m.residualRise = values.back() - lowest;
    }
}

Measures measure(const History& history, const ConvergenceSettings& target) {
    Measures m;
    m.rows = history.rows;
    if (m.rows == 0) return m;
    measure_residual(history, m);

    const std::size_t requested = target.coefficientWindow > 0 ? static_cast<std::size_t>(target.coefficientWindow) : 0;
    m.window = std::min(requested, m.rows);
    m.coefficientsJudged = requested > 0 && m.rows >= std::max(requested, kMinRowsForCoefficients);
    m.clChange = change_over_window(history.find("cl"), m.window);
    m.cdChange = change_over_window(history.find("cd"), m.window);
    m.tail = std::min(kMinRowsForCoefficients, m.rows);
    m.clTailChange = change_over_window(history.find("cl"), m.tail);
    m.cdTailChange = change_over_window(history.find("cd"), m.tail);

    for (std::size_t row = 0; row < m.rows && !m.firstNonFiniteRow; ++row) {
        for (const HistoryColumn& column : history.columns) {
            if (watched_for_divergence(column.name) && !std::isfinite(column.values[row])) {
                m.firstNonFiniteRow = row;
                break;
            }
        }
    }
    return m;
}

/// Three significant digits, independent of the locale: "0.192", "3.49", "1.09e-7".
std::string significant(double value) {
    if (!std::isfinite(value)) return "not a number";
    if (value == 0.0) return "0";
    const int exponent = static_cast<int>(std::floor(std::log10(std::fabs(value))));
    if (exponent >= -3 && exponent < 4) return format_fixed(value, std::max(0, 2 - exponent));
    return format_fixed(value / std::pow(10.0, exponent), 2) + "e" + std::to_string(exponent);
}

std::string orders(double value) { return format_fixed(value, 2); }

/// `value` as orders() writes it, or with as many more decimals (up to 12) as it takes not to
/// print it equal to `limit` when it differs from it: a residual 9.996 orders down is not
/// "10.00" against a target of 10.00. Rounding keeps order, so the text is on the right side.
std::string orders_against(double value, double limit) {
    for (int decimals = 2; decimals < 12; ++decimals) {
        const std::string text = format_fixed(value, decimals);
        if (value == limit || text != format_fixed(limit, decimals)) return text;
    }
    return format_fixed(value, 12);
}

std::string sentence(std::string text) {
    if (!text.empty() && text.back() != '.') text += '.';
    return text;
}

double iteration_label(const History& history, std::size_t row) {
    const HistoryColumn* iteration = history.find("iteration");
    return iteration != nullptr ? iteration->values[row] : static_cast<double>(row);
}

json optional_number(const std::optional<double>& value) {
    if (value && std::isfinite(*value)) return *value;
    return nullptr;
}

json last_coefficients(const History& history) {
    json result = json::object();
    for (const char* name : {"cl", "cd", "csf", "cmx", "cmy", "cmz", "liftToDrag"}) {
        const HistoryColumn* column = history.find(name);
        std::optional<double> value;
        if (column != nullptr && history.rows > 0) value = column->values.back();
        result[name] = optional_number(value);
    }
    return result;
}

/// What the row before the latest says about the residual target (D-036).
enum class StopRow {
    none,      ///< it has no say: the latest row decides
    accepted,  ///< SU2 stopped at the target on it, and the residual rose at most kStopRowAllowance after it
    rose       ///< SU2 stopped at the target on it, but the residual rose more than that in the last iteration
};

/// SU2 applies its stop test one row late (measure_residual), so when the latest row misses
/// the target, the row before it decides whether SU2 stopped at the target. That row counts
/// only on SU2's own statement in solver.log, never after a signal (SU2 8.1 to 8.5 make the
/// same statement when a signal stops them), and only when it meets the caller's target:
/// a run SU2 stopped at its own 10 orders is not converged at 12. The residual may then rise
/// at most kStopRowAllowance in the last iteration, which keeps the latest row at most that
/// far short of the target; a larger rise keeps the verdict on the latest row. The rise is
/// bounded, not the shortfall alone: a 12-order run judged at 10 whose last row jumps from
/// -12.01 to -9.95 lies only 0.05 short.
StopRow stop_row(const Measures& m, const SolverLog& solverLog, double target) {
    if (!m.residualDrop || *m.residualDrop >= target) return StopRow::none;
    if (!solverLog.criteriaSatisfied || solverLog.interrupted || !m.previousDrop || *m.previousDrop < target) {
        return StopRow::none;
    }
    const double rise = *m.previousDrop - *m.residualDrop;
    return rise <= kStopRowAllowance + kRoundingSlack ? StopRow::accepted : StopRow::rose;
}

/// With a StopRow other than none the phrase gives the row SU2 judged and the latest (D-036).
std::string residual_phrase(const Measures& m, double target, StopRow stopRow) {
    if (!m.residualDrop) return "the history has no usable pressure residual";
    if (stopRow != StopRow::none) {
        const std::string judged = "the pressure residual was " + orders(*m.previousDrop) +
                                   " orders of magnitude below its largest value at the iteration before the last, "
                                   "the one SU2's stop test reads, ";
        const std::string last = orders_against(*m.residualDrop, target) + " at the last";
        if (stopRow == StopRow::accepted) return judged + "and is " + last + " (target " + orders(target) + ")";
        return judged + "but is " + last + ", a rise of " +
               orders_against(*m.previousDrop - *m.residualDrop, kStopRowAllowance) +
               " orders in one iteration, more than the " + orders(kStopRowAllowance) + " allowed (target " +
               orders(target) + ")";
    }
    return "the pressure residual has dropped " + orders_against(*m.residualDrop, target) +
           " orders of magnitude from its " + (m.dropFromLargest ? "largest" : "first") + " value (target " +
           orders(target) + ")";
}

std::string change_phrase(const std::optional<double>& cl, const std::optional<double>& cd, std::size_t rows) {
    if (!cl || !cd) return "the change of CL and CD cannot be measured";
    return "CL changed by " + significant(*cl) + " and CD by " + significant(*cd) + " over the last " +
           std::to_string(rows) + " iterations";
}

std::string judged_phrase(const Measures& m, double tolerance) {
    return change_phrase(m.clChange, m.cdChange, m.window) + " (tolerance " + significant(tolerance) + ")";
}

std::string not_judged_sentence(const Measures& m, const ConvergenceSettings& target) {
    const std::size_t needed = std::max(static_cast<std::size_t>(std::max(target.coefficientWindow, 0)),
                                        kMinRowsForCoefficients);
    return "The change of CL and CD is judged over " + std::to_string(needed) + " iterations and the run has " +
           std::to_string(m.rows) + ", so it was not judged; " + change_phrase(m.clTailChange, m.cdTailChange, m.tail) +
           ".";
}

std::string not_converged_message(const Measures& m, const SolverSettings& solver, bool limitReached,
                                  StopRow stopRow) {
    std::string text = "The result is NOT converged: ";
    text += limitReached ? "the solver reached its limit of " + std::to_string(solver.iterations) + " iterations"
                         : "SU2 stopped after " + std::to_string(m.rows) + " of " +
                               std::to_string(solver.iterations) + " iterations";
    text += " and " + residual_phrase(m, solver.convergence.residualReduction, stopRow);
    if (m.coefficientsJudged) text += "; " + judged_phrase(m, solver.convergence.coefficientTolerance);
    return text + ". Treat the coefficients as indicative only.";
}

struct Verdict {
    const char* state;
    std::string message;
};

Verdict judge(const History& history, const SolverLog& solverLog, const Measures& m, const SolverSettings& solver) {
    const ConvergenceSettings& target = solver.convergence;
    const std::string unusable = " The run has no usable results.";
    if (solverLog.errorExit && !solverLog.finished) {
        if (to_lower(solverLog.errorMessage).find("diverg") != std::string::npos) {
            return {"diverged", "The solution diverged and the solver stopped (SU2 reported: \"" +
                                    solverLog.errorMessage + "\")." + unusable};
        }
        const std::string detail =
            solverLog.errorMessage.empty() ? "; see solver.log for details." : ": " + sentence(solverLog.errorMessage);
        return {"failed", "The solver stopped with an error" + detail + unusable};
    }
    if (m.rows == 0) return {"notStarted", "The solver has not completed an iteration yet."};
    if (m.firstNonFiniteRow) {
        return {"diverged", "The solution diverged: the history has a residual or coefficient that is not a finite number "
                            "at iteration " + format_number(iteration_label(history, *m.firstNonFiniteRow)) + "." + unusable};
    }
    if (m.residualRise && *m.residualRise > kDivergingRise) {
        return {"diverged", "The solution is diverging: the pressure residual has risen " + orders(*m.residualRise) +
                                " orders of magnitude above its lowest value" +
                                (m.firstRowSkipped ? " after the first iteration" : "") + "." + unusable};
    }
    // A run SU2 stopped at its residual target is judged on the row its stop test read,
    // the one before the latest, which can lie above the target (D-036, stop_row).
    const StopRow stopRow = stop_row(m, solverLog, target.residualReduction);
    const bool stoppedAtTarget = stopRow == StopRow::accepted;
    const bool residualMet = (m.residualDrop && *m.residualDrop >= target.residualReduction) || stoppedAtTarget;
    const bool steady = !m.coefficientsJudged || (m.clChange && m.cdChange && *m.clChange < target.coefficientTolerance &&
                                                  *m.cdChange < target.coefficientTolerance);
    if (residualMet && steady) {
        std::string text = "The run converged: ";
        text += stoppedAtTarget ? "SU2 stopped at its residual target after " + std::to_string(m.rows) + " iterations; "
                                : "after " + std::to_string(m.rows) + " iterations ";
        text += residual_phrase(m, target.residualReduction, stopRow);
        if (!m.coefficientsJudged) {
            text += ". " + not_judged_sentence(m, target);
        } else {
            text += (stoppedAtTarget ? ". " : ", and ") + judged_phrase(m, target.coefficientTolerance) + ".";
        }
        return {"converged", text};
    }
    const bool limitReached = solver.iterations > 0 && m.rows >= static_cast<std::size_t>(solver.iterations);
    if (limitReached || solverLog.finished) {
        return {"maxIterations", not_converged_message(m, solver, limitReached, stopRow)};
    }
    return {"running", "The solver is running: " + std::to_string(m.rows) + " of " + std::to_string(solver.iterations) +
                           " iterations done, and " + residual_phrase(m, target.residualReduction, stopRow) +
                           "."};
}

} // namespace

json run_status(const Case& value, const std::string& runDir) {
    // On the case's wind axes (tilt-as-flow-angle.md section 7); checks the run directory.
    const History history = read_wind_history(runDir, &value);
    const SolverLog solverLog = read_solver_log(runDir);
    // The iteration limit is the one SU2 was given: the run's snapshot (written from the same
    // case as config.cfg's ITER), else the caller's. With the caller's, a case edited after the
    // run would turn a running run into "maxIterations" once it asks for fewer iterations than
    // were done, and give a finished run's message the wrong limit. The convergence targets stay
    // the caller's, so a run can be judged again by stricter ones (D-037).
    SolverSettings solver = value.solver;
    if (const std::optional<Case> snapshot = read_run_snapshot(runDir)) solver.iterations = snapshot->solver.iterations;
    const Measures m = measure(history, solver.convergence);
    const Verdict verdict = judge(history, solverLog, m, solver);

    json change = json::object();
    change["cl"] = optional_number(m.clChange);
    change["cd"] = optional_number(m.cdChange);
    change["window"] = m.window;
    change["judged"] = m.coefficientsJudged;

    json result = json::object();
    result["state"] = verdict.state;
    result["iterations"] = m.rows;
    result["residualDrop"] = optional_number(m.residualDrop);
    result["coefficients"] = last_coefficients(history);
    result["coefficientChange"] = std::move(change);
    result["finished"] = solverLog.finished;
    result["message"] = verdict.message;
    return result;
}

} // namespace aero
