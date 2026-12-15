#include "solver/solver_log.hpp"

#include <algorithm>
#include <string_view>
#include <vector>

#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/su2_config.hpp"

namespace aero {
namespace {

// SU2's log texts (CDriver.cpp, CSinglezoneDriver.cpp, COutput.cpp, mpi_structure.cpp).
constexpr const char* kSuccessLine = "Exit Success (SU2_CFD)";
constexpr const char* kCriteriaSatisfiedLine = "All convergence criteria satisfied.";
constexpr const char* kInterruptLine = "Interrupt signal";
constexpr const char* kErrorExitLine = "Error Exit";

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

} // namespace

SolverLog read_solver_log(const std::string& runDir) {
    SolverLog solverLog;
    const std::string path = join_path(runDir, su2_files::kLog);
    if (!file_exists(path)) return solverLog;
    const std::string text = read_file(path);
    solverLog.finished = text.find(kSuccessLine) != std::string::npos;
    solverLog.criteriaSatisfied = text.find(kCriteriaSatisfiedLine) != std::string::npos;
    solverLog.interrupted = text.find(kInterruptLine) != std::string::npos;
    const std::size_t errorAt = text.find(kErrorExitLine);
    if (errorAt != std::string::npos) {
        solverLog.errorExit = true;
        const std::size_t lineBreak = text.rfind('\n', errorAt);
        const std::size_t end = lineBreak == std::string::npos ? 0 : lineBreak;
        solverLog.errorMessage = error_message(std::string_view(text).substr(0, end));
    }
    return solverLog;
}

} // namespace aero
