#include "results/fields.hpp"

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <functional>
#include <limits>
#include <string>
#include <utility>
#include <vector>

#include <vtkDataArray.h>
#include <vtkDataObject.h>
#include <vtkDataSet.h>
#include <vtkFloatArray.h>
#include <vtkGradientFilter.h>
#include <vtkNew.h>
#include <vtkPointData.h>

#include "common/error.hpp"
#include "common/text.hpp"
#include "results/vtk_messages.hpp"

namespace aero {
namespace {

constexpr const char* kVolumeFile = "flow.vtu";
constexpr const char* kSurfaceFile = "surface_flow.vtu";

const std::string kNotYetSeen = " Conversion not yet checked against a real viscous run.";
const std::string kTurbulenceNote =
    " SU2 writes its turbulence solution variables unchanged; the conversion assumes they equal nu-tilde, k and "
    "omega, which holds for the constant-density runs AeroCore prepares.";
const std::string kWallOnly =
    " From surface_flow.vtu only: SU2 sets it at wall nodes only, so its values in flow.vtu are ignored.";

/// SU2 array names this module converts (F2); every other array becomes an su2:* field.
const char* const kKnownArrays[] = {"Pressure",          "Pressure_Coefficient", "Velocity", "Density",
                                    "Temperature",       "Skin_Friction_Coefficient",
                                    "Y_Plus",            "Heat_Flux",            "Laminar_Viscosity",
                                    "Eddy_Viscosity",    "Nu_Tilde",             "Turb_Kin_Energy",
                                    "Omega"};

bool is_known(const std::string& name) {
    return std::any_of(std::begin(kKnownArrays), std::end(kKnownArrays),
                       [&](const char* known) { return name == known; });
}

int expected_components(const std::string& name) {
    return (name == "Velocity" || name == "Skin_Friction_Coefficient") ? 3 : 1;
}

/// The free-stream scales of SU2's INC_NONDIM= INITIAL_VALUES, with L_ref = 1 m.
struct Scales {
    double density = 0.0;         ///< rho_inf
    double speed = 0.0;           ///< V_inf
    double temperature = 0.0;     ///< T_inf
    double pressure = 0.0;        ///< rho_inf V_inf^2
    double dynamicPressure = 0.0; ///< 0.5 rho_inf V_inf^2
};

Scales scales_of(const FlowState& flow) {
    Scales s;
    s.density = flow.air.density;
    s.speed = flow.speed;
    s.temperature = flow.air.temperature;
    s.pressure = flow.air.density * flow.speed * flow.speed;
    s.dynamicPressure = flow.dynamicPressure;
    return s;
}

/// One node's value on one grid; NaN where there is no finite number.
using NodeValue = std::function<double(vtkIdType)>;

vtkDataArray* raw(vtkUnstructuredGrid* grid, const std::string& name) {
    return grid != nullptr ? grid->GetPointData()->GetArray(name.c_str()) : nullptr;
}

NodeValue scaled(vtkDataArray* array, int component, double factor) {
    if (array == nullptr) return {};
    return [array, component, factor](vtkIdType node) { return array->GetComponent(node, component) * factor; };
}

NodeValue magnitude(vtkDataArray* array, double factor) {
    if (array == nullptr) return {};
    return [array, factor](vtkIdType node) {
        double sum = 0.0;
        for (int component = 0; component < array->GetNumberOfComponents(); ++component) {
            const double value = array->GetComponent(node, component);
            sum += value * value;
        }
        return std::sqrt(sum) * factor;
    };
}

/// Cp + |V/V_inf|^2 from SU2's non-dimensional arrays.
NodeValue total_pressure(vtkDataArray* cp, vtkDataArray* velocity) {
    if (cp == nullptr || velocity == nullptr) return {};
    const NodeValue speed = magnitude(velocity, 1.0);
    return [cp, speed](vtkIdType node) {
        const double v = speed(node);
        return cp->GetComponent(node, 0) + v * v;
    };
}

FieldInfo make_info(const std::string& id, const std::string& label, const char* unit, FieldKind kind,
                    const char* group, const char* source, std::string definition) {
    FieldInfo info;
    info.id = id;
    info.label = label;
    info.unit = unit;
    info.kind = kind;
    info.group = group;
    info.source = source;
    info.definition = std::move(definition);
    return info;
}

/// Builds the table and the field arrays, one field at a time, in the documented order.
class TableBuilder {
public:
    TableBuilder(vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface) : volume_(volume), surface_(surface) {}

    /// Adds the field on each grid for which a value function is given; nothing if none.
    void add(FieldInfo info, const NodeValue& onVolume, const NodeValue& onSurface) {
        const bool volume = onVolume && volume_ != nullptr;
        const bool surface = onSurface && surface_ != nullptr;
        if (!volume && !surface) return;
        if (volume) fill(*volume_, info, onVolume, info.volumeNonFinite);
        if (surface) fill(*surface_, info, onSurface, info.surfaceNonFinite);
        info.onVolume = volume;
        info.onSurface = surface;
        fields.push_back(std::move(info));
    }

    std::vector<FieldInfo> fields;

private:
    static void fill(vtkUnstructuredGrid& grid, FieldInfo& info, const NodeValue& value, std::size_t& nonFinite) {
        const vtkIdType count = grid.GetNumberOfPoints();
        vtkNew<vtkFloatArray> array;
        array->SetName(info.id.c_str());
        array->SetNumberOfTuples(count);
        for (vtkIdType node = 0; node < count; ++node) {
            const double v = value(node);
            // Values beyond float's range cannot be stored; like NaN and infinity they are gaps.
            if (!std::isfinite(v) || std::fabs(v) > static_cast<double>(FLT_MAX)) {
                array->SetValue(node, std::numeric_limits<float>::quiet_NaN());
                ++nonFinite;
                continue;
            }
            const float stored = static_cast<float>(v);
            array->SetValue(node, stored);
            const double kept = static_cast<double>(stored);
            if (!info.hasRange) {
                info.minimum = info.maximum = kept;
                info.hasRange = true;
            } else {
                info.minimum = std::min(info.minimum, kept);
                info.maximum = std::max(info.maximum, kept);
            }
        }
        grid.GetPointData()->AddArray(array);
    }

    vtkUnstructuredGrid* volume_;
    vtkUnstructuredGrid* surface_;
};

std::vector<std::string> array_names(vtkUnstructuredGrid* grid) {
    std::vector<std::string> names;
    if (grid == nullptr) return names;
    vtkPointData* data = grid->GetPointData();
    for (int index = 0; index < data->GetNumberOfArrays(); ++index) names.emplace_back(data->GetArrayName(index));
    return names;
}

void check_components(vtkUnstructuredGrid* grid, const char* fileName) {
    for (const std::string& name : array_names(grid)) {
        if (!is_known(name)) continue;
        const int components = raw(grid, name)->GetNumberOfComponents();
        if (components != expected_components(name)) {
            fail(AERO_ERR_FORMAT, std::string(fileName) + ": SU2's " + name + " array has " + std::to_string(components) +
                                      " components; AeroCore expects " + std::to_string(expected_components(name)) + ".");
        }
    }
}

/// F3: Pressure = Pressure_Coefficient / 2 and Density = 1 when SU2 non-dimensionalised by
/// the run's free stream (INC_NONDIM= INITIAL_VALUES).
void check_non_dimensional(vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface, std::vector<Issue>& issues) {
    double maxDifference = -1.0; // negative: not measured
    std::vector<double> densities;
    for (vtkUnstructuredGrid* grid : {volume, surface}) {
        if (grid == nullptr) continue;
        vtkDataArray* pressure = raw(grid, "Pressure");
        vtkDataArray* cp = raw(grid, "Pressure_Coefficient");
        vtkDataArray* density = raw(grid, "Density");
        for (vtkIdType node = 0; node < grid->GetNumberOfPoints(); ++node) {
            if (pressure != nullptr && cp != nullptr) {
                const double difference = std::fabs(cp->GetComponent(node, 0) - 2.0 * pressure->GetComponent(node, 0));
                if (std::isfinite(difference)) maxDifference = std::max(maxDifference, difference);
            }
            if (density != nullptr) {
                const double value = density->GetComponent(node, 0);
                if (std::isfinite(value)) densities.push_back(value);
            }
        }
    }
    double median = 1.0;
    if (!densities.empty()) {
        const auto middle = densities.begin() + static_cast<std::ptrdiff_t>(densities.size() / 2);
        std::nth_element(densities.begin(), middle, densities.end());
        median = *middle;
    }
    const bool pressureMismatch = maxDifference > 1e-4;
    const bool densityMismatch = std::fabs(median - 1.0) > 1e-3;
    if (!pressureMismatch && !densityMismatch) return;
    std::string measured;
    if (maxDifference >= 0.0) {
        measured = "max |Pressure_Coefficient - 2 Pressure| = " + format_significant(maxDifference, 6) +
                   ", expected 0 within 1e-4";
    }
    if (!densities.empty()) {
        if (!measured.empty()) measured += "; ";
        measured += "median Density = " + format_significant(median, 6) + ", expected 1 within 1e-3";
    }
    issues.push_back({Severity::Warning, "nonDimensionalMismatch", "",
                      "The solution does not look non-dimensionalised by the run's free stream; SI values may be wrong (" +
                          measured + ")."});
}

/// The core's own vorticity and Q-criterion from the SI velocity, whatever SU2 wrote, so that
/// every run uses one tested definition. Volume only.
void add_vorticity_fields(TableBuilder& table, vtkUnstructuredGrid* volume) {
    if (volume == nullptr || volume->GetPointData()->GetArray(kVelocityArray) == nullptr) return;
    // Structure plus the velocity only: the filter copies every input array to its output.
    vtkNew<vtkUnstructuredGrid> input;
    input->CopyStructure(volume);
    input->GetPointData()->AddArray(volume->GetPointData()->GetArray(kVelocityArray));
    vtkNew<results_detail::VtkMessageLog> log;
    vtkNew<vtkGradientFilter> gradient;
    log->watch_algorithm(gradient);
    gradient->SetInputData(input);
    gradient->SetInputArrayToProcess(0, 0, 0, vtkDataObject::FIELD_ASSOCIATION_POINTS, kVelocityArray);
    gradient->SetComputeGradient(false);
    gradient->SetComputeVorticity(true);
    gradient->SetComputeQCriterion(true);
    gradient->SetFasterApproximation(false);
    // Own names: the default "Vorticity" is SU2's array name.
    gradient->SetVorticityArrayName("aero:vorticity");
    gradient->SetQCriterionArrayName("aero:q");
    gradient->Update();
    results_detail::check_filter(*log, "Computing the vorticity");
    vtkPointData* output = vtkDataSet::SafeDownCast(gradient->GetOutput())->GetPointData();
    vtkDataArray* vorticity = output->GetArray("aero:vorticity");
    vtkDataArray* q = output->GetArray("aero:q");
    if (vorticity == nullptr || q == nullptr) fail(AERO_ERR_INTERNAL, "VTK's gradient filter returned no vorticity.");
    // Keep the arrays alive for the value functions below (they read from `output`).
    vtkSmartPointer<vtkDataArray> keepVorticity = vorticity;
    vtkSmartPointer<vtkDataArray> keepQ = q;
    const std::string method =
        " Node value = average of the linear gradients of the cells around the node (one-sided at walls); "
        "indicative on coarse meshes. Computed by AeroCore from the velocity, whatever SU2 wrote.";
    const auto from = [](vtkSmartPointer<vtkDataArray> array, int component) -> NodeValue {
        return [array, component](vtkIdType node) { return array->GetComponent(node, component); };
    };
    table.add(make_info("vorticityMagnitude", "Vorticity magnitude", "1/s", FieldKind::Magnitude, "vorticity",
                        "derived", "|curl V|." + method),
              [keepVorticity](vtkIdType node) {
                  double sum = 0.0;
                  for (int c = 0; c < 3; ++c) sum += keepVorticity->GetComponent(node, c) * keepVorticity->GetComponent(node, c);
                  return std::sqrt(sum);
              },
              NodeValue());
    const char* const ids[] = {"vorticityX", "vorticityY", "vorticityZ"};
    const char* const axes[] = {"x", "y", "z"};
    for (int c = 0; c < 3; ++c) {
        table.add(make_info(ids[c], std::string("Vorticity ") + axes[c], "1/s", FieldKind::VectorComponent, "vorticity",
                            "derived", std::string("Component ") + axes[c] + " of curl V." + method),
                  from(keepVorticity, c), NodeValue());
    }
    table.add(make_info("qCriterion", "Q-criterion", "1/s^2", FieldKind::Scalar, "vorticity", "derived",
                        "Q = 0.5 (||Omega||^2 - ||S||^2), Omega and S being the antisymmetric and symmetric parts of "
                        "the velocity gradient (tensor norms); positive where rotation dominates strain (vortex "
                        "cores)." + method),
              from(keepQ, 0), NodeValue());
}

/// The fields AeroCore converts or derives, in the documented order.
void add_known_fields(TableBuilder& table, vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface,
                      const Scales& s) {
    const auto both = [&](const char* name, int component, double factor) {
        return std::make_pair(scaled(raw(volume, name), component, factor),
                              scaled(raw(surface, name), component, factor));
    };
    const std::string speed = format_significant(s.speed, 6) + " m/s";

    // pressure group (part 1) and velocity group
    {
        const auto values = both("Pressure", 0, s.pressure);
        table.add(make_info("pressure", "Pressure (gauge, relative to free stream)", "Pa", FieldKind::Scalar,
                            "pressure", "solver",
                            "Static pressure minus the free-stream static pressure: SU2's Pressure (gauge, "
                            "non-dimensional by rho_inf V_inf^2) times rho_inf V_inf^2 = " +
                                format_significant(s.pressure, 6) + " Pa."),
                  values.first, values.second);
    }
    {
        const auto values = both("Pressure_Coefficient", 0, 1.0);
        table.add(make_info("pressureCoefficient", "Pressure coefficient", "1", FieldKind::Scalar, "pressure",
                            "solver",
                            "SU2's Pressure_Coefficient: (p - p_inf) / q_inf, with the free-stream dynamic pressure "
                            "q_inf = 0.5 rho_inf V_inf^2 = " +
                                format_significant(s.dynamicPressure, 6) + " Pa."),
                  values.first, values.second);
    }
    table.add(make_info("totalPressureCoefficient", "Total-pressure coefficient", "1", FieldKind::Scalar, "pressure",
                        "derived",
                        "Cp + |V|^2 / V_inf^2 from the solver's pressure coefficient and velocity (incompressible "
                        "total-pressure coefficient). Exactly 1 in loss-free flow; below 1 marks a total-pressure "
                        "loss, physical or numerical; above 1 is not physical in steady flow and marks numerical "
                        "error."),
              total_pressure(raw(volume, "Pressure_Coefficient"), raw(volume, "Velocity")),
              total_pressure(raw(surface, "Pressure_Coefficient"), raw(surface, "Velocity")));
    table.add(make_info("velocityMagnitude", "Velocity magnitude", "m/s", FieldKind::Magnitude, "velocity", "derived",
                        "|V|: the magnitude of SU2's Velocity (non-dimensional, V / V_inf) times V_inf = " + speed +
                            "."),
              magnitude(raw(volume, "Velocity"), s.speed), magnitude(raw(surface, "Velocity"), s.speed));
    const char* const axes[] = {"x", "y", "z"};
    const char* const velocityIds[] = {"velocityX", "velocityY", "velocityZ"};
    for (int component = 0; component < 3; ++component) {
        const std::string axis = axes[component];
        const auto values = both("Velocity", component, s.speed);
        table.add(make_info(velocityIds[component], "Velocity " + axis + " (wind axes)", "m/s",
                            FieldKind::VectorComponent, "velocity", "solver",
                            "SU2's Velocity " + axis + " component (non-dimensional, V / V_inf) times V_inf = " + speed +
                                "."),
                  values.first, values.second);
    }
    {
        const auto values = both("Density", 0, s.density);
        table.add(make_info("density", "Density", "kg/m^3", FieldKind::Scalar, "pressure", "solver",
                            "SU2's Density (non-dimensional, rho / rho_inf) times rho_inf = " +
                                format_significant(s.density, 6) + " kg/m^3."),
                  values.first, values.second);
    }
    {
        const auto values = both("Temperature", 0, s.temperature);
        table.add(make_info("temperature", "Temperature", "K", FieldKind::Scalar, "pressure", "solver",
                            "SU2's Temperature (non-dimensional, T / T_inf) times T_inf = " +
                                format_significant(s.temperature, 6) + " K. Constant when the energy equation is off." +
                                kNotYetSeen),
                  values.first, values.second);
    }

    add_vorticity_fields(table, volume);

    // surface group: wall quantities from surface_flow.vtu only
    vtkDataArray* friction = raw(surface, "Skin_Friction_Coefficient");
    table.add(make_info("skinFrictionMagnitude", "Skin-friction coefficient magnitude", "1", FieldKind::Magnitude,
                        "surface", "derived",
                        "|Cf|: the magnitude of SU2's Skin_Friction_Coefficient (tangential wall stress over q_inf)." +
                            kWallOnly + kNotYetSeen),
              NodeValue(), magnitude(friction, 1.0));
    const char* const frictionIds[] = {"skinFrictionX", "skinFrictionY", "skinFrictionZ"};
    for (int component = 0; component < 3; ++component) {
        const std::string axis = axes[component];
        table.add(make_info(frictionIds[component], "Skin-friction coefficient " + axis, "1",
                            FieldKind::VectorComponent, "surface", "solver",
                            "SU2's Skin_Friction_Coefficient " + axis +
                                " component: the tangential stress of the fluid on the wall over q_inf." + kWallOnly +
                                kNotYetSeen),
                  NodeValue(), scaled(friction, component, 1.0));
    }
    table.add(make_info("wallShearStress", "Wall shear stress", "Pa", FieldKind::Magnitude, "surface", "derived",
                        "|Cf| q_inf, with q_inf = " + format_significant(s.dynamicPressure, 6) +
                            " Pa: the magnitude of the tangential wall stress." + kWallOnly + kNotYetSeen),
              NodeValue(), magnitude(friction, s.dynamicPressure));
    table.add(make_info("yPlus", "y+ (first-cell wall distance in viscous units)", "1", FieldKind::Scalar, "surface",
                        "solver", "SU2's Y_Plus." + kWallOnly + kNotYetSeen),
              NodeValue(), scaled(raw(surface, "Y_Plus"), 0, 1.0));
    table.add(make_info("heatFlux", "Wall heat flux", "W/m^2", FieldKind::Scalar, "surface", "solver",
                        "SU2's Heat_Flux (non-dimensional) times rho_inf V_inf^3 = " +
                            format_significant(s.pressure * s.speed, 6) + " W/m^2." + kWallOnly + kNotYetSeen),
              NodeValue(), scaled(raw(surface, "Heat_Flux"), 0, s.pressure * s.speed));

    // turbulence group
    const double viscosityScale = s.density * s.speed * 1.0; // rho_inf V_inf L_ref, L_ref = 1 m
    {
        const auto values = both("Laminar_Viscosity", 0, viscosityScale);
        table.add(make_info("laminarViscosity", "Laminar (dynamic) viscosity", "Pa s", FieldKind::Scalar, "turbulence",
                            "solver",
                            "SU2's Laminar_Viscosity (non-dimensional) times rho_inf V_inf 1 m = " +
                                format_significant(viscosityScale, 6) + " Pa s." + kNotYetSeen),
                  values.first, values.second);
    }
    {
        const auto values = both("Eddy_Viscosity", 0, viscosityScale);
        table.add(make_info("eddyViscosity", "Eddy (turbulent) viscosity", "Pa s", FieldKind::Scalar, "turbulence",
                            "solver",
                            "SU2's Eddy_Viscosity (non-dimensional) times rho_inf V_inf 1 m = " +
                                format_significant(viscosityScale, 6) + " Pa s." + kNotYetSeen),
                  values.first, values.second);
    }
    {
        const auto values = both("Nu_Tilde", 0, s.speed * 1.0);
        table.add(make_info("nuTilde", "Spalart-Allmaras variable nu-tilde", "m^2/s", FieldKind::Scalar, "turbulence",
                            "solver",
                            "SU2's Nu_Tilde (non-dimensional) times V_inf 1 m = " + format_significant(s.speed, 6) +
                                " m^2/s." + kTurbulenceNote + kNotYetSeen),
                  values.first, values.second);
    }
    {
        const auto values = both("Turb_Kin_Energy", 0, s.speed * s.speed);
        table.add(make_info("turbulentKineticEnergy", "Turbulent kinetic energy", "m^2/s^2", FieldKind::Scalar,
                            "turbulence", "solver",
                            "SU2's Turb_Kin_Energy (non-dimensional) times V_inf^2 = " +
                                format_significant(s.speed * s.speed, 6) + " m^2/s^2." + kTurbulenceNote + kNotYetSeen),
                  values.first, values.second);
    }
    {
        const auto values = both("Omega", 0, s.speed / 1.0);
        table.add(make_info("specificDissipationRate", "Specific dissipation rate (omega)", "1/s", FieldKind::Scalar,
                            "turbulence", "solver",
                            "SU2's Omega (non-dimensional) times V_inf / 1 m = " + format_significant(s.speed, 6) +
                                " 1/s." + kTurbulenceNote + kNotYetSeen),
                  values.first, values.second);
    }
}

std::string solver_note(const std::string& name, const Scales& s) {
    if (name == "Vorticity") {
        return " Multiply by V_inf / 1 m = " + format_significant(s.speed, 6) +
               " 1/s for SI; not converted because no viscous run has been checked.";
    }
    if (name == "Q_Criterion") {
        return " Multiply by V_inf^2 / 1 m^2 = " + format_significant(s.speed * s.speed, 6) +
               " 1/s^2 for SI; not converted because no viscous run has been checked.";
    }
    return std::string();
}

/// Every array AeroCore does not know, unchanged, as su2:<name> (wall quantities in
/// flow.vtu are never listed: they are known and taken from the surface only).
void add_solver_fields(TableBuilder& table, vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface,
                       const std::vector<std::string>& volumeNames, const std::vector<std::string>& surfaceNames,
                       const Scales& s) {
    std::vector<std::string> names;
    for (const auto* list : {&volumeNames, &surfaceNames}) {
        for (const std::string& name : *list) {
            if (!is_known(name) && std::find(names.begin(), names.end(), name) == names.end()) names.push_back(name);
        }
    }
    for (const std::string& name : names) {
        vtkDataArray* onVolume = raw(volume, name);
        vtkDataArray* onSurface = raw(surface, name);
        const int components = (onVolume != nullptr ? onVolume : onSurface)->GetNumberOfComponents();
        if (onVolume != nullptr && onSurface != nullptr && onSurface->GetNumberOfComponents() != components) {
            fail(AERO_ERR_FORMAT, "SU2's " + name + " array has " + std::to_string(components) + " components in " +
                                      kVolumeFile + " but " + std::to_string(onSurface->GetNumberOfComponents()) +
                                      " in " + kSurfaceFile + ".");
        }
        const std::string written = "Written by SU2 as " + name;
        const std::string unconverted = ", non-dimensional, not converted (unknown to AeroCore)." + solver_note(name, s);
        if (components == 1) {
            table.add(make_info("su2:" + name, "SU2 " + name + " (non-dimensional)", "1", FieldKind::Scalar, "solver",
                                "solver", written + unconverted),
                      scaled(onVolume, 0, 1.0), scaled(onSurface, 0, 1.0));
            continue;
        }
        const char* const axes[] = {"x", "y", "z"};
        for (int component = 0; component < components; ++component) {
            const std::string suffix = components == 3 ? axes[component] : std::to_string(component);
            table.add(make_info("su2:" + name + ":" + suffix, "SU2 " + name + " " + suffix + " (non-dimensional)", "1",
                                FieldKind::VectorComponent, "solver", "solver",
                                written + " (component " + suffix + ")" + unconverted),
                      scaled(onVolume, component, 1.0), scaled(onSurface, component, 1.0));
        }
        if (components == 3) {
            // Computed by the core, so "derived" (the contract: source says who computed it).
            table.add(make_info("su2:" + name + ":magnitude", "SU2 " + name + " magnitude (non-dimensional)", "1",
                                FieldKind::Magnitude, "solver", "derived",
                                "Magnitude of the three components written by SU2 as " + name + unconverted),
                      magnitude(onVolume, 1.0), magnitude(onSurface, 1.0));
        }
    }
}

void add_velocity_array(vtkUnstructuredGrid* volume, double speed) {
    vtkDataArray* velocity = raw(volume, "Velocity");
    if (velocity == nullptr) return;
    vtkNew<vtkFloatArray> array;
    array->SetName(kVelocityArray);
    array->SetNumberOfComponents(3);
    array->SetNumberOfTuples(volume->GetNumberOfPoints());
    for (vtkIdType node = 0; node < volume->GetNumberOfPoints(); ++node) {
        for (int component = 0; component < 3; ++component) {
            const double value = velocity->GetComponent(node, component) * speed;
            array->SetComponent(node, component,
                                std::isfinite(value) ? value : std::numeric_limits<double>::quiet_NaN());
        }
    }
    volume->GetPointData()->AddArray(array);
}

void remove_arrays(vtkUnstructuredGrid* grid, const std::vector<std::string>& names) {
    if (grid == nullptr) return;
    for (const std::string& name : names) grid->GetPointData()->RemoveArray(name.c_str());
}

std::string count_text(std::size_t count, vtkUnstructuredGrid* grid, const char* fileName) {
    return std::to_string(count) + " of the " + std::to_string(grid->GetNumberOfPoints()) + " nodes in " + fileName;
}

void report_non_finite(const std::vector<FieldInfo>& fields, vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface,
                       std::vector<Issue>& issues) {
    for (const FieldInfo& field : fields) {
        if (field.volumeNonFinite == 0 && field.surfaceNonFinite == 0) continue;
        std::string where;
        if (field.volumeNonFinite > 0) where = count_text(field.volumeNonFinite, volume, kVolumeFile);
        if (field.surfaceNonFinite > 0) {
            if (!where.empty()) where += " and ";
            where += count_text(field.surfaceNonFinite, surface, kSurfaceFile);
        }
        issues.push_back({Severity::Warning, "nonFiniteValues", "",
                          field.label + " (" + field.id + ") has no finite value at " + where +
                              ". These values are kept as gaps (NaN) and left out of ranges."});
    }
}

/// Counts the nodes of one grid above `limit` in field `id`.
std::size_t count_above(vtkUnstructuredGrid* grid, const char* id, double limit) {
    if (grid == nullptr) return 0;
    vtkDataArray* array = grid->GetPointData()->GetArray(id);
    if (array == nullptr) return 0;
    std::size_t count = 0;
    for (vtkIdType node = 0; node < array->GetNumberOfTuples(); ++node) {
        if (array->GetComponent(node, 0) > limit) ++count;
    }
    return count;
}

void report_total_pressure(const std::vector<FieldInfo>& fields, vtkUnstructuredGrid* volume,
                           vtkUnstructuredGrid* surface, std::vector<Issue>& issues) {
    constexpr double kLimit = 1.02;
    const FieldInfo* field = find_field(fields, "totalPressureCoefficient");
    if (field == nullptr || !field->hasRange || field->maximum <= kLimit) return;
    std::string where;
    if (field->onVolume) where = count_text(count_above(volume, "totalPressureCoefficient", kLimit), volume, kVolumeFile);
    if (field->onSurface) {
        if (!where.empty()) where += " and ";
        where += count_text(count_above(surface, "totalPressureCoefficient", kLimit), surface, kSurfaceFile);
    }
    issues.push_back({Severity::Warning, "totalPressureAboveFreeStream", "",
                      "The total-pressure coefficient reaches " + format_significant(field->maximum, 4) +
                          " and exceeds 1.02 at " + where +
                          ". Above 1 is not physical in steady flow: the solution has numerical error there "
                          "(see the field totalPressureCoefficient)."});
}

} // namespace

const char* to_string(FieldKind kind) {
    switch (kind) {
    case FieldKind::Scalar: return "scalar";
    case FieldKind::VectorComponent: return "vectorComponent";
    case FieldKind::Magnitude: return "magnitude";
    }
    return "scalar";
}

std::string format_significant(double value, int digits) {
    if (std::isnan(value)) return "NaN";
    if (std::isinf(value)) return value > 0.0 ? "infinity" : "-infinity";
    if (value == 0.0) return "0";
    const int exponent = static_cast<int>(std::floor(std::log10(std::fabs(value))));
    const int decimals = digits - 1 - exponent;
    // Dividing by an exact power of ten gives the double nearest to the rounded decimal,
    // which format_number then prints without trailing noise.
    if (decimals >= 0 && decimals <= 22) {
        const double power = std::pow(10.0, decimals);
        return format_number(std::round(value * power) / power);
    }
    if (decimals < 0 && decimals >= -22) {
        const double power = std::pow(10.0, -decimals);
        return format_number(std::round(value / power) * power);
    }
    return format_number(value);
}

std::vector<FieldInfo> build_fields(vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface, const Case& snapshot,
                                    const FlowState& flow, std::vector<Issue>& issues) {
    const Scales s = scales_of(flow);
    const std::vector<std::string> volumeNames = array_names(volume);
    const std::vector<std::string> surfaceNames = array_names(surface);
    check_components(volume, kVolumeFile);
    check_components(surface, kSurfaceFile);
    check_non_dimensional(volume, surface, issues);

    add_velocity_array(volume, s.speed); // before the table: the core's vorticity is computed from it
    TableBuilder table(volume, surface);
    add_known_fields(table, volume, surface, s);
    add_solver_fields(table, volume, surface, volumeNames, surfaceNames, s);
    remove_arrays(volume, volumeNames);
    remove_arrays(surface, surfaceNames);

    report_non_finite(table.fields, volume, surface, issues);
    report_total_pressure(table.fields, volume, surface, issues);
    if (!is_viscous(snapshot.solver.physics)) {
        issues.push_back({Severity::Info, "inviscid", "",
                          "Inviscid (Euler) solution: no boundary layer, no friction, no separation."});
    }
    return table.fields;
}

const FieldInfo* find_field(const std::vector<FieldInfo>& fields, const std::string& id) {
    for (const FieldInfo& field : fields) {
        if (field.id == id) return &field;
    }
    return nullptr;
}

} // namespace aero
