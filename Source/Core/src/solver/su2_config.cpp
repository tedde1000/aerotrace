#include "solver/su2_config.hpp"

#include <cmath>
#include <string>
#include <vector>

#include "common/error.hpp"
#include "common/math.hpp"
#include "common/text.hpp"

#ifndef AEROCORE_VERSION
#define AEROCORE_VERSION "unknown"
#endif

namespace aero {
namespace {

// Marker names written by the meshing recipe (physical groups of
// Validation/tracer/wing_domain.geo); the tested configuration uses them.
constexpr const char* kWallMarker = "wall";
constexpr const char* kFarfieldMarker = "farfield";

/// SU2 reads "NAME= value" lines; '%' starts a comment.
class ConfigText {
public:
    void comment(const std::string& text) { text_ += "% " + text + "\n"; }
    void section(const std::string& title) { text_ += "%\n% ------------- " + title + "\n"; }
    void option(const char* name, const std::string& value) {
        text_ += name;
        text_ += "= ";
        text_ += value;
        text_ += '\n';
    }
    void number(const char* name, double value) { option(name, format_number(value)); }
    void integer(const char* name, int value) { option(name, std::to_string(value)); }
    void yes_no(const char* name, bool value) { option(name, value ? "YES" : "NO"); }
    const std::string& text() const { return text_; }

private:
    std::string text_;
};

/// "( a, b, c )", the list syntax of SU2 configuration files.
std::string parenthesized(const std::vector<std::string>& items) {
    std::string result = "(";
    for (std::size_t i = 0; i < items.size(); ++i) {
        result += i == 0 ? " " : ", ";
        result += items[i];
    }
    return result + " )";
}

std::string number_list(const std::vector<double>& values) {
    std::vector<std::string> items;
    items.reserve(values.size());
    for (double value : values) items.push_back(format_number(value));
    return parenthesized(items);
}

/// Comment text must stay on one line: a line break in user text (the case name)
/// would end the comment and let the rest be read as options.
std::string single_line(const std::string& text) {
    std::string result = text;
    for (char& c : result) {
        const auto code = static_cast<unsigned char>(c);
        if (code < 0x20 || code == 0x7F) c = ' ';
    }
    return result;
}

void require_file_name(const std::string& name) {
    bool plain = !name.empty();
    for (char c : name) {
        const auto code = static_cast<unsigned char>(c);
        if (code <= 0x20 || code == 0x7F || c == '%' || c == '/' || c == '\\') plain = false;
    }
    if (!plain) {
        fail(AERO_ERR_INVALID_ARGUMENT,
             "The mesh file name \"" + single_line(name) +
                 "\" cannot be written into the SU2 configuration: it must be a plain file name "
                 "without spaces, separators or '%'.");
    }
}

void require_runnable(const Case& value) {
    for (const Issue& issue : validate_case(value)) {
        if (issue.severity == Severity::Error) fail(AERO_ERR_INVALID_CASE, issue.message);
    }
}

const char* su2_solver(Physics physics) {
    switch (physics) {
    case Physics::Inviscid: return "INC_EULER";
    case Physics::Laminar: return "INC_NAVIER_STOKES";
    case Physics::RansSA:
    case Physics::RansSST: return "INC_RANS";
    }
    fail(AERO_ERR_INTERNAL, "The physics model has no SU2 solver.");
}

void write_header(ConfigText& cfg, const Case& value, const FlowState& flow) {
    cfg.comment("AEROTRACE solver configuration for the case \"" + single_line(value.name) + "\".");
    cfg.comment("Written by AeroCore " AEROCORE_VERSION
                " for SU2 8.6.0. Preparing the run again overwrites this file.");
    cfg.comment(std::string("Physics: ") + to_string(value.solver.physics) + ". Freestream " +
                format_number(flow.speed) + " m/s, alpha " + format_number(value.flow.alphaDeg) +
                " deg, beta " + format_number(value.flow.betaDeg) + " deg.");
    if (has_rotation(value.geometry)) {
        const Vec3& r = value.geometry.rotationDeg;
        cfg.comment("Attitude (rotation about X, Y, Z) " + format_number(r.x) + ", " + format_number(r.y) + ", " +
                    format_number(r.z) + " deg: the model is meshed unrotated and the flow is turned (D-032);");
        cfg.comment("velocity, angles and moment origin below are in the mesh frame.");
    }
}

void write_problem(ConfigText& cfg, Physics physics) {
    cfg.section("PROBLEM");
    cfg.option("SOLVER", su2_solver(physics));
    if (is_turbulent(physics)) cfg.option("KIND_TURB_MODEL", physics == Physics::RansSA ? "SA" : "SST");
    cfg.option("MATH_PROBLEM", "DIRECT");
    cfg.yes_no("RESTART_SOL", false);
    cfg.option("TIME_MARCHING", "NO");
}

void write_freestream(ConfigText& cfg, const Case& value, const FlowState& flow, const MeshFrameInputs& mesh) {
    cfg.section("INCOMPRESSIBLE FREESTREAM");
    cfg.option("FLUID_MODEL", "CONSTANT_DENSITY");
    cfg.option("INC_DENSITY_MODEL", "CONSTANT");
    cfg.yes_no("INC_ENERGY_EQUATION", false);
    cfg.number("INC_DENSITY_INIT", flow.air.density);
    cfg.option("INC_VELOCITY_INIT", number_list({mesh.velocity.x, mesh.velocity.y, mesh.velocity.z}));
    cfg.number("INC_TEMPERATURE_INIT", flow.air.temperature);
    cfg.option("INC_NONDIM", "INITIAL_VALUES");
    cfg.comment("SU2 derives the angles of incompressible runs from INC_VELOCITY_INIT (CConfig.cpp);");
    cfg.comment(has_rotation(value.geometry) ? "AOA and SIDESLIP_ANGLE below are the angles in the mesh frame, for readers."
                                             : "AOA and SIDESLIP_ANGLE below are the case's angles, for readers.");
    cfg.number("AOA", mesh.alphaDeg);
    cfg.number("SIDESLIP_ANGLE", mesh.betaDeg);
    cfg.option("VISCOSITY_MODEL", "CONSTANT_VISCOSITY");
    cfg.number("MU_CONSTANT", flow.air.dynamicViscosity);
    if (value.solver.physics == Physics::RansSA) {
        cfg.comment("Spalart-Allmaras far-field value: nu_tilde = factor * nu.");
        cfg.number("FREESTREAM_NU_FACTOR", 3.0);
    }
}

void write_reference(ConfigText& cfg, const ReferenceValues& reference, const Vec3& momentOrigin) {
    cfg.section("REFERENCE VALUES");
    cfg.number("REF_ORIGIN_MOMENT_X", momentOrigin.x);
    cfg.number("REF_ORIGIN_MOMENT_Y", momentOrigin.y);
    cfg.number("REF_ORIGIN_MOMENT_Z", momentOrigin.z);
    cfg.number("REF_LENGTH", reference.length);
    cfg.number("REF_AREA", reference.area);
}

void write_boundaries(ConfigText& cfg, Physics physics) {
    const std::string wall = parenthesized({kWallMarker});
    cfg.section("BOUNDARY CONDITIONS (markers written by the mesher)");
    if (is_viscous(physics)) {
        cfg.comment("No-slip adiabatic wall (zero heat flux), no wall function.");
        cfg.option("MARKER_HEATFLUX", parenthesized({kWallMarker, "0.0"}));
    } else {
        cfg.option("MARKER_EULER", wall);
    }
    cfg.option("MARKER_FAR", parenthesized({kFarfieldMarker}));
    cfg.option("MARKER_PLOTTING", wall);
    cfg.option("MARKER_MONITORING", wall);
}

void write_numerics(ConfigText& cfg, const SolverSettings& solver) {
    const NumericsSettings& numerics = solver.numerics;
    const bool venkatakrishnan = numerics.limiter == "venkatakrishnan";
    // RANS: the numerics of Validation/tracer/wing_inc_rans_sa.cfg and the "Balanced"
    // preset of Documentation/research/tracer-bullet.md. Otherwise the tested Euler file's.
    const bool turbulent = is_turbulent(solver.physics);
    cfg.section("NUMERICS");
    cfg.option("NUM_METHOD_GRAD", turbulent ? "WEIGHTED_LEAST_SQUARES" : "GREEN_GAUSS");
    cfg.option("CONV_NUM_METHOD_FLOW", "FDS");
    cfg.yes_no("MUSCL_FLOW", numerics.secondOrder);
    cfg.option("SLOPE_LIMITER_FLOW", venkatakrishnan ? "VENKATAKRISHNAN" : "NONE");
    if (venkatakrishnan) cfg.number("VENKAT_LIMITER_COEFF", 0.05);
    cfg.option("TIME_DISCRE_FLOW", "EULER_IMPLICIT");
    if (turbulent) {
        cfg.option("CONV_NUM_METHOD_TURB", "SCALAR_UPWIND");
        cfg.yes_no("MUSCL_TURB", false);
        cfg.option("TIME_DISCRE_TURB", "EULER_IMPLICIT");
    }
    cfg.number("CFL_NUMBER", numerics.cfl);
    cfg.yes_no("CFL_ADAPT", numerics.cflAdaptive);
    if (numerics.cflAdaptive) {
        const double maxCfl = 20.0 * numerics.cfl;
        if (!std::isfinite(maxCfl)) {
            fail(AERO_ERR_INVALID_CASE, "The CFL number " + format_number(numerics.cfl) +
                                            " is too large: the adaptive limit of 20 times it is not a finite number.");
        }
        cfg.comment("(factor down, factor up, CFL min, CFL max)");
        cfg.option("CFL_ADAPT_PARAM", number_list({0.5, 1.2, numerics.cfl / 2.0, maxCfl}));
    }
    cfg.option("LINEAR_SOLVER", "FGMRES");
    cfg.option("LINEAR_SOLVER_PREC", "ILU");
    cfg.integer("LINEAR_SOLVER_ILU_FILL_IN", 0);
    cfg.option("LINEAR_SOLVER_ERROR", turbulent ? "1E-3" : "1E-2");
    cfg.integer("LINEAR_SOLVER_ITER", numerics.linearIterations);
}

void write_convergence(ConfigText& cfg, const SolverSettings& solver) {
    cfg.section("CONVERGENCE");
    cfg.comment("REL_RMS_PRESSURE: log10 of the pressure residual relative to the largest value SU2 recorded.");
    cfg.integer("ITER", solver.iterations);
    cfg.option("CONV_FIELD", "REL_RMS_PRESSURE");
    cfg.number("CONV_RESIDUAL_MINVAL", -solver.convergence.residualReduction);
    cfg.integer("CONV_STARTITER", 10);
    cfg.integer("CONV_CAUCHY_ELEMS", 50);
    cfg.option("CONV_CAUCHY_EPS", "1E-4");
}

void write_output(ConfigText& cfg, const SolverSettings& solver, const std::string& meshFileName) {
    cfg.section("INPUT / OUTPUT (names relative to the run directory)");
    cfg.option("MESH_FILENAME", meshFileName);
    cfg.option("MESH_FORMAT", "SU2");
    cfg.option("TABULAR_FORMAT", "CSV");
    cfg.option("OUTPUT_FILES", "( RESTART, PARAVIEW, SURFACE_PARAVIEW )");
    cfg.option("CONV_FILENAME", "history");
    cfg.option("RESTART_FILENAME", su2_files::kRestart);
    cfg.option("VOLUME_FILENAME", "flow");
    cfg.option("SURFACE_FILENAME", "surface_flow");
    cfg.yes_no("WRT_FORCES_BREAKDOWN", true);
    cfg.option("BREAKDOWN_FILENAME", su2_files::kForces);
    cfg.yes_no("WRT_RESTART_OVERWRITE", true);
    cfg.integer("HISTORY_WRT_FREQ_INNER", 1);
    cfg.integer("OUTPUT_WRT_FREQ", solver.outputEvery);
    cfg.option("SCREEN_OUTPUT", "( INNER_ITER, WALL_TIME, RMS_PRESSURE, RMS_VELOCITY-X, "
                                "REL_RMS_PRESSURE, LIFT, DRAG, MOMENT_Y, LINSOL_ITER )");
    cfg.option("HISTORY_OUTPUT", "( ITER, WALL_TIME, RMS_RES, REL_RMS_RES, AERO_COEFF, LINSOL, CFL_NUMBER )");
    if (is_viscous(solver.physics)) {
        cfg.comment("Vorticity and Q-criterion exist only for viscous runs (CFlowOutput.cpp).");
        cfg.option("VOLUME_OUTPUT", "( COORDINATES, SOLUTION, PRIMITIVE, VORTEX_IDENTIFICATION )");
    } else {
        cfg.option("VOLUME_OUTPUT", "( COORDINATES, SOLUTION, PRIMITIVE )");
    }
}

} // namespace

MeshFrameInputs wind_frame_inputs(const Case& value, const FlowState& flow) {
    MeshFrameInputs inputs;
    inputs.velocity = flow.velocity;
    inputs.alphaDeg = value.flow.alphaDeg;
    inputs.betaDeg = value.flow.betaDeg;
    inputs.momentOrigin = value.reference.momentOrigin;
    return inputs;
}

std::string su2_config(const Case& value, const FlowState& flow, const std::string& meshFileName) {
    return su2_config(value, flow, wind_frame_inputs(value, flow), meshFileName);
}

std::string su2_config(const Case& value, const FlowState& flow, const MeshFrameInputs& mesh,
                       const std::string& meshFileName) {
    require_runnable(value);
    require_file_name(meshFileName);
    ConfigText cfg;
    write_header(cfg, value, flow);
    write_problem(cfg, value.solver.physics);
    write_freestream(cfg, value, flow, mesh);
    write_reference(cfg, value.reference, mesh.momentOrigin);
    write_boundaries(cfg, value.solver.physics);
    write_numerics(cfg, value.solver);
    write_convergence(cfg, value.solver);
    write_output(cfg, value.solver, meshFileName);
    return cfg.text();
}

double su2_incompressible_sideslip_deg(const FlowState& flow) {
    // The same expression as CConfig.cpp, including its guard against Vx = 0.
    const double vx = flow.velocity.x != 0.0 ? flow.velocity.x : 1e-10;
    return rad_to_deg(std::atan(flow.velocity.y / vx));
}

} // namespace aero
