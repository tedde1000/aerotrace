#include "solver/history.hpp"

#include <cmath>
#include <optional>
#include <string_view>
#include <utility>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/run.hpp"
#include "solver/su2_config.hpp"

namespace aero {
namespace {

// SU2 history names (CFlowIncOutput.cpp, CFlowOutput.cpp, COutput.cpp) and their
// AeroCore names. Case matters: rms[W] is the z velocity, rms[w] the SST dissipation.
const std::pair<const char*, const char*> kKnownColumns[] = {
    {"Inner_Iter", "iteration"},
    {"rms[P]", "rmsPressure"},
    {"rms[U]", "rmsVelocityX"},
    {"rms[V]", "rmsVelocityY"},
    {"rms[W]", "rmsVelocityZ"},
    {"rms[nu]", "rmsNuTilde"},
    {"rms[k]", "rmsTke"},
    {"rms[w]", "rmsDissipation"},
    {"relrms[P]", "relRmsPressure"},
    {"relrms[U]", "relRmsVelocityX"},
    {"relrms[V]", "relRmsVelocityY"},
    {"relrms[W]", "relRmsVelocityZ"},
    {"relrms[nu]", "relRmsNuTilde"},
    {"relrms[k]", "relRmsTke"},
    {"relrms[w]", "relRmsDissipation"},
    {"CD", "cd"},
    {"CL", "cl"},
    {"CSF", "csf"},
    {"CMx", "cmx"},
    {"CMy", "cmy"},
    {"CMz", "cmz"},
    {"CFx", "cfx"},
    {"CFy", "cfy"},
    {"CFz", "cfz"},
    {"CEff", "liftToDrag"},
    {"LinSolIter", "linearIterations"},
    {"LinSolRes", "linearResidual"},
    {"Min CFL", "minCfl"},
    {"Max CFL", "maxCfl"},
    {"Avg CFL", "avgCfl"},
    // SU2 labels two columns "Time(sec)": ITER_TIME ("time per iteration") and then
    // WALL_TIME ("average wall-clock time since the start of inner iterations").
    {"Time(sec)", "iterationTime"},
};
constexpr const char* kSecondTimeColumn = "averageIterationTime";

// Counters that are written as JSON integers.
bool is_counter(const std::string& name) {
    return name == "iteration" || name == "linearIterations" || name == "Time_Iter" || name == "Outer_Iter";
}

std::string sanitized(const std::string& su2Name) {
    std::string result;
    for (char c : su2Name) {
        const bool keep = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
        if (keep) result += c;
    }
    return result;
}

std::string unique_name(std::string name, const std::vector<HistoryColumn>& existing) {
    const auto taken = [&](const std::string& candidate) {
        for (const HistoryColumn& column : existing) {
            if (column.name == candidate) return true;
        }
        return false;
    };
    if (name.empty()) name = "column" + std::to_string(existing.size() + 1);
    if (!taken(name)) return name;
    for (int suffix = 2;; ++suffix) {
        const std::string candidate = name + "_" + std::to_string(suffix);
        if (!taken(candidate)) return candidate;
    }
}

/// Lines terminated by '\n', without the terminator or a trailing '\r'. Text after
/// the last line break is a line SU2 is still writing and is left out.
std::vector<std::string_view> complete_lines(std::string_view text) {
    std::vector<std::string_view> lines;
    std::size_t start = 0;
    for (std::size_t end = text.find('\n'); end != std::string_view::npos; end = text.find('\n', start)) {
        std::string_view line = text.substr(start, end - start);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        lines.push_back(line);
        start = end + 1;
    }
    return lines;
}

std::string header_field(const std::string& raw) {
    std::string_view field = trim(raw);
    if (field.size() >= 2 && field.front() == '"' && field.back() == '"') {
        field = trim(field.substr(1, field.size() - 2));
    }
    return std::string(field);
}

std::vector<HistoryColumn> header_columns(std::string_view headerLine) {
    std::vector<HistoryColumn> columns;
    int timeColumns = 0;
    for (const std::string& raw : split(headerLine, ',')) {
        const std::string su2Name = header_field(raw);
        std::string name = history_column_name(su2Name);
        if (su2Name == "Time(sec)" && timeColumns++ == 1) name = kSecondTimeColumn;
        HistoryColumn column;
        column.name = unique_name(name, columns);
        columns.push_back(std::move(column));
    }
    return columns;
}

[[noreturn]] void malformed(std::size_t lineNumber, const std::string& problem) {
    fail(AERO_ERR_FORMAT, "history.csv line " + std::to_string(lineNumber) + " " + problem);
}

json value_json(double value, bool counter) {
    if (!std::isfinite(value)) return nullptr;
    if (counter && value == std::floor(value) && std::fabs(value) < 9.0e15) {
        return static_cast<std::int64_t>(value);
    }
    return value;
}

} // namespace

const HistoryColumn* History::find(const std::string& name) const {
    for (const HistoryColumn& column : columns) {
        if (column.name == name) return &column;
    }
    return nullptr;
}

std::string history_column_name(const std::string& su2Name) {
    for (const auto& [su2, name] : kKnownColumns) {
        if (su2Name == su2) return name;
    }
    return sanitized(su2Name);
}

History parse_history(const std::string& text) {
    History history;
    const std::vector<std::string_view> lines = complete_lines(text);
    if (lines.empty()) return history;  // not even the header is complete yet
    if (trim(lines[0]).empty()) {
        fail(AERO_ERR_FORMAT, "history.csv does not start with a header line.");
    }
    history.columns = header_columns(lines[0]);
    const std::size_t width = history.columns.size();

    std::vector<std::size_t> dataLines;
    for (std::size_t i = 1; i < lines.size(); ++i) {
        if (!trim(lines[i]).empty()) dataLines.push_back(i);
    }
    for (std::size_t k = 0; k < dataLines.size(); ++k) {
        const std::size_t lineNumber = dataLines[k] + 1;
        const std::vector<std::string> fields = split(lines[dataLines[k]], ',');
        if (fields.size() < width) {
            if (k + 1 == dataLines.size()) break;  // SU2 is still writing the last row
            malformed(lineNumber, "has " + std::to_string(fields.size()) + " values but the header names " +
                                      std::to_string(width) + " columns.");
        }
        if (fields.size() > width) {
            malformed(lineNumber, "has " + std::to_string(fields.size()) + " values but the header names only " +
                                      std::to_string(width) + " columns.");
        }
        std::vector<double> row(width);
        for (std::size_t j = 0; j < width; ++j) {
            if (!parse_double(fields[j], row[j])) {
                malformed(lineNumber, "has \"" + std::string(trim(fields[j])) + "\" in column \"" +
                                          history.columns[j].name + "\", which is not a number.");
            }
        }
        for (std::size_t j = 0; j < width; ++j) history.columns[j].values.push_back(row[j]);
        ++history.rows;
    }
    return history;
}

History read_history(const std::string& runDir) {
    require_run_directory(runDir);
    const std::string path = join_path(runDir, su2_files::kHistory);
    if (!file_exists(path)) return History{};
    return parse_history(read_file(path));
}

void to_wind_axes(History& history, const RunAxes& axes) {
    if (axes.passThrough || history.rows == 0) return;  // no row yet: nothing to turn
    const auto column = [&history](const char* name) -> HistoryColumn* {
        for (HistoryColumn& candidate : history.columns) {
            if (candidate.name == name) return &candidate;
        }
        return nullptr;
    };
    const char* const su2Names[] = {"CFx", "CFy", "CFz", "CMx", "CMy", "CMz"};
    HistoryColumn* parts[6];
    for (int i = 0; i < 6; ++i) {
        parts[i] = column(history_column_name(su2Names[i]).c_str());
        if (parts[i] == nullptr) {
            fail(AERO_ERR_FORMAT, std::string("history.csv has no ") + su2Names[i] +
                                      " column, so its coefficients cannot be put on the case's wind axes.");
        }
    }
    HistoryColumn* cl = column("cl");
    HistoryColumn* cd = column("cd");
    HistoryColumn* csf = column("csf");
    HistoryColumn* ratio = column("liftToDrag");
    for (std::size_t row = 0; row < history.rows; ++row) {
        const Vec3 force = to_wind(axes, {parts[0]->values[row], parts[1]->values[row], parts[2]->values[row]});
        const Vec3 moment = to_wind(axes, {parts[3]->values[row], parts[4]->values[row], parts[5]->values[row]});
        parts[0]->values[row] = force.x;
        parts[1]->values[row] = force.y;
        parts[2]->values[row] = force.z;
        parts[3]->values[row] = moment.x;
        parts[4]->values[row] = moment.y;
        parts[5]->values[row] = moment.z;
        const double lift = dot(force, axes.lift);
        const double drag = dot(force, axes.drag);
        if (cl != nullptr) cl->values[row] = lift;
        if (cd != nullptr) cd->values[row] = drag;
        if (csf != nullptr) csf->values[row] = dot(force, axes.side);
        if (ratio != nullptr) ratio->values[row] = lift / drag;
    }
}

History read_wind_history(const std::string& runDir, const Case* caller) {
    History history = read_history(runDir);  // checks the run directory
    const std::optional<Case> snapshot = read_run_snapshot(runDir);
    to_wind_axes(history, run_axes(read_run_frame(runDir), snapshot ? &*snapshot : caller));
    return history;
}

json history_json(const History& history, std::int64_t fromRow) {
    if (fromRow < 0) {
        fail(AERO_ERR_INVALID_ARGUMENT,
             "The first history row must be zero or positive, not " + std::to_string(fromRow) + ".");
    }
    const auto requested = static_cast<std::uint64_t>(fromRow);
    const std::size_t first = requested < history.rows ? static_cast<std::size_t>(requested) : history.rows;

    json columns = json::array();
    json series = json::object();
    for (const HistoryColumn& column : history.columns) {
        const bool counter = is_counter(column.name);
        json values = json::array();
        for (std::size_t i = first; i < history.rows; ++i) values.push_back(value_json(column.values[i], counter));
        columns.push_back(column.name);
        series[column.name] = std::move(values);
    }
    json result = json::object();
    result["rows"] = history.rows;
    result["from"] = fromRow;
    result["columns"] = std::move(columns);
    result["series"] = std::move(series);
    return result;
}

} // namespace aero
