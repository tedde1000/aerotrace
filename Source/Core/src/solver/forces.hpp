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
/// Throws Error(AERO_ERR_FORMAT) if one is missing or malformed.
std::map<std::string, CoefficientBreakdown> parse_forces_breakdown(const std::string& text);

/// Forces and coefficients of a run in the layout of aero_solver_forces_json, plus
/// "momentum" parts, cfx/cfy/cfz and "notes". Dimensional lift, drag and side force
/// are coefficient * dynamic pressure * reference area of `value`. Without
/// forces_breakdown.dat the last history row is used ("source":"history", parts
/// null). Throws Error(AERO_ERR_IO) if the run directory does not exist or has
/// neither file with data.
json run_forces(const Case& value, const std::string& runDir);

} // namespace aero
