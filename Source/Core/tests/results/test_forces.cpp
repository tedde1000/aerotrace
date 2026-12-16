#include <doctest/doctest.h>

#include <cmath>
#include <string>

#include "common/text.hpp"

#include <vtkIdList.h>
#include <vtkNew.h>
#include <vtkPoints.h>

#include "results/force_integration.hpp"
#include "results/results_data.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

namespace {

const char* const kNine[] = {"cl", "cd", "csf", "cmx", "cmy", "cmz", "cfx", "cfy", "cfz"};

double total(const json& forces, const char* key) { return forces["coefficients"][key]["total"].get<double>(); }

bool any_note_contains(const json& forces, const std::string& part) {
    for (const json& note : forces["notes"]) {
        if (contains(note.get<std::string>(), part)) return true;
    }
    return false;
}

void check_literals(const json& forces, const double (&expected)[9]) {
    for (int i = 0; i < 9; ++i) {
        CHECK_MESSAGE(std::fabs(total(forces, kNine[i]) - expected[i]) <= 2e-6, kNine[i], " = ", total(forces, kNine[i]));
    }
}

json box_forces(const std::string& name, bool friction) {
    const std::string dir = fresh_dir(name);
    auto box = quad_box(1.0, 2.0, 3.0);
    set_su2_arrays(box, [](const double* p) { return p[0]; }, [](const double*, double* v) { v[0] = 1.0; v[1] = v[2] = 0.0; });
    if (friction) {
        set_point_array(box, "Skin_Friction_Coefficient", 3, [](const double*, double* v) {
            v[0] = 0.003; v[1] = 0.002; v[2] = 0.001;
        });
    }
    write_grid(box, join_path(dir, "surface_flow.vtu"));
    write_snapshot(dir, generated_case());
    return integrate_forces_json(open_results(dir), generated_case());
}

} // namespace

TEST_CASE("[A] integrated totals equal SU2's on tiny and on the wing (F4)") {
    SUBCASE("tiny") {
        const double expected[9] = {0.389545, 0.006111, -0.002125, -0.004786, -0.079041,
                                    0.009854, -0.027863, -0.002125, 0.388595};
        const json forces = integrate_forces_json(open_results(tiny_run("forces-tiny")), tiny_case());
        check_literals(forces, expected);
        CHECK(forces["source"] == "integration");
        CHECK(forces["coefficients"]["cl"]["friction"].get<double>() == 0.0);
        CHECK(forces["coefficients"]["cl"]["momentum"].get<double>() == 0.0);
        CHECK(forces["reference"]["dynamicPressure"].get<double>() == doctest::Approx(551.25));
        CHECK(forces["forces"]["lift"].get<double>() == doctest::Approx(total(forces, "cl") * 551.25 * 4.0));
        CHECK(forces["liftToDrag"].get<double>() == doctest::Approx(total(forces, "cl") / total(forces, "cd")));
        CHECK(forces["surface"]["triangles"] == 1478);
        CHECK(forces["surface"]["components"] == 1);
        CHECK(forces["surface"]["orientationReversed"] == false);
        CHECK(forces["notes"].size() == 1);
        CHECK(any_note_contains(forces, "Inviscid (Euler) flow has no viscous stresses"));
    }
    SUBCASE("wing-draft, with its own snapshot") {
        const double expected[9] = {0.297477, -0.013366, 0.000261, -0.002331, -0.021295,
                                    -0.000601, -0.039242, 0.000261, 0.295180};
        const ResultsData data = open_results(wing_run("forces-wing"));
        check_literals(integrate_forces_json(data, data.snapshot), expected);
    }
}

TEST_CASE("[A] reversing every triangle changes nothing but the reported orientation") {
    const json reference = integrate_forces_json(open_results(tiny_run("forces-plain", false, true)), tiny_case());
    const std::string dir = tiny_run("forces-reversed", false, false);
    write_grid(reversed_winding(read_grid(data_path("results/tiny/surface_flow.vtu"))), join_path(dir, "surface_flow.vtu"));
    const json reversed = integrate_forces_json(open_results(dir), tiny_case());
    for (const char* key : kNine) CHECK_MESSAGE(std::fabs(total(reversed, key) - total(reference, key)) <= 1e-9, key);
    CHECK(reversed["surface"]["orientationReversed"] == true);
    CHECK(reversed["surface"]["componentsReversed"] == 1);
    CHECK(reversed["surface"]["enclosedVolume"].get<double>() == doctest::Approx(0.31862).epsilon(1e-4));
}

TEST_CASE("[A] a wall that is not closed cannot be integrated") {
    const std::string dir = tiny_run("forces-open", false, false);
    write_grid(without_cell(read_grid(data_path("results/tiny/surface_flow.vtu")), 0), join_path(dir, "surface_flow.vtu"));
    const ResultsData data = open_results(dir);
    const auto error = error_of([&] { integrate_forces_json(data, tiny_case()); });
    CHECK(error.first == AERO_ERR_UNSUPPORTED);
    CHECK(contains(error.second, "(3 edges"));
    const auto none = error_of([&] { integrate_forces_json(open_results(tiny_run("forces-none", true, false)), tiny_case()); });
    CHECK(none.first == AERO_ERR_NOT_FOUND);
    CHECK(contains(none.second, "surface_flow.vtu"));
}

TEST_CASE("[A] closed box of quadrilaterals with Cp = x") {
    const json forces = box_forces("forces-box", false);
    CHECK(total(forces, "cfx") == doctest::Approx(-1.5).epsilon(1e-6));
    CHECK(std::fabs(total(forces, "cfy")) < 1e-6);
    CHECK(std::fabs(total(forces, "cfz")) < 1e-6);
    CHECK(total(forces, "cd") == doctest::Approx(-1.5).epsilon(1e-6));
    CHECK(std::fabs(total(forces, "cl")) < 1e-6);
    CHECK(forces["surface"]["area"].get<double>() == doctest::Approx(22.0));
    CHECK(forces["surface"]["enclosedVolume"].get<double>() == doctest::Approx(6.0));
    CHECK(forces["surface"]["triangles"] == 12);
    CHECK(forces["reference"]["dynamicPressure"].get<double>() == doctest::Approx(9.0));
}

TEST_CASE("[A] each component is oriented on its own") {
    // Two boxes in one wall: the second, 5 m downstream, wound inward.
    const std::string dir = fresh_dir("forces-two-boxes");
    auto first = quad_box(1.0, 2.0, 3.0);
    auto second = reversed_winding(quad_box(1.0, 2.0, 3.0));
    vtkNew<vtkUnstructuredGrid> wall;
    vtkNew<vtkPoints> points;
    for (vtkIdType p = 0; p < 8; ++p) points->InsertNextPoint(first->GetPoint(p));
    for (vtkIdType p = 0; p < 8; ++p) {
        const double* q = second->GetPoint(p);
        points->InsertNextPoint(q[0] + 5.0, q[1], q[2]);
    }
    wall->SetPoints(points);
    vtkNew<vtkIdList> ids;
    for (vtkIdType c = 0; c < 6; ++c) {
        first->GetCellPoints(c, ids);
        wall->InsertNextCell(VTK_QUAD, ids);
    }
    for (vtkIdType c = 0; c < 6; ++c) {
        second->GetCellPoints(c, ids);
        for (vtkIdType k = 0; k < 4; ++k) ids->SetId(k, ids->GetId(k) + 8);
        wall->InsertNextCell(VTK_QUAD, ids);
    }
    set_su2_arrays(wall, [](const double* p) { return p[0]; }, [](const double*, double* v) { v[0] = 1.0; v[1] = v[2] = 0.0; });
    write_grid(wall, join_path(dir, "surface_flow.vtu"));
    write_snapshot(dir, generated_case());
    const json forces = integrate_forces_json(open_results(dir), generated_case());
    CHECK(forces["surface"]["components"] == 2);
    CHECK(forces["surface"]["componentsReversed"] == 1);
    CHECK(forces["surface"]["orientationReversed"] == true);
    CHECK(forces["surface"]["enclosedVolume"].get<double>() == doctest::Approx(12.0));
    // Each outward box with Cp = x gives cfx = -1.5; an inward second box would cancel the first.
    CHECK(total(forces, "cfx") == doctest::Approx(-3.0).epsilon(1e-9));
    CHECK(std::fabs(total(forces, "cfy")) < 1e-9);
    CHECK(std::fabs(total(forces, "cfz")) < 1e-9);
}

TEST_CASE("[A] friction: Cf times the node's dual area, with its note") {
    // Each box corner's dual area vector is (1.5, 0.75, 0.5) in length 1.75; 8 corners.
    const json forces = box_forces("forces-friction", true);
    CHECK(forces["coefficients"]["cfx"]["friction"].get<double>() == doctest::Approx(0.003 * 8 * 1.75 / 4.0));
    CHECK(forces["coefficients"]["cfy"]["friction"].get<double>() == doctest::Approx(0.007));
    CHECK(forces["coefficients"]["cfz"]["friction"].get<double>() == doctest::Approx(0.0035));
    CHECK(forces["coefficients"]["cfx"]["pressure"].get<double>() == doctest::Approx(-1.5));
    CHECK(total(forces, "cfx") == doctest::Approx(-1.5 + 0.0105));
    // Moment about the origin: (sum of corner positions (4, 8, 12)) x 1.75 Cf / (S L = 4).
    CHECK(forces["coefficients"]["cmx"]["friction"].get<double>() == doctest::Approx(-0.007));
    CHECK(forces["coefficients"]["cmy"]["friction"].get<double>() == doctest::Approx(0.014));
    CHECK(forces["coefficients"]["cmz"]["friction"].get<double>() == doctest::Approx(-0.007));
    CHECK(any_note_contains(forces, "The friction part integrates SU2's skin-friction coefficient"));
}

TEST_CASE("[A] sideslip: drag and side force on the case's wind axes, with the note") {
    Case slipping = tiny_case();
    slipping.flow.betaDeg = 10.0;
    const json straight = integrate_forces_json(open_results(tiny_run("forces-beta0", false, true)), tiny_case());
    const json slip = integrate_forces_json(open_results(tiny_run("forces-beta10", false, true, slipping)), slipping);
    for (const char* key : {"cfx", "cfy", "cfz", "cl", "cmx", "cmy", "cmz"}) {
        CHECK_MESSAGE(total(slip, key) == doctest::Approx(total(straight, key)).epsilon(1e-12), key);
    }
    const FlowState flow = flow_state(slipping);
    const Vec3 cf{total(slip, "cfx"), total(slip, "cfy"), total(slip, "cfz")};
    CHECK(total(slip, "cd") == doctest::Approx(dot(cf, flow.dragDirection)).epsilon(1e-12));
    CHECK(total(slip, "csf") == doctest::Approx(dot(cf, flow.sideDirection)).epsilon(1e-12));
    // Rewritten for D-032 (tilt-as-flow-angle.md section 7): aero_solver_forces_json reports these axes too, so the
    // note now names SU2's own files, from the same predicate (no meshToWind record, alpha and beta both non-zero).
    CHECK(any_note_contains(slip, "The integrated CL, CD and CSF are on the case's wind axes"));
    const double su2Sideslip = rad_to_deg(std::atan2(flow.velocity.y, flow.velocity.x));
    CHECK(std::fabs(su2Sideslip - 10.0) > 0.01);
    CHECK(any_note_contains(slip, "sideslip " + format_fixed(su2Sideslip, 4) + " deg: atan(Vz/Vx), atan(Vy/Vx))"));
    CHECK(!any_note_contains(slip, "in the mesh frame"));
    CHECK(!any_note_contains(straight, "SU2's own"));
}

TEST_CASE("[A] a case that differs from the run's gets a note and the run's values") {
    const ResultsData data = open_results(tiny_run("forces-differs", false, true));
    Case faster = tiny_case(), larger = tiny_case(), longer = tiny_case(), shifted = tiny_case();
    faster.flow.speed = 40.0;
    larger.reference.area = 5.0;
    longer.reference.length = 2.0;
    shifted.reference.momentOrigin.y = 0.1;
    for (const Case& other : {faster, larger, longer, shifted}) {
        const json forces = integrate_forces_json(data, other);
        CHECK(forces["notes"][0].get<std::string>().rfind("The case passed in differs", 0) == 0);
        CHECK(forces["reference"]["dynamicPressure"].get<double>() == doctest::Approx(551.25));
        CHECK(forces["reference"]["area"].get<double>() == doctest::Approx(4.0));
        CHECK(total(forces, "cl") == doctest::Approx(0.389545).epsilon(1e-5));
    }
    Case same = tiny_case();
    same.reference.momentOrigin.x += 1e-12; // within the solver's 1e-9 relative rule
    CHECK(!any_note_contains(integrate_forces_json(data, same), "differs"));
}
