#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "common/json_util.hpp"
#include "model/case.hpp"
#include "model/run_frame.hpp"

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

/// Puts a history on the case's wind axes (tilt-as-flow-angle.md section 7). Unless
/// axes.passThrough, every row's cfx-cfz and cmx-cmz become R times SU2's, and cl, cd,
/// csf and liftToDrag are recomputed from the turned force (liftToDrag = cl / cd).
/// Residual columns stay in the mesh frame. A missing cfx-cfz or cmx-cmz column is
/// AERO_ERR_FORMAT: never only some of them are turned.
void to_wind_axes(History& history, const RunAxes& axes);

/// read_history, then to_wind_axes with the run's axes: R from run-inputs.json's
/// meshToWind, the angles from case.snapshot.json, else from `caller` (nullptr: none).
History read_wind_history(const std::string& runDir, const Case* caller);

/// {"rows","from","columns","series"} as documented at aero_solver_history_json.
/// Non-finite values appear as null. Throws Error(AERO_ERR_INVALID_ARGUMENT) for a
/// negative `fromRow`.
json history_json(const History& history, std::int64_t fromRow);

} // namespace aero
