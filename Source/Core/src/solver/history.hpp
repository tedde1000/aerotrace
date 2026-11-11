#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "common/json_util.hpp"

/// SU2's convergence history (history.csv), read while the solver may still be
/// writing it.
namespace aero {

/// One column of history.csv under its AeroCore name.
struct HistoryColumn {
    std::string name;
    std::vector<double> values;  ///< one per complete row; NaN where SU2 wrote "nan"
};

struct History {
    std::vector<HistoryColumn> columns;  ///< in file order
    std::size_t rows = 0;                ///< complete rows

    /// The column with this AeroCore name, or nullptr.
    const HistoryColumn* find(const std::string& name) const;
};

/// AeroCore name of an SU2 history column: "Inner_Iter" -> "iteration",
/// "rms[P]" -> "rmsPressure", "CL" -> "cl", "Time(sec)" -> "iterationTime", ...;
/// other names with every character outside [A-Za-z0-9_] removed.
std::string history_column_name(const std::string& su2Name);

/// Parses history.csv. Only lines ending in a line break count, and a last line
/// with fewer values than the header is ignored: SU2 may be writing it. Throws
/// Error(AERO_ERR_FORMAT) naming the line for any other malformed row.
History parse_history(const std::string& text);

/// history.csv of a run directory; empty when SU2 has not written it yet.
/// Throws Error(AERO_ERR_IO) if the run directory does not exist.
History read_history(const std::string& runDir);

/// {"rows","from","columns","series"} as documented at aero_solver_history_json.
/// Non-finite values appear as null. Throws Error(AERO_ERR_INVALID_ARGUMENT) for a
/// negative `fromRow`.
json history_json(const History& history, std::int64_t fromRow);

} // namespace aero
