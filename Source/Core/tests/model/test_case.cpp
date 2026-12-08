#include <doctest/doctest.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <random>
#include <string>
#include <utility>
#include <vector>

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

// ------------------------------------------------ D-032: the model frame
// Expected values come from hand-written sines and cosines and a general matrix
// inverse, never from the core's own matrices (tilt-as-flow-angle.md section 12).

namespace {

bool bit_equal(const Mat4& a, const Mat4& b) { return std::memcmp(a.m.data(), b.m.data(), sizeof(a.m)) == 0; }

bool bit_equal(const Vec3& a, const Vec3& b) {
    return std::memcmp(&a.x, &b.x, sizeof(double)) == 0 && std::memcmp(&a.y, &b.y, sizeof(double)) == 0 &&
           std::memcmp(&a.z, &b.z, sizeof(double)) == 0;
}

double max_difference(const Mat4& a, const Mat4& b) {
    double largest = 0.0;
    for (std::size_t i = 0; i < 16; ++i) largest = std::max(largest, std::fabs(a.m[i] - b.m[i]));
    return largest;
}

/// Gauss-Jordan with partial pivoting: the oracle M^-1 for W = P·M^-1.
Mat4 general_inverse(const Mat4& matrix) {
    double a[4][8];
    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) {
            a[r][c] = matrix.at(r, c);
            a[r][c + 4] = r == c ? 1.0 : 0.0;
        }
    }
    for (int col = 0; col < 4; ++col) {
        int pivot = col;
        for (int r = col + 1; r < 4; ++r) {
            if (std::fabs(a[r][col]) > std::fabs(a[pivot][col])) pivot = r;
        }
        for (int c = 0; c < 8; ++c) std::swap(a[col][c], a[pivot][c]);
        const double p = a[col][col];
        for (int c = 0; c < 8; ++c) a[col][c] /= p;
        for (int r = 0; r < 4; ++r) {
            if (r == col) continue;
            const double f = a[r][col];
            for (int c = 0; c < 8; ++c) a[r][c] -= f * a[col][c];
        }
    }
    Mat4 inverse;
    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) inverse.at(r, c) = a[r][c + 4];
    }
    return inverse;
}

Case attitude_case(double alphaDeg, double betaDeg, Vec3 rotationDeg) {
    Case value = default_case();
    value.flow.alphaDeg = alphaDeg;
    value.flow.betaDeg = betaDeg;
    value.geometry.rotationDeg = rotationDeg;
    return value;
}

const Issue* find_issue(const std::vector<Issue>& issues, const char* code) {
    for (const Issue& issue : issues) {
        if (issue.code == code) return &issue;
    }
    return nullptr;
}

constexpr double kDeg = 3.14159265358979323846 / 180.0;

} // namespace

TEST_CASE("D-032: without a rotation the model frame is the wind frame, bit for bit") {
    const char* const axes[][2] = {{"-x", "+z"}, {"+y", "+z"}, {"-z", "+y"}, {"+x", "-y"}};
    for (const auto& axis : axes) {
        GeometryPlacement p;
        p.forward = axis[0];
        p.up = axis[1];
        p.unitScale = 0.001;
        p.scale = 1.7;
        p.translation = {-0.0, 0.3, -2.5};
        for (const Vec3 rotation : {Vec3{0.0, 0.0, 0.0}, Vec3{-0.0, 0.0, -0.0}}) {
            p.rotationDeg = rotation;
            CHECK_FALSE(has_rotation(p));
            CHECK(bit_equal(model_matrix(p), placement_matrix(p)));
            CHECK(bit_equal(mesh_to_wind_matrix(p), Mat4::identity()));
            CHECK(bit_equal(wind_to_mesh_matrix(p), Mat4::identity()));
        }
    }
    const Case value = attitude_case(7.5, -3.25, {0.0, -0.0, 0.0});
    const MeshFlow seen = mesh_flow(value);
    CHECK(bit_equal(seen.direction, flow_state(value).dragDirection));
    CHECK(seen.alphaDeg == 7.5);
    CHECK(seen.betaDeg == -3.25);
    CHECK(has_rotation(attitude_case(0, 0, {0, 0, 1e-300}).geometry));
}

TEST_CASE("D-032: W = T·R·T^-1 equals P·M^-1 for random placements, and W^-1 undoes it") {
    std::mt19937 random(20261208);
    std::uniform_real_distribution<double> angle(-180.0, 180.0), offset(-5.0, 5.0), scale(0.5, 2.0);
    const char* const axes[][2] = {{"-x", "+z"}, {"+x", "+y"}, {"-y", "-z"}, {"+z", "-x"}};
    for (int i = 0; i < 200; ++i) {
        GeometryPlacement p;
        p.forward = axes[i % 4][0];
        p.up = axes[i % 4][1];
        p.unitScale = i % 2 == 0 ? 1.0 : 0.001;
        p.scale = scale(random);
        p.rotationDeg = {angle(random), angle(random), angle(random)};
        p.translation = {offset(random), offset(random), offset(random)};
        const Mat4 w = mesh_to_wind_matrix(p);
        CHECK(max_difference(w, placement_matrix(p) * general_inverse(model_matrix(p))) < 1e-12);
        CHECK(max_difference(wind_to_mesh_matrix(p) * w, Mat4::identity()) < 1e-12);
        CHECK(w.at(3, 0) == 0.0);
        CHECK(w.at(3, 3) == 1.0);
    }
}

TEST_CASE("D-032: the signs: pitch adds to alpha, yaw subtracts from beta, roll mixes lift and side") {
    // Pure pitch takes the angle path: exactly alpha + theta, and drag_direction of it bit for bit.
    MeshFlow seen = mesh_flow(attitude_case(2.5, 0.0, {0.0, 2.5, 0.0}));
    CHECK(seen.alphaDeg == 5.0);
    CHECK(seen.betaDeg == 0.0);
    CHECK(bit_equal(seen.direction, flow_state(attitude_case(5.0, 0.0, {})).dragDirection));

    // A positive rotation about Y lifts the nose (at model -X).
    GeometryPlacement pitched;
    pitched.rotationDeg = {0.0, 10.0, 0.0};
    const Vec3 nose = mesh_to_wind_matrix(pitched).transform_point({-1.0, 0.0, 0.0});
    CHECK(nose.x == doctest::Approx(-std::cos(10 * kDeg)).epsilon(1e-14));
    CHECK(nose.z == doctest::Approx(std::sin(10 * kDeg)).epsilon(1e-14));

    // Yaw psi: beta_m = beta - psi; d_m = (cos psi, -sin psi, 0) at zero angles.
    seen = mesh_flow(attitude_case(0.0, 0.0, {0.0, 0.0, 10.0}));
    CHECK(seen.betaDeg == doctest::Approx(-10.0).epsilon(1e-13));
    CHECK(seen.alphaDeg == 0.0);
    CHECK(seen.direction.x == doctest::Approx(std::cos(10 * kDeg)).epsilon(1e-15));
    CHECK(seen.direction.y == doctest::Approx(-std::sin(10 * kDeg)).epsilon(1e-15));

    // Roll 90 deg turns an angle of attack into sideslip: d = (cos a, 0, sin a) -> d_m = (cos a, sin a, 0).
    seen = mesh_flow(attitude_case(10.0, 0.0, {90.0, 0.0, 0.0}));
    CHECK(std::fabs(seen.alphaDeg) < 1e-12);
    CHECK(seen.betaDeg == doctest::Approx(10.0).epsilon(1e-13));
    CHECK(seen.direction.y == doctest::Approx(std::sin(10 * kDeg)).epsilon(1e-15));

    // A general attitude at zero angles: d_m = R^T e_x, the first row of Rz(30)·Ry(20)·Rx(10).
    const double cz = std::cos(30 * kDeg), sz = std::sin(30 * kDeg), cy = std::cos(20 * kDeg),
                 sy = std::sin(20 * kDeg), cx = std::cos(10 * kDeg), sx = std::sin(10 * kDeg);
    seen = mesh_flow(attitude_case(0.0, 0.0, {10.0, 20.0, 30.0}));
    CHECK(seen.direction.x == doctest::Approx(cz * cy).epsilon(1e-14));
    CHECK(seen.direction.y == doctest::Approx(cz * sy * sx - sz * cx).epsilon(1e-14));
    CHECK(seen.direction.z == doctest::Approx(cz * sy * cx + sz * sx).epsilon(1e-14));
    CHECK(seen.alphaDeg == doctest::Approx(std::atan2(cz * sy * cx + sz * sx, cz * cy) / kDeg).epsilon(1e-13));
    CHECK(seen.betaDeg == doctest::Approx(std::asin(cz * sy * sx - sz * cx) / kDeg).epsilon(1e-13));
}

TEST_CASE("D-032: validate_case checks the flow the mesh sees") {
    // flow_from_behind: a nominal 90 deg passes, also from a matrix product a sliver below 0.
    Case value = attitude_case(0.0, 0.0, {0.0, 90.0, 0.0});
    CHECK(find_issue(validate_case(value), "flow_from_behind") == nullptr);
    value.geometry.rotationDeg = {0.0, 0.0, 270.0};
    CHECK(mesh_flow(value).direction.x < 0.0);
    CHECK(mesh_flow(value).alphaDeg == 0.0);  // not 180: the tolerated sliver is read as 0
    std::vector<Issue> issues = validate_case(value);
    CHECK(find_issue(issues, "flow_from_behind") == nullptr);
    CHECK(find_issue(issues, "alpha_high") == nullptr);
    CHECK(has_code(issues, "flow_leaves_side", Severity::Warning));
    CHECK(has_code(issues, "rotation_is_attitude", Severity::Info));
    value.geometry.rotationDeg = {0.0, 90.001, 0.0};
    issues = validate_case(value);
    REQUIRE(find_issue(issues, "flow_from_behind") != nullptr);
    CHECK(find_issue(issues, "flow_from_behind")->severity == Severity::Error);
    CHECK(find_issue(issues, "flow_from_behind")->path == "case.geometry.rotationDeg");

    // flow_leaves_side at zero rotation: atan(min(5, 5) / 10) = 26.565 deg with the default box.
    value = attitude_case(26.5, 0.0, {});
    CHECK(find_issue(validate_case(value), "flow_leaves_side") == nullptr);
    value.flow.alphaDeg = 26.6;
    issues = validate_case(value);
    REQUIRE(find_issue(issues, "flow_leaves_side") != nullptr);
    CHECK(find_issue(issues, "flow_leaves_side")->path == "case.flow");
    value.domain.lateral = 10.0;
    value.domain.vertical = 10.0;  // 45 deg
    CHECK(find_issue(validate_case(value), "flow_leaves_side") == nullptr);
    value.domain.lateral = -1.0;  // an invalid box: the error alone
    issues = validate_case(value);
    CHECK(has_code(issues, "domain_distance", Severity::Error));
    CHECK(find_issue(issues, "flow_leaves_side") == nullptr);

    // alpha_high on alpha_m when rotated; on the case's alpha without a rotation, as before.
    value = attitude_case(0.0, 0.0, {0.0, 20.0, 0.0});
    issues = validate_case(value);
    REQUIRE(find_issue(issues, "alpha_high") != nullptr);
    CHECK(find_issue(issues, "alpha_high")->path == "case.geometry.rotationDeg");
    value = attitude_case(20.0, 0.0, {0.0, -20.0, 0.0});  // the flow along the model's axis
    CHECK(find_issue(validate_case(value), "alpha_high") == nullptr);
    value = attitude_case(20.0, 0.0, {});
    issues = validate_case(value);
    REQUIRE(find_issue(issues, "alpha_high") != nullptr);
    CHECK(find_issue(issues, "alpha_high")->path == "case.flow.alphaDeg");

    // Zero rotation, out-of-range angles: the range error alone, no second error.
    value = attitude_case(120.0, 0.0, {});
    issues = validate_case(value);
    CHECK(has_code(issues, "alpha_range", Severity::Error));
    CHECK(find_issue(issues, "flow_from_behind") == nullptr);
    CHECK(find_issue(issues, "flow_leaves_side") == nullptr);

    // rotation_is_attitude above 45 deg only.
    value = attitude_case(0.0, 0.0, {0.0, 0.0, 45.0});
    CHECK(find_issue(validate_case(value), "rotation_is_attitude") == nullptr);
    value.geometry.rotationDeg = {-45.5, 0.0, 0.0};
    CHECK(has_code(validate_case(value), "rotation_is_attitude", Severity::Info));
}

TEST_CASE("D-032: pure pitch wraps alpha + theta exactly into [-180, 180], as the atan2 path reads it") {
    MeshFlow seen = mesh_flow(attitude_case(0.0, 0.0, {0.0, 355.0, 0.0}));
    CHECK(seen.alphaDeg == -5.0);
    CHECK(find_issue(validate_case(attitude_case(0.0, 0.0, {0.0, 355.0, 0.0})), "alpha_high") == nullptr);
    seen = mesh_flow(attitude_case(5.0, 0.0, {0.0, 360.0, 0.0}));
    CHECK(seen.alphaDeg == 5.0);
    CHECK(bit_equal(seen.direction, drag_direction(5.0, 0.0)));
    // The same attitude through the general path (a roll too small to matter) agrees.
    const MeshFlow general = mesh_flow(attitude_case(0.0, 0.0, {1e-9, 355.0, 0.0}));
    CHECK(general.alphaDeg == doctest::Approx(-5.0).epsilon(1e-9));
}

