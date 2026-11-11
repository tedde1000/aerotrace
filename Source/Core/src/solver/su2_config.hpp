#pragma once

#include <string>

#include "model/case.hpp"

/// SU2 input generation. Option names and values follow SU2 8.6.0
/// (Dependencies/src/SU2/config_template.cfg and Common/src/CConfig.cpp); the
/// inviscid configuration reproduces Validation/tracer/wing_inc_euler.cfg, which
/// ran successfully.
namespace aero {

/// Fixed file names inside a run directory. The configuration refers to files by
/// these relative names only, so it contains no absolute path.
namespace su2_files {
inline constexpr const char* kMesh = "mesh.su2";
inline constexpr const char* kConfig = "config.cfg";
inline constexpr const char* kLog = "solver.log";
inline constexpr const char* kHistory = "history.csv";
inline constexpr const char* kVolume = "flow.vtu";
inline constexpr const char* kSurface = "surface_flow.vtu";
inline constexpr const char* kForces = "forces_breakdown.dat";
inline constexpr const char* kRestart = "restart_flow.dat";
inline constexpr const char* kCaseSnapshot = "case.snapshot.json";
inline constexpr const char* kRunInputs = "run-inputs.json";
} // namespace su2_files

/// The SU2 configuration file text for a case. `flow` must be flow_state(value).
/// Throws Error(AERO_ERR_INVALID_CASE) with the first error of validate_case.
std::string su2_config(const Case& value, const FlowState& flow, const std::string& meshFileName);

/// The sideslip angle SU2 actually uses for an incompressible run, in degrees.
/// SU2 ignores SIDESLIP_ANGLE there and derives it from INC_VELOCITY_INIT as
/// atan(Vy / Vx) (CConfig.cpp). It equals the case's angle only when alpha or beta
/// is zero; otherwise SU2's lift, drag and side-force axes differ slightly from the
/// case's wind axes.
double su2_incompressible_sideslip_deg(const FlowState& flow);

} // namespace aero
