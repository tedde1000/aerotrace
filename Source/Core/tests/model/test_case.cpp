#include <doctest/doctest.h>

#include <cmath>
#include <string>

#include "model/case.hpp"

using namespace aero;

namespace {
bool has_code(const std::vector<Issue>& issues, const char* code, Severity severity) {
    for (const Issue& issue : issues) {
        if (issue.code == code && issue.severity == severity) return true;
    }
    return false;
}
} // namespace

TEST_CASE("default case round-trips through JSON") {
    const json first = case_to_json(default_case());
    const Case back = case_from_json(first);
    CHECK(case_to_json(back).dump() == first.dump());
    CHECK(first["schema"] == 1);
    CHECK(first["solver"]["physics"] == "inviscid");
}

TEST_CASE("missing members take defaults; wrong types name their path") {
    const Case value = case_from_json(parse_json(R"({"flow":{"speed":42}})", "case"));
    CHECK(value.flow.speed == doctest::Approx(42.0));
    CHECK(value.fluid.mode == FluidMode::StandardAtmosphere);
    CHECK(value.domain.downstream == doctest::Approx(10.0));

    try {
        case_from_json(parse_json(R"({"fluid":{"density":"heavy"}})", "case"));
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_CASE);
        CHECK(std::string(e.what()).find("case.fluid.density") != std::string::npos);
    }
    CHECK_THROWS_AS(case_from_json(parse_json(R"({"solver":{"physics":"magic"}})", "case")), Error);
    CHECK_THROWS_AS(case_from_json(parse_json(R"({"schema":7})", "case")), Error);
    CHECK_THROWS_AS(case_from_json(parse_json("[1,2]", "case")), Error);
}

TEST_CASE("freestream at 30 m/s and 5 degrees in sea-level air") {
    Case value = default_case();
    value.flow.speed = 30.0;
    value.flow.alphaDeg = 5.0;
    value.reference.length = 1.0;
    const FlowState state = flow_state(value);

    CHECK(state.velocity.x == doctest::Approx(29.88584).epsilon(1e-6));
    CHECK(state.velocity.y == doctest::Approx(0.0));
    CHECK(state.velocity.z == doctest::Approx(2.614672).epsilon(1e-6));
    CHECK(state.mach == doctest::Approx(30.0 / 340.294).epsilon(1e-5));
    CHECK(state.reynolds == doctest::Approx(1.225 * 30.0 / 1.7894e-5).epsilon(2e-4));
    CHECK(state.dynamicPressure == doctest::Approx(551.25).epsilon(1e-4));

    // Drag, lift and side directions form a right-handed orthonormal set.
    CHECK(norm(state.dragDirection) == doctest::Approx(1.0));
    CHECK(norm(state.liftDirection) == doctest::Approx(1.0));
    CHECK(dot(state.dragDirection, state.liftDirection) == doctest::Approx(0.0));
    const Vec3 side = cross(state.liftDirection, state.dragDirection);
    CHECK(side.y == doctest::Approx(state.sideDirection.y));
    CHECK(state.sideDirection.y == doctest::Approx(1.0));
}

TEST_CASE("sideslip tilts the freestream in the X-Y plane") {
    Case value = default_case();
    value.flow.speed = 10.0;
    value.flow.betaDeg = 10.0;
    const FlowState state = flow_state(value);
    CHECK(state.velocity.y == doctest::Approx(10.0 * std::sin(deg_to_rad(10.0))));
    CHECK(state.velocity.z == doctest::Approx(0.0));
    const Vec3 side = cross(state.liftDirection, state.dragDirection);
    CHECK(side.x == doctest::Approx(state.sideDirection.x));
    CHECK(side.y == doctest::Approx(state.sideDirection.y));
    CHECK(side.z == doctest::Approx(state.sideDirection.z));
}

TEST_CASE("manual fluid properties are used as given") {
    Case value = default_case();
    value.fluid.mode = FluidMode::Manual;
    value.fluid.density = 1000.0;
    value.fluid.dynamicViscosity = 1.0e-3;
    value.fluid.temperature = 293.15;
    value.flow.speed = 2.0;
    value.reference.length = 0.5;
    const FlowState state = flow_state(value);
    CHECK(state.reynolds == doctest::Approx(1.0e6));
    CHECK(state.dynamicPressure == doctest::Approx(2000.0));
}

TEST_CASE("placement is the identity for a model already in wind axes") {
    const Mat4 m = placement_matrix(GeometryPlacement{});
    const Vec3 p = m.transform_point({1.0, 2.0, 3.0});
    CHECK(p.x == doctest::Approx(1.0));
    CHECK(p.y == doctest::Approx(2.0));
    CHECK(p.z == doctest::Approx(3.0));
}

TEST_CASE("placement maps a Y-up, +Z-forward model into wind axes") {
    GeometryPlacement placement;
    placement.forward = "+z";
    placement.up = "+y";
    const Mat4 m = placement_matrix(placement);
    const Vec3 nose = m.transform_vector({0.0, 0.0, 1.0});
    CHECK(nose.x == doctest::Approx(-1.0));  // the nose points into the wind
    const Vec3 up = m.transform_vector({0.0, 1.0, 0.0});
    CHECK(up.z == doctest::Approx(1.0));
    // Proper rotation: handedness is preserved.
    const Vec3 ex = m.transform_vector({1.0, 0.0, 0.0});
    const Vec3 ey = m.transform_vector({0.0, 1.0, 0.0});
    const Vec3 ez = m.transform_vector({0.0, 0.0, 1.0});
    CHECK(dot(cross(ex, ey), ez) == doctest::Approx(1.0));
}

TEST_CASE("placement applies unit scale, rotation and translation in order") {
    GeometryPlacement placement;
    placement.unitScale = 0.001;  // millimetres
    placement.rotationDeg = {0.0, 0.0, 90.0};
    placement.translation = {10.0, 0.0, 0.0};
    const Mat4 m = placement_matrix(placement);
    const Vec3 p = m.transform_point({1000.0, 0.0, 0.0});  // 1 m along X, turned to +Y, shifted
    CHECK(p.x == doctest::Approx(10.0));
    CHECK(p.y == doctest::Approx(1.0));
    CHECK(p.z == doctest::Approx(0.0));

    // X turns first, then Y (the app's help text states this order; m4-closeout.md, section 2).
    GeometryPlacement order;
    order.rotationDeg = {90.0, 90.0, 0.0};
    const Vec3 q = placement_matrix(order).transform_point({0.0, 1.0, 0.0});  // X: to +Z; then Y: to +X
    CHECK(q.x == doctest::Approx(1.0));
    CHECK(q.y == doctest::Approx(0.0).epsilon(1e-12));
    CHECK(q.z == doctest::Approx(0.0).epsilon(1e-12));

    GeometryPlacement bad;
    bad.forward = "+z";
    bad.up = "-z";
    CHECK_THROWS_AS(placement_matrix(bad), Error);
    bad.up = "sideways";
    CHECK_THROWS_AS(placement_matrix(bad), Error);
}

TEST_CASE("the default case is valid") {
    const auto issues = validate_case(default_case());
    CHECK_FALSE(has_errors(issues));
    CHECK(has_code(issues, "inviscid_model", Severity::Info));
    const json report = issues_to_json(issues);
    CHECK(report["ok"] == true);
    CHECK(report["errors"] == 0);
}

TEST_CASE("validation rejects unphysical and unsupported input") {
    Case value = default_case();
    value.flow.speed = -1.0;
    value.solver.time = "transient";
    value.mesh.boundaryLayer.enabled = true;
    value.mesh.farSize = 0.001;
    value.domain.kind = "windTunnel";
    const auto issues = validate_case(value);
    CHECK(has_errors(issues));
    CHECK(has_code(issues, "speed", Severity::Error));
    CHECK(has_code(issues, "time_unsupported", Severity::Error));
    CHECK(has_code(issues, "boundary_layer_unsupported", Severity::Error));
    CHECK(has_code(issues, "mesh_far_size", Severity::Error));
    CHECK(has_code(issues, "domain_kind", Severity::Error));
    CHECK(issues_to_json(issues)["ok"] == false);
}

TEST_CASE("validation flags the limits of the incompressible solver") {
    Case value = default_case();
    value.flow.speed = 120.0;  // Mach 0.35
    CHECK(has_code(validate_case(value), "compressibility", Severity::Warning));
    CHECK_FALSE(has_errors(validate_case(value)));
    value.flow.speed = 250.0;  // Mach 0.73
    CHECK(has_code(validate_case(value), "mach_too_high", Severity::Error));
}

TEST_CASE("viscous models without prism layers carry an honesty warning") {
    Case value = default_case();
    value.solver.physics = Physics::RansSA;
    auto issues = validate_case(value);
    CHECK_FALSE(has_errors(issues));
    CHECK(has_code(issues, "boundary_layer_unresolved", Severity::Warning));

    value.solver.physics = Physics::Laminar;  // Re ~ 2e6 with the default reference length
    issues = validate_case(value);
    CHECK(has_code(issues, "laminar_at_high_reynolds", Severity::Warning));
}

TEST_CASE("mesh presets resolve to explicit numbers; custom keeps the user's") {
    Case value = default_case();
    value.mesh.preset = MeshPreset::High;
    value.mesh.surfaceSize = 123.0;  // overwritten by the preset
    value.mesh.wake.enabled = false; // stays the user's choice
    resolve_presets(value);
    CHECK(value.mesh.surfaceSize == doctest::Approx(mesh_preset(MeshPreset::High).surfaceSize));
    CHECK(value.mesh.wake.enabled == false);
    CHECK(mesh_preset(MeshPreset::High).surfaceSize < mesh_preset(MeshPreset::Balanced).surfaceSize);
    CHECK(mesh_preset(MeshPreset::Balanced).surfaceSize < mesh_preset(MeshPreset::Draft).surfaceSize);

    value.mesh.preset = MeshPreset::Custom;
    value.mesh.surfaceSize = 0.033;
    resolve_presets(value);
    CHECK(value.mesh.surfaceSize == doctest::Approx(0.033));
}

TEST_CASE("capabilities list only what is supported") {
    const json caps = capabilities_json();
    CHECK(caps["timeModes"].size() == 1);
    CHECK(caps["boundaryLayers"] == false);
    CHECK(caps["physics"].size() == 4);
    CHECK(caps["meshPresets"].size() == 3);
}
