#pragma once

#include <map>
#include <string>

#include "common/json_util.hpp"
#include "model/case.hpp"

namespace aero {

/// One coefficient line of SU2's forces_breakdown.dat:
/// "Total CL:  0.305172 | Pressure ( 99%):  0.305172 | Friction (  0%):  0.000000 | Momentum (  0%):  0.000000"
struct CoefficientBreakdown {
    double total = 0.0;
    double pressure = 0.0;
    double friction = 0.0;
    double momentum = 0.0;
};

/// The first "Total" line of each of CL, CD, CSF, CL/CD, CMx, CMy, CMz, CFx, CFy and
/// CFz, keyed by those names (the file repeats them per surface further down).
/// Throws Error(AERO_ERR_FORMAT) if one is missing or malformed, and
/// Error(AERO_ERR_UNSUPPORTED) for the complete breakdown of a two-dimensional run:
/// SU2 leaves CSF, CMx, CMy and CFz out for a 2-D mesh, and the core reads 3-D runs only.
std::map<std::string, CoefficientBreakdown> parse_forces_breakdown(const std::string& text);

/// Forces and coefficients of a run in the layout of aero_solver_forces_json, plus
/// "momentum" parts, cfx/cfy/cfz and "notes". Dimensional lift, drag and side force
/// are coefficient * dynamic pressure * reference area of the case the run was
/// prepared with (case.snapshot.json; `caller` when there is none, with a note when
/// they differ). forces_breakdown.dat is used once solver.log shows that SU2 finished;
/// before that, or without the file, the last history row is used ("source":"history",
/// parts null). Throws Error(AERO_ERR_IO) if the run directory does not exist or has
/// no data yet, Error(AERO_ERR_UNSUPPORTED) for the finished breakdown of a two-dimensional
/// run. CL, CD and CSF are on the case's wind axes (tilt-as-flow-angle.md
/// section 7): SU2's values pass through bit for bit when the run has no meshToWind
/// record and alpha or beta is exactly 0; otherwise the force and moment components are
/// turned by R (from the record only) and CL, CD, CSF projected from them, with notes.
json run_forces(const Case& caller, const std::string& runDir);

} // namespace aero
