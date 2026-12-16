#pragma once

#include <string>
#include <vector>

#include "common/json_util.hpp"
#include "common/math.hpp"
#include "physics/atmosphere.hpp"

/// The case model: one simulation described completely. This is the C++ view of
/// `case.json` (schema version 1). Every numeric value is SI; relative sizes say
/// what they are relative to.
namespace aero {

// ---------------------------------------------------------------- issues

enum class Severity { Error, Warning, Info };

struct Issue {
    Severity severity = Severity::Error;
    std::string code;     ///< stable machine-readable identifier, e.g. "mach_too_high"
    std::string path;     ///< JSON path of the offending value; may be empty
    std::string message;  ///< complete sentence for the user
};

json issue_to_json(const Issue& issue);
/// {"ok":bool,"errors":n,"warnings":n,"issues":[...]}
json issues_to_json(const std::vector<Issue>& issues);
bool has_errors(const std::vector<Issue>& issues);

// ----------------------------------------------------------------- enums

enum class Physics { Inviscid, Laminar, RansSA, RansSST };
enum class MeshPreset { Draft, Balanced, High, Custom };
enum class ReferenceMode { Auto, Manual };
enum class FluidMode { StandardAtmosphere, Manual };

const char* to_string(Physics value);       // inviscid | laminar | ransSA | ransSST
const char* to_string(MeshPreset value);    // draft | balanced | high | custom
const char* to_string(ReferenceMode value); // auto | manual
const char* to_string(FluidMode value);     // standardAtmosphere | manual
bool is_viscous(Physics value);
bool is_turbulent(Physics value);

// -------------------------------------------------------------- sections

/// Where the imported model sits in wind axes. Applied in this order:
/// 1. scale by unitScale * scale (file units -> metres, then model scale);
/// 2. axis mapping: the model axis `forward` (towards the nose) goes to -X,
///    `up` goes to +Z;
/// 3. rotation about wind X, then Y, then Z (degrees, about the origin);
/// 4. translation (metres).
struct GeometryPlacement {
    std::string file;             ///< path relative to the project
    double unitScale = 1.0;       ///< metres per file unit (0.001 for millimetres)
    std::string forward = "-x";   ///< +x | -x | +y | -y | +z | -z
    std::string up = "+z";
    Vec3 rotationDeg;
    Vec3 translation;
    double scale = 1.0;
};

/// Reference values for force and moment coefficients. With mode Auto the host
/// copies the values derived by the domain module into `length` and `area`.
struct ReferenceValues {
    ReferenceMode mode = ReferenceMode::Auto;
    /// planform (projected on the model's XY) | frontal (on the model's YZ); the
    /// model's planes are wind XY and YZ at zero rotation (D-032)
    std::string areaKind = "planform";
    double length = 1.0;                ///< m
    double area = 1.0;                  ///< m^2
    Vec3 momentOrigin;                  ///< m, wind axes
};

struct FluidSettings {
    FluidMode mode = FluidMode::StandardAtmosphere;
    double altitude = 0.0;               ///< m, used in StandardAtmosphere mode
    double temperatureOffset = 0.0;      ///< K, used in StandardAtmosphere mode
    double temperature = 288.15;         ///< K, Manual mode
    double pressure = 101325.0;          ///< Pa, Manual mode
    double density = 1.225;              ///< kg/m^3, Manual mode
    double dynamicViscosity = 1.7894e-5; ///< Pa s, Manual mode
};

struct FlowSettings {
    double speed = 30.0;    ///< m/s
    double alphaDeg = 0.0;  ///< angle of attack
    double betaDeg = 0.0;   ///< sideslip angle
};

/// Outer boundary distances in multiples of the body's largest extent.
struct DomainSettings {
    std::string kind = "freeAir";
    double upstream = 5.0;
    double downstream = 10.0;
    double lateral = 5.0;
    double vertical = 5.0;
};

/// Refinement box behind the body. `length` in multiples of the body's X extent,
/// `size` relative to the reference length.
struct WakeSettings {
    bool enabled = true;
    double length = 2.0;
    double size = 0.2;
};

struct BoundaryLayerSettings {
    bool enabled = false;       ///< prism layers: not available yet
    double firstHeight = 1e-4;  ///< m
    int layers = 10;
    double growth = 1.2;
};

/// Mesh sizes are relative to the reference length. Member defaults are the
/// "draft" preset.
struct MeshSettings {
    MeshPreset preset = MeshPreset::Draft;
    double surfaceSize = 0.04;   ///< target edge length on the body
    double minSize = 0.01;       ///< smallest edge allowed by curvature refinement
    double farSize = 3.0;        ///< edge length at the outer boundary
    double growthRate = 1.30;    ///< size ratio of neighbouring cells away from the body
    int curvatureElements = 12;  ///< elements per full circle of curvature; 0 = off
    WakeSettings wake;
    BoundaryLayerSettings boundaryLayer;
    bool optimize = true;
    int threads = 0;             ///< 0 = automatic
    /// true: the mesher re-meshes the body surface at `surfaceSize`, keeping sharp
    /// edges; false: the imported triangles are used as the surface mesh as they are.
    bool remeshSurface = true;
};

struct ConvergenceSettings {
    double residualReduction = 4.0;      ///< orders of magnitude
    double coefficientTolerance = 1e-5;  ///< change of CL and CD over the window
    int coefficientWindow = 100;         ///< iterations
};

struct NumericsSettings {
    double cfl = 10.0;        ///< starting CFL number
    bool cflAdaptive = true;  ///< let the solver raise it (up to 20x) while converging
    bool secondOrder = true;
    std::string limiter = "venkatakrishnan";  ///< none | venkatakrishnan
    int linearIterations = 10;
};

struct SolverSettings {
    std::string engine = "su2";
    Physics physics = Physics::Inviscid;
    std::string time = "steady";
    int iterations = 1000;
    ConvergenceSettings convergence;
    NumericsSettings numerics;
    int outputEvery = 250;  ///< iterations between result-file updates
};

struct Case {
    int schema = 1;
    std::string id;
    std::string name = "Untitled case";
    GeometryPlacement geometry;
    ReferenceValues reference;
    FluidSettings fluid;
    FlowSettings flow;
    DomainSettings domain;
    MeshSettings mesh;
    SolverSettings solver;
};

// ------------------------------------------------------------- functions

Case default_case();

/// Reads a case, taking defaults for missing members. Throws
/// Error(AERO_ERR_INVALID_CASE) for wrong types, unknown enum values or an
/// unsupported schema version. Does not apply presets.
Case case_from_json(const json& root);
json case_to_json(const Case& value);

/// parse_json + case_from_json + resolve_presets.
Case parse_case(const char* caseJsonText);

/// Numeric values of a preset (Custom returns the draft values).
MeshSettings mesh_preset(MeshPreset preset);
/// Replaces the mesh sizes by the preset's values unless the preset is Custom.
void resolve_presets(Case& value);

/// Checks a case for errors (it cannot be run) and warnings (it can, but the
/// result needs care). Never throws for bad values.
std::vector<Issue> validate_case(const Case& value);

/// What this build of the core supports; drives the hosts' option lists.
json capabilities_json();

/// Unit axis for "+x", "-x", ...; throws Error(AERO_ERR_INVALID_CASE) naming `path`.
Vec3 axis_from_string(const std::string& text, const std::string& path);

/// File coordinates -> wind axes in metres (see GeometryPlacement): P = T·R·A·S.
Mat4 placement_matrix(const GeometryPlacement& placement);

// ------------------------------------------------ the model frame (D-032)
//
// The rotation is the model's attitude to the wind and is computed as a flow angle:
// the body is meshed in the model frame M = T·A·S (placement_matrix without R) and
// the free stream is turned by R^T. Wind axes = W(model frame), W = T·R·T^-1, a
// rotation R about the translation t (tilt-as-flow-angle.md).

/// False when all three rotation components equal 0 (-0 counts as 0): then the model
/// frame is the wind frame and no conversion code is entered.
bool has_rotation(const GeometryPlacement& placement);

/// File coordinates -> model frame (= mesh frame): placement_matrix with the rotation
/// left out, M = T·A·S. Bit-equal to placement_matrix when !has_rotation.
Mat4 model_matrix(const GeometryPlacement& placement);

/// R = Rz·Ry·Rx of rotationDeg, as in placement_matrix.
Mat4 rotation_matrix(const GeometryPlacement& placement);

/// Mesh frame -> wind axes, W = T·R·T^-1, built from the rotation and the
/// translation, never by inverting M. The identity when !has_rotation.
Mat4 mesh_to_wind_matrix(const GeometryPlacement& placement);

/// Wind axes -> mesh frame, W^-1 = T·R^T·T^-1, built from R^T. The identity when
/// !has_rotation.
Mat4 wind_to_mesh_matrix(const GeometryPlacement& placement);

/// The record of a run or domain made with a rotation:
/// {"rotationDeg":[x,y,z],"about":[tx,ty,tz],"matrix":[W, 16 numbers, column-major]}.
json mesh_to_wind_json(const GeometryPlacement& placement);

/// Unit vector along the free stream for angles in degrees, the expression of
/// flow_state: (cos a cos b, sin b, sin a cos b).
Vec3 drag_direction(double alphaDeg, double betaDeg);

/// The free stream as the mesh sees it.
struct MeshFlow {
    Vec3 direction;         ///< d_m = R^T·d, unit
    double alphaDeg = 0.0;  ///< alpha_m = atan2(d_m.z, d_m.x)
    double betaDeg = 0.0;   ///< beta_m = asin(d_m.y)
};

/// d_m and its angles. Without a rotation: the case's own d, alpha and beta. In pure
/// pitch (rotation (0, theta, 0) and beta 0): drag_direction(alpha + theta, beta) and
/// the angles alpha + theta (wrapped exactly into [-180, 180]) and beta, never an atan2.
/// Otherwise R^T·d and the angles computed from it.
MeshFlow mesh_flow(const Case& value);

/// Everything that follows from fluid + flow + reference length.
struct FlowState {
    AirState air;
    double speed = 0.0;
    Vec3 velocity;        ///< freestream velocity vector, m/s
    Vec3 dragDirection;   ///< unit vector along the freestream
    Vec3 liftDirection;   ///< unit vector, perpendicular to the freestream in the X-Z plane
    Vec3 sideDirection;   ///< lift x drag
    double mach = 0.0;
    double reynolds = 0.0;         ///< based on reference.length
    double dynamicPressure = 0.0;  ///< Pa
};

AirState resolved_air(const FluidSettings& fluid);
FlowState flow_state(const Case& value);
json flow_state_to_json(const Case& value, const FlowState& state);

} // namespace aero
