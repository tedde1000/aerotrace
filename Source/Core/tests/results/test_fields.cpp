#include <doctest/doctest.h>

#include <cmath>
#include <limits>
#include <string>
#include <vector>

#include <vtkDataArray.h>
#include <vtkPointData.h>

#include "common/text.hpp"
#include "results/results_data.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

namespace {

double value_at(vtkUnstructuredGrid* grid, const char* id, vtkIdType node, int component = 0) {
    vtkDataArray* array = grid->GetPointData()->GetArray(id);
    REQUIRE(array != nullptr);
    return array->GetComponent(node, component);
}

std::vector<std::string> field_ids(const ResultsData& data) {
    std::vector<std::string> ids;
    for (const FieldInfo& field : data.fields) ids.push_back(field.id);
    return ids;
}

const Issue* find_issue(const ResultsData& data, const std::string& code) {
    for (const Issue& issue : data.issues) {
        if (issue.code == code) return &issue;
    }
    return nullptr;
}

const FieldInfo& field(const ResultsData& data, const char* id) {
    const FieldInfo* found = find_field(data.fields, id);
    REQUIRE_MESSAGE(found != nullptr, id);
    return *found;
}

/// A generated run: tetrahedra in [0,1]^3 and the closed box wall [0,1] x [0,2] x [0,3],
/// both with Pressure_Coefficient = x and SU2's other inviscid arrays, plus `extra`.
std::string generated_run(const std::string& name, const Case& value,
                          const std::function<void(vtkUnstructuredGrid*)>& extra = {}) {
    const std::string dir = fresh_dir(name);
    auto volume = tet_box(1, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0});
    auto wall = quad_box(1.0, 2.0, 3.0);
    for (vtkUnstructuredGrid* grid : {volume.Get(), wall.Get()}) {
        set_su2_arrays(grid, [](const double* p) { return p[0]; },
                       [](const double*, double* v) { v[0] = 1.0; v[1] = 0.5; v[2] = -0.25; });
        if (extra) extra(grid);
    }
    write_grid(volume, join_path(dir, "flow.vtu"));
    write_grid(wall, join_path(dir, "surface_flow.vtu"));
    write_snapshot(dir, value);
    return dir;
}

void set_constant(vtkUnstructuredGrid* grid, const char* name, double value) {
    set_point_array(grid, name, 1, [value](const double*, double* v) { v[0] = value; });
}

} // namespace

TEST_CASE("[A] tiny: SI fields in the documented order replace SU2's arrays") {
    const ResultsData data = open_results(tiny_run("fields-order"));
    CHECK(field_ids(data) == std::vector<std::string>{"pressure", "pressureCoefficient", "totalPressureCoefficient",
                                                      "velocityMagnitude", "velocityX", "velocityY", "velocityZ",
                                                      "density", "vorticityMagnitude", "vorticityX", "vorticityY",
                                                      "vorticityZ", "qCriterion"});
    for (const FieldInfo& info : data.fields) {
        CHECK_MESSAGE(info.onVolume, info.id);
        CHECK_MESSAGE(info.onSurface == (info.group != "vorticity"), info.id);
        CHECK(info.hasRange);
        CHECK(info.volumeNonFinite == 0);
    }
    CHECK(field(data, "pressure").unit == "Pa");
    CHECK(field(data, "pressure").source == "solver");
    CHECK(field(data, "totalPressureCoefficient").source == "derived");
    CHECK(field(data, "velocityMagnitude").kind == FieldKind::Magnitude);
    CHECK(field(data, "velocityY").kind == FieldKind::VectorComponent);
    CHECK(field(data, "density").group == "pressure");
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        CHECK(grid->GetPointData()->GetArray("Pressure") == nullptr);
        CHECK(grid->GetPointData()->GetArray("Velocity") == nullptr);
        CHECK(grid->GetPointData()->GetArray("Pressure_Coefficient") == nullptr);
    }
    vtkDataArray* velocity = data.volume->GetPointData()->GetArray(kVelocityArray);
    REQUIRE(velocity != nullptr);
    CHECK(velocity->GetNumberOfComponents() == 3);
    CHECK(data.surface->GetPointData()->GetArray(kVelocityArray) == nullptr);
    for (vtkIdType node = 0; node < data.volume->GetNumberOfPoints(); node += 97) {
        CHECK(velocity->GetComponent(node, 2) == doctest::Approx(value_at(data.volume, "velocityZ", node)));
    }
}

TEST_CASE("[A] tiny: pressure = Cp q_inf and density = rho_inf at every node") {
    const ResultsData data = open_results(tiny_run("fields-pressure"));
    const double q = data.flow.dynamicPressure;
    CHECK(q == doctest::Approx(0.5 * 1.225 * 900.0));
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        for (vtkIdType node = 0; node < grid->GetNumberOfPoints(); ++node) {
            const double expected = value_at(grid, "pressureCoefficient", node) * q;
            const double pressure = value_at(grid, "pressure", node);
            REQUIRE(std::fabs(pressure - expected) <= 1e-6 * std::max(std::fabs(expected), q));
            REQUIRE(value_at(grid, "density", node) == doctest::Approx(1.225).epsilon(1e-6));
        }
    }
}

TEST_CASE("[A] tiny: the inflow face carries the free stream") {
    const ResultsData data = open_results(tiny_run("fields-inflow"));
    int inflow = 0;
    for (vtkIdType node = 0; node < data.volume->GetNumberOfPoints(); ++node) {
        double point[3];
        data.volume->GetPoint(node, point);
        if (point[0] >= -9.999) continue;
        ++inflow;
        CHECK(value_at(data.volume, "velocityMagnitude", node) == doctest::Approx(30.0).epsilon(0.005));
        CHECK(value_at(data.volume, "velocityX", node) == doctest::Approx(29.886).epsilon(0.005));
        CHECK(std::fabs(value_at(data.volume, "velocityY", node)) < 0.1);
        CHECK(std::fabs(value_at(data.volume, "velocityZ", node) - 2.615) < 0.1);
    }
    CHECK(inflow == 30);
}

TEST_CASE("[A] tiny: total-pressure coefficient and the issues of an inviscid run") {
    const ResultsData data = open_results(tiny_run("fields-total"));
    const double speed2 = 30.0 * 30.0;
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        for (vtkIdType node = 0; node < grid->GetNumberOfPoints(); ++node) {
            const double vx = value_at(grid, "velocityX", node);
            const double vy = value_at(grid, "velocityY", node);
            const double vz = value_at(grid, "velocityZ", node);
            const double expected = value_at(grid, "pressureCoefficient", node) + (vx * vx + vy * vy + vz * vz) / speed2;
            REQUIRE(value_at(grid, "totalPressureCoefficient", node) == doctest::Approx(expected).epsilon(1e-5));
        }
    }
    const Issue* above = find_issue(data, "totalPressureAboveFreeStream");
    REQUIRE(above != nullptr);
    CHECK(above->severity == Severity::Warning);
    // The counts and the maximum, from the field arrays checked above.
    std::size_t counts[2] = {0, 0};
    double maximum = 0.0;
    int which = 0;
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        for (vtkIdType node = 0; node < grid->GetNumberOfPoints(); ++node) {
            const double value = value_at(grid, "totalPressureCoefficient", node);
            maximum = std::max(maximum, value);
            if (value > 1.02) ++counts[which];
        }
        ++which;
    }
    CHECK(contains(above->message, "reaches " + format_significant(maximum, 4) + " and exceeds 1.02 at " +
                                       std::to_string(counts[0]) + " of the 1242 nodes in flow.vtu and " +
                                       std::to_string(counts[1]) + " of the 741 nodes in surface_flow.vtu."));
    CHECK(counts[0] > 0);
    CHECK(counts[1] > 0);
    MESSAGE(above->message);
    const Issue* inviscid = find_issue(data, "inviscid");
    REQUIRE(inviscid != nullptr);
    CHECK(inviscid->severity == Severity::Info);
    CHECK(inviscid->message == "Inviscid (Euler) solution: no boundary layer, no friction, no separation.");
    CHECK(find_issue(data, "nonDimensionalMismatch") == nullptr);
    CHECK(find_issue(data, "nonFiniteValues") == nullptr);
}

TEST_CASE("[A] generated: every converted array with density 2 kg/m^3 and speed 3 m/s") {
    Case value = generated_case();
    value.solver.physics = Physics::RansSST;
    const ResultsData data = open_results(generated_run("fields-convert", value, [](vtkUnstructuredGrid* grid) {
        set_constant(grid, "Temperature", 1.1);
        set_constant(grid, "Laminar_Viscosity", 0.5);
        set_constant(grid, "Eddy_Viscosity", 0.25);
        set_constant(grid, "Nu_Tilde", 0.2);
        set_constant(grid, "Turb_Kin_Energy", 0.3);
        set_constant(grid, "Omega", 0.4);
        set_constant(grid, "Heat_Flux", 0.1);
        set_constant(grid, "Y_Plus", 1.5);
        set_point_array(grid, "Skin_Friction_Coefficient", 3, [](const double*, double* v) {
            v[0] = 0.003; v[1] = 0.0; v[2] = 0.001;
        });
    }));
    CHECK(field_ids(data) ==
          std::vector<std::string>{"pressure", "pressureCoefficient", "totalPressureCoefficient", "velocityMagnitude",
                                   "velocityX", "velocityY", "velocityZ", "density", "temperature",
                                   "vorticityMagnitude", "vorticityX", "vorticityY", "vorticityZ", "qCriterion",
                                   "skinFrictionMagnitude", "skinFrictionX", "skinFrictionY", "skinFrictionZ",
                                   "wallShearStress", "yPlus", "heatFlux", "laminarViscosity", "eddyViscosity",
                                   "nuTilde", "turbulentKineticEnergy", "specificDissipationRate"});
    const double q = 0.5 * 2.0 * 9.0;
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        for (vtkIdType node = 0; node < grid->GetNumberOfPoints(); ++node) {
            double point[3];
            grid->GetPoint(node, point);
            CHECK(value_at(grid, "pressure", node) == doctest::Approx(18.0 * 0.5 * point[0]));
            CHECK(value_at(grid, "pressureCoefficient", node) == doctest::Approx(point[0]));
            CHECK(value_at(grid, "totalPressureCoefficient", node) == doctest::Approx(point[0] + 1.3125));
            CHECK(value_at(grid, "velocityX", node) == doctest::Approx(3.0));
            CHECK(value_at(grid, "velocityY", node) == doctest::Approx(1.5));
            CHECK(value_at(grid, "velocityZ", node) == doctest::Approx(-0.75));
            CHECK(value_at(grid, "velocityMagnitude", node) == doctest::Approx(3.0 * std::sqrt(1.3125)));
            CHECK(value_at(grid, "density", node) == doctest::Approx(2.0));
            CHECK(value_at(grid, "temperature", node) == doctest::Approx(1.1 * 288.15));
            CHECK(value_at(grid, "laminarViscosity", node) == doctest::Approx(3.0));
            CHECK(value_at(grid, "eddyViscosity", node) == doctest::Approx(1.5));
            CHECK(value_at(grid, "nuTilde", node) == doctest::Approx(0.6));
            CHECK(value_at(grid, "turbulentKineticEnergy", node) == doctest::Approx(2.7));
            CHECK(value_at(grid, "specificDissipationRate", node) == doctest::Approx(1.2));
        }
    }
    const double cf = std::sqrt(0.003 * 0.003 + 0.001 * 0.001);
    for (vtkIdType node = 0; node < data.surface->GetNumberOfPoints(); ++node) {
        CHECK(value_at(data.surface, "skinFrictionX", node) == doctest::Approx(0.003));
        CHECK(value_at(data.surface, "skinFrictionZ", node) == doctest::Approx(0.001));
        CHECK(value_at(data.surface, "skinFrictionMagnitude", node) == doctest::Approx(cf));
        CHECK(value_at(data.surface, "wallShearStress", node) == doctest::Approx(cf * q));
        CHECK(value_at(data.surface, "yPlus", node) == doctest::Approx(1.5));
        CHECK(value_at(data.surface, "heatFlux", node) == doctest::Approx(0.1 * 2.0 * 27.0));
    }
    // Wall quantities come from the surface file only; flow.vtu's copies are dropped, not listed.
    for (const char* id : {"skinFrictionMagnitude", "skinFrictionX", "wallShearStress", "yPlus", "heatFlux"}) {
        CHECK_MESSAGE(!field(data, id).onVolume, id);
        CHECK_MESSAGE(field(data, id).onSurface, id);
        CHECK(data.volume->GetPointData()->GetArray(id) == nullptr);
    }
    CHECK(contains(field(data, "yPlus").definition, "From surface_flow.vtu only"));
    for (const FieldInfo& info : data.fields) CHECK_MESSAGE(info.id.rfind("su2:", 0) != 0, info.id);
    CHECK(contains(field(data, "temperature").definition, "Conversion not yet checked against a real viscous run."));
    CHECK(!contains(field(data, "pressure").definition, "not yet checked"));
    CHECK(contains(field(data, "nuTilde").definition, "SU2 writes its turbulence solution variables unchanged"));
    for (const char* id : {"temperature", "laminarViscosity", "eddyViscosity", "nuTilde", "turbulentKineticEnergy",
                           "specificDissipationRate", "yPlus", "heatFlux", "skinFrictionX", "wallShearStress"}) {
        CHECK_MESSAGE(ends_with(field(data, id).definition, "Conversion not yet checked against a real viscous run."), id);
    }
    CHECK(!contains(field(data, "laminarViscosity").definition, "turbulence solution variables"));
    CHECK(field(data, "laminarViscosity").group == "turbulence");
    CHECK(field(data, "heatFlux").unit == "W/m^2");
    CHECK(find_issue(data, "inviscid") == nullptr);
    CHECK(find_issue(data, "nonDimensionalMismatch") == nullptr);
}

TEST_CASE("[A] generated: values that are not non-dimensional are flagged") {
    const ResultsData data = open_results(generated_run("fields-mismatch", generated_case(), [](vtkUnstructuredGrid* grid) {
        set_point_array(grid, "Pressure", 1, [](const double* p, double* v) { v[0] = p[0]; }); // Cp, not Cp / 2
        set_constant(grid, "Density", 2.0);                                                     // dimensional
    }));
    const Issue* issue = find_issue(data, "nonDimensionalMismatch");
    REQUIRE(issue != nullptr);
    CHECK(issue->severity == Severity::Warning);
    CHECK(contains(issue->message, "max |Pressure_Coefficient - 2 Pressure| = 1,"));
    CHECK(contains(issue->message, "median Density = 2,"));
    CHECK(contains(issue->message, "SI values may be wrong"));
}

TEST_CASE("[A] generated: arrays unknown to AeroCore become su2:* fields, unchanged") {
    const std::string dir = generated_run("fields-unknown", generated_case());
    auto volume = read_grid(join_path(dir, "flow.vtu"));
    set_constant(volume, "Custom_Field", 7.0);
    set_point_array(volume, "Vorticity", 3, [](const double*, double* v) { v[0] = 1.0; v[1] = 2.0; v[2] = 2.0; });
    write_grid(volume, join_path(dir, "flow.vtu"));
    const ResultsData data = open_results(dir);
    const FieldInfo& custom = field(data, "su2:Custom_Field");
    CHECK(custom.group == "solver");
    CHECK(custom.unit == "1");
    CHECK(custom.source == "solver");
    CHECK(custom.label == "SU2 Custom_Field (non-dimensional)");
    CHECK(custom.definition == "Written by SU2 as Custom_Field, non-dimensional, not converted (unknown to AeroCore).");
    CHECK(custom.onVolume);
    CHECK(!custom.onSurface);
    CHECK(value_at(data.volume, "su2:Custom_Field", 0) == doctest::Approx(7.0));
    CHECK(field(data, "su2:Vorticity:y").kind == FieldKind::VectorComponent);
    CHECK(value_at(data.volume, "su2:Vorticity:y", 3) == doctest::Approx(2.0));
    const FieldInfo& magnitude = field(data, "su2:Vorticity:magnitude");
    CHECK(magnitude.kind == FieldKind::Magnitude);
    CHECK(magnitude.source == "derived");
    CHECK(value_at(data.volume, "su2:Vorticity:magnitude", 5) == doctest::Approx(3.0));
    CHECK(contains(field(data, "su2:Vorticity:x").definition, "Multiply by V_inf / 1 m = 3 1/s for SI"));
    // The su2:* fields follow the known ones; SU2's Vorticity stays beside the core's own.
    CHECK(data.fields.back().id == "su2:Vorticity:magnitude");
    CHECK(field(data, "vorticityZ").source == "derived");
    CHECK(value_at(data.volume, "vorticityZ", 5) == doctest::Approx(0.0)); // uniform velocity
    CHECK(value_at(data.volume, "su2:Vorticity:z", 5) == doctest::Approx(2.0));
}

TEST_CASE("[A] generated: a value that is not a number is kept as NaN, counted and reported") {
    const std::string dir = generated_run("fields-nan", generated_case());
    auto volume = read_grid(join_path(dir, "flow.vtu"));
    volume->GetPointData()->GetArray("Pressure")->SetComponent(0, 0, std::numeric_limits<double>::quiet_NaN());
    write_grid(volume, join_path(dir, "flow.vtu"));
    const ResultsData data = open_results(dir);
    CHECK(std::isnan(value_at(data.volume, "pressure", 0)));
    const FieldInfo& pressure = field(data, "pressure");
    CHECK(pressure.volumeNonFinite == 1);
    CHECK(pressure.surfaceNonFinite == 0);
    CHECK(pressure.hasRange);
    CHECK(pressure.minimum == doctest::Approx(0.0));
    CHECK(pressure.maximum == doctest::Approx(9.0));
    const Issue* issue = find_issue(data, "nonFiniteValues");
    REQUIRE(issue != nullptr);
    CHECK(issue->message == "Pressure (gauge, relative to free stream) (pressure) has no finite value at 1 of the 8 "
                            "nodes in flow.vtu. These values are kept as gaps (NaN) and left out of ranges.");
}

TEST_CASE("[A] a known SU2 array with the wrong number of components is a format error") {
    const std::string dir = generated_run("fields-components", generated_case(), [](vtkUnstructuredGrid* grid) {
        set_point_array(grid, "Velocity", 2, [](const double*, double* v) { v[0] = 1.0; v[1] = 0.0; });
    });
    const auto error = error_of([&] { open_results(dir); });
    CHECK(error.first == AERO_ERR_FORMAT);
    CHECK(contains(error.second, "Velocity array has 2 components; AeroCore expects 3."));
}

TEST_CASE("[B] the core's vorticity and Q-criterion on analytic velocity fields") {
    // File Velocity times V_inf = 3 m/s: (-y, x, 0) is a solid-body rotation, (x, -y, 0) pure strain.
    struct Expected {
        const char* name;
        void (*velocity)(const double*, double*);
        double vorticityZ;
        double q;
    };
    const Expected cases[] = {
        {"rotation", [](const double* p, double* v) { v[0] = -p[1]; v[1] = p[0]; v[2] = 0.0; }, 6.0, 9.0},
        {"strain", [](const double* p, double* v) { v[0] = p[0]; v[1] = -p[1]; v[2] = 0.0; }, 0.0, -9.0},
    };
    for (const Expected& expected : cases) {
        CAPTURE(expected.name);
        const std::string dir = fresh_dir(std::string("fields-vorticity-") + expected.name);
        auto volume = tet_box(4, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0});
        set_su2_arrays(volume, [](const double*) { return 0.0; }, expected.velocity);
        write_grid(volume, join_path(dir, "flow.vtu"));
        write_snapshot(dir, generated_case());
        const ResultsData data = open_results(dir);
        const FieldInfo& q = field(data, "qCriterion");
        CHECK(q.unit == "1/s^2");
        CHECK(q.group == "vorticity");
        CHECK(!q.onSurface);
        CHECK(contains(q.definition, "Q = 0.5 (||Omega||^2 - ||S||^2)"));
        for (vtkIdType node = 0; node < data.volume->GetNumberOfPoints(); ++node) {
            REQUIRE(value_at(data.volume, "vorticityX", node) == doctest::Approx(0.0).epsilon(1e-5));
            REQUIRE(std::fabs(value_at(data.volume, "vorticityY", node)) < 1e-5);
            REQUIRE(std::fabs(value_at(data.volume, "vorticityZ", node) - expected.vorticityZ) < 1e-5);
            REQUIRE(std::fabs(value_at(data.volume, "vorticityMagnitude", node) - std::fabs(expected.vorticityZ)) < 1e-5);
            REQUIRE(std::fabs(value_at(data.volume, "qCriterion", node) - expected.q) < 1e-5);
        }
    }
}

TEST_CASE("[A] format_significant rounds without locale or float noise") {
    CHECK(format_significant(1102.5, 6) == "1102.5");
    CHECK(format_significant(0.30000001192092896, 6) == "0.3");
    CHECK(format_significant(-0.0031622776, 4) == "-0.003162");
    double parsed = 0.0;
    REQUIRE(parse_double(format_significant(123456789.0, 3), parsed));
    CHECK(parsed == 123000000.0);
    CHECK(format_significant(0.0, 6) == "0");
}
