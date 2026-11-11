#pragma once

#include <string>

#include "common/json_util.hpp"
#include "model/case.hpp"

namespace aero {

/// The core's verdict on a run, from history.csv and solver.log
/// (aero_solver_status_json):
/// {"state","iterations","residualDrop","coefficients":{"cl","cd","csf","cmx","cmy",
///  "cmz","liftToDrag"},"coefficientChange":{"cl","cd","window"},"finished","message"}.
///
/// residualDrop is the first minus the latest log10 pressure residual (orders of
/// magnitude; SU2's own relrms[P] is measured from the largest residual instead, so
/// it can be larger). coefficientChange is max - min of CL and CD over the last
/// min(coefficientWindow, rows) rows. States, first match wins:
///   diverged       solver.log has SU2's error block about divergence
///   failed         solver.log has SU2's error block and no success line
///   notStarted     no complete history row
///   diverged       a non-finite residual or coefficient, or the pressure residual
///                  more than 3 orders of magnitude above its lowest value
///   converged      residualDrop >= residualReduction and, once there are at least
///                  10 rows, CL and CD changes below coefficientTolerance
///   maxIterations  iteration limit reached, or the solver finished without
///                  converging; the message says the result is NOT converged
///   running        otherwise
/// The "stalled" state listed in aerocore.h is not produced (no criterion defined).
/// Throws Error(AERO_ERR_IO) if the run directory does not exist.
json run_status(const Case& value, const std::string& runDir);

} // namespace aero
