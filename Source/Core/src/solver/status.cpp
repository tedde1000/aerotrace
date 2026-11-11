#include "solver/status.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <string_view>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/history.hpp"
#include "solver/su2_config.hpp"

namespace aero {
namespace {

constexpr double kDivergingRise = 3.0;  ///< orders of magnitude above the lowest pressure residual
constexpr std::size_t kRowsForCoefficientCheck = 10;

// SU2's log texts (CDriver.cpp, mpi_structure.cpp).
constexpr const char* kSuccessLine = "Exit Success (SU2_CFD)";
constexpr const char* kErrorExitLine = "Error Exit";

const char* const kCoefficientColumns[] = {"cl", "cd", "csf", "cmx", "cmy", "cmz", "cfx", "cfy", "cfz"};

struct SolverLog {
    bool finished = false;
    bool errorExit = false;
    std::string errorMessage;  ///< SU2's text between its dashed line and "Error Exit"
};

struct Measures {
    std::size_t rows = 0;
    std::optional<double> residualDrop;  ///< first minus latest
    std::optional<double> residualRise;  ///< latest minus lowest
    std::size_t window = 0;
    std::optional<double> clChange;
    std::optional<double> cdChange;
    std::optional<std::size_t> firstNonFiniteRow;
};

std::vector<std::string_view> lines_of(std::string_view text) {
    std::vector<std::string_view> lines;
    std::size_t start = 0;
    while (start <= text.size()) {
        const std::size_t end = std::min(text.find('\n', start), text.size());
        std::string_view line = text.substr(start, end - start);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        lines.push_back(line);
        start = end + 1;
    }
    return lines;
}

bool is_dashed(std::string_view line) {
    return !line.empty() && line.find_first_not_of('-') == std::string_view::npos;
}

/// SU2 prints: Error in "<function>": / dashed line / message / ---- Error Exit ----.
std::string error_message(std::string_view textBeforeExitLine) {
    const std::vector<std::string_view> lines = lines_of(textBeforeExitLine);
    std::vector<std::string_view> message;
    bool separated = false;
    for (auto it = lines.rbegin(); it != lines.rend(); ++it) {
        const std::string_view line = trim(*it);
        if (is_dashed(line)) {
            separated = true;
            break;
        }
        if (!line.empty()) message.push_back(line);
    }
    if (!separated) return {};
    std::string result;
    for (auto it = message.rbegin(); it != message.rend(); ++it) {
        if (!result.empty()) result += ' ';
        result += *it;
    }
    return result;
}

SolverLog read_solver_log(const std::string& runDir) {
    SolverLog solverLog;
    const std::string path = join_path(runDir, su2_files::kLog);
    if (!file_exists(path)) return solverLog;
    const std::string text = read_file(path);
    solverLog.finished = text.find(kSuccessLine) != std::string::npos;
    const std::size_t errorAt = text.find(kErrorExitLine);
    if (errorAt != std::string::npos) {
        solverLog.errorExit = true;
        const std::size_t lineBreak = text.rfind('\n', errorAt);
        const std::size_t end = lineBreak == std::string::npos ? 0 : lineBreak;
        solverLog.errorMessage = error_message(std::string_view(text).substr(0, end));
    }
    return solverLog;
}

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

Measures measure(const History& history, const ConvergenceSettings& target) {
    Measures m;
    m.rows = history.rows;
    if (m.rows == 0) return m;

    if (const HistoryColumn* pressure = history.find("rmsPressure")) {
        const double first = pressure->values.front();
        const double latest = pressure->values.back();
        double lowest = latest;
        for (double v : pressure->values) {
            if (std::isfinite(v)) lowest = std::min(lowest, v);
        }
        if (std::isfinite(first) && std::isfinite(latest)) m.residualDrop = first - latest;
        if (std::isfinite(latest)) m.residualRise = latest - lowest;
    }

    const std::size_t requested = target.coefficientWindow > 0 ? static_cast<std::size_t>(target.coefficientWindow) : 0;
    m.window = std::min(requested, m.rows);
    m.clChange = change_over_window(history.find("cl"), m.window);
    m.cdChange = change_over_window(history.find("cd"), m.window);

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

bool coefficients_steady(const Measures& m, double tolerance) {
    if (m.rows < kRowsForCoefficientCheck) return true;
    return m.clChange && m.cdChange && *m.clChange < tolerance && *m.cdChange < tolerance;
}

std::string residual_phrase(const Measures& m, double target) {
    if (!m.residualDrop) return "the history has no usable pressure residual";
    return "the pressure residual is " + orders(*m.residualDrop) + " orders of magnitude below its first value (target " +
           orders(target) + ")";
}

std::string coefficient_phrase(const Measures& m, double tolerance) {
    if (!m.clChange || !m.cdChange) return "the change of CL and CD cannot be measured";
    return "CL changed by " + significant(*m.clChange) + " and CD by " + significant(*m.cdChange) + " over the last " +
           std::to_string(m.window) + " iterations (tolerance " + significant(tolerance) + ")";
}

std::string not_converged_message(const Measures& m, const ConvergenceSettings& target, bool finished,
                                  int iterationLimit) {
    const bool residualMet = m.residualDrop && *m.residualDrop >= target.residualReduction;
    std::string text = "The result is NOT converged: ";
    text += finished ? "the solver stopped after " + std::to_string(m.rows) + " iterations"
                     : "the solver reached its limit of " + std::to_string(iterationLimit) + " iterations";
    text += " and " + residual_phrase(m, target.residualReduction);
    if (residualMet || m.rows >= kRowsForCoefficientCheck) {
        text += "; " + coefficient_phrase(m, target.coefficientTolerance);
    }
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
                                " orders of magnitude above its lowest value." + unusable};
    }
    const bool residualMet = m.residualDrop && *m.residualDrop >= target.residualReduction;
    if (residualMet && coefficients_steady(m, target.coefficientTolerance)) {
        std::string text = "The run converged: after " + std::to_string(m.rows) + " iterations " +
                           residual_phrase(m, target.residualReduction);
        text += m.rows < kRowsForCoefficientCheck ? "; there are too few iterations to judge the change of CL and CD."
                                                  : ", and " + coefficient_phrase(m, target.coefficientTolerance) + ".";
        return {"converged", text};
    }
    const bool limitReached = solver.iterations > 0 && m.rows >= static_cast<std::size_t>(solver.iterations);
    if (limitReached || solverLog.finished) {
        return {"maxIterations", not_converged_message(m, target, solverLog.finished, solver.iterations)};
    }
    return {"running", "The solver is running: " + std::to_string(m.rows) + " of " + std::to_string(solver.iterations) +
                           " iterations done, and " + residual_phrase(m, target.residualReduction) + "."};
}

} // namespace

json run_status(const Case& value, const std::string& runDir) {
    const History history = read_history(runDir);  // checks the run directory
    const SolverLog solverLog = read_solver_log(runDir);
    const Measures m = measure(history, value.solver.convergence);
    const Verdict verdict = judge(history, solverLog, m, value.solver);

    json change = json::object();
    change["cl"] = optional_number(m.clChange);
    change["cd"] = optional_number(m.cdChange);
    change["window"] = m.window;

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
