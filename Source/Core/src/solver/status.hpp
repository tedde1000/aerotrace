#pragma once

#include <string>

#include "common/json_util.hpp"
#include "model/case.hpp"

namespace aero {

/// The core's verdict on a run, from history.csv and solver.log
/// (aero_solver_status_json):
/// {"state","iterations","residualDrop","coefficients":{"cl","cd","csf","cmx","cmy",
///  "cmz","liftToDrag"},"coefficientChange":{"cl","cd","window","judged"},"finished","message"}.
///
/// residualDrop is -relrms[P] of the latest row: orders of magnitude below the largest
/// pressure residual SU2 recorded, the measure of the stop criterion in config.cfg
/// (first minus latest rms[P] when the column is missing; D-015). coefficientChange
/// is max - min of CL and CD over the last min(coefficientWindow, rows) rows; it is
/// "judged" only once rows >= max(coefficientWindow, 10). States, first match wins:
///   diverged       solver.log has SU2's error block about divergence
///   failed         solver.log has SU2's error block and no success line
///   notStarted     no complete history row
///   diverged       a non-finite residual or coefficient, or the pressure residual
///                  more than 3 orders of magnitude above its lowest value (the first
///                  row is left out of the lowest when the second lies more than 3
///                  orders above it: a machine-zero start on a zero-thickness body; D-035)
///   converged      the residual target met and, when judged, CL and CD changes below
///                  coefficientTolerance (the message says when not). The target is
///                  met when residualDrop >= residualReduction, or when SU2 stopped at
///                  it on the row before the latest: SU2's stop test reads relrms[P] one
///                  row late, so the last row can lie above the target SU2 stopped at.
///                  That row counts when solver.log has SU2's "All convergence criteria
///                  satisfied." and no interrupt signal, the row is at the target, and
///                  the residual rose at most 0.1 orders in the last iteration (so the
///                  latest lies at most 0.1 short of the target). The message then
///                  gives both rows; residualDrop stays the latest (D-036)
///   maxIterations  iteration limit reached, or the solver finished without
///                  converging; the message says the result is NOT converged
///   running        otherwise
/// The iteration limit is the run's: its case.snapshot.json, else `value`'s. The
/// convergence targets (residualReduction, coefficientTolerance, coefficientWindow) are
/// always `value`'s, so a run can be judged again by other targets (D-037).
/// The coefficients are on the case's wind axes (read_wind_history: the run's snapshot,
/// else `value`, gives the angles). There is no "stalled" state (D-037): a run that stops
/// improving ends as maxIterations.
/// Throws Error(AERO_ERR_IO) if the run directory does not exist.
json run_status(const Case& value, const std::string& runDir);

} // namespace aero
