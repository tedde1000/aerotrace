#include <doctest/doctest.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <set>
#include <string>
#include <tuple>
#include <utility>

#include "domain/domain.hpp"

using namespace aero;

namespace {

// The tracer wing of Validation/tracer/wing_domain.geo: chord 1 along x from 0,
// span 4 centred on y = 0, NACA 0012 so 0.12 thick. Its areas are inputs here
// (they come from the geometry module): planform chord x span, frontal 0.12 x span.
const double kWing[6] = {0.0, 1.0, -2.0, 2.0, -0.06, 0.06};
constexpr double kWingPlanform = 4.0;
constexpr double kWingFrontal = 0.48;

struct Failure {
    aero_status code = AERO_OK;
    std::string message;
};

template <class Body>
Failure failure_of(Body&& body) {
    try {
        body();
    } catch (const Error& e) {
        return {e.code(), e.what()};
    }
    return {};
}

bool contains(const std::string& text, const std::string& part) { return text.find(part) != std::string::npos; }

void check_vec(const Vec3& v, double x, double y, double z) {
    CHECK(v.x == doctest::Approx(x));
    CHECK(v.y == doctest::Approx(y));
    CHECK(v.z == doctest::Approx(z));
}

} // namespace

TEST_CASE("domain box and reference values for the tracer wing with the default distances") {
    const DomainInfo d = compute_domain(kWing, kWingFrontal, kWingPlanform, default_case());
    check_vec(d.bodyMin, 0.0, -2.0, -0.06);
    check_vec(d.bodyMax, 1.0, 2.0, 0.06);
    CHECK(d.largestExtent == doctest::Approx(4.0));  // the span
    // Defaults 5 / 10 / 5 / 5 times D = 4.
    check_vec(d.boxMin, -20.0, -22.0, -20.06);
    check_vec(d.boxMax, 41.0, 22.0, 20.06);
    check_vec(d.box_size(), 61.0, 44.0, 40.12);
    // Auto reference: x extent, planform area, quarter chord.
    CHECK(d.reference.mode == ReferenceMode::Auto);
    CHECK(d.reference.length == doctest::Approx(1.0));
    CHECK(d.reference.area == doctest::Approx(4.0));
    CHECK(d.reference.areaKind == "planform");
    check_vec(d.reference.momentOrigin, 0.25, 0.0, 0.0);
    CHECK(d.frontalArea == doctest::Approx(0.48));
    CHECK(d.planformArea == doctest::Approx(4.0));
    CHECK(d.blockage == doctest::Approx(0.48 / (44.0 * 40.12)));
    CHECK(d.blockage == doctest::Approx(2.719115e-4).epsilon(1e-6));
}

TEST_CASE("custom distances reproduce the tested recipe's box") {
    // wing_domain.geo: 10 chords upstream, 20 downstream, 10 to the side and above/below.
    // With D = 4 chords that is 2.5 / 5 / 2.5 / 2.5. The recipe measured z from the
    // chord line, this rule from the body's surface: z differs by the half-thickness 0.06.
    Case value = default_case();
    value.domain.upstream = 2.5;
    value.domain.downstream = 5.0;
    value.domain.lateral = 2.5;
    value.domain.vertical = 2.5;
    const DomainInfo d = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    check_vec(d.boxMin, -10.0, -12.0, -10.06);
    check_vec(d.boxMax, 21.0, 12.0, 10.06);
    CHECK(d.blockage == doctest::Approx(0.48 / (24.0 * 20.12)));
}

TEST_CASE("each distance moves only its own faces of the box") {
    Case value = default_case();
    value.domain.upstream = 1.0;
    value.domain.downstream = 2.0;
    value.domain.lateral = 3.0;
    value.domain.vertical = 4.0;
    const double body[6] = {2.0, 5.0, -1.0, 0.5, 0.2, 0.8};  // extents 3, 1.5, 0.6: D = 3
    const DomainInfo d = compute_domain(body, 0.7, 2.1, value);
    CHECK(d.largestExtent == doctest::Approx(3.0));
    check_vec(d.boxMin, 2.0 - 3.0, -1.0 - 9.0, 0.2 - 12.0);
    check_vec(d.boxMax, 5.0 + 6.0, 0.5 + 9.0, 0.8 + 12.0);
    // Auto reference from the x extent; moment origin at a quarter of it, centred in y and z.
    CHECK(d.reference.length == doctest::Approx(3.0));
    CHECK(d.reference.area == doctest::Approx(2.1));
    check_vec(d.reference.momentOrigin, 2.75, -0.25, 0.5);
}

TEST_CASE("frontal reference area in auto mode") {
    Case value = default_case();
    value.reference.areaKind = "frontal";
    const DomainInfo d = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    CHECK(d.reference.area == doctest::Approx(0.48));
    CHECK(d.reference.areaKind == "frontal");
    CHECK(d.reference.length == doctest::Approx(1.0));
}

TEST_CASE("manual reference mode keeps the case's values") {
    Case value = default_case();
    value.reference.mode = ReferenceMode::Manual;
    value.reference.length = 0.5;
    value.reference.area = 2.0;
    value.reference.areaKind = "frontal";
    value.reference.momentOrigin = {1.0, 2.0, 3.0};
    const DomainInfo d = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    CHECK(d.reference.mode == ReferenceMode::Manual);
    CHECK(d.reference.length == 0.5);
    CHECK(d.reference.area == 2.0);
    CHECK(d.reference.areaKind == "frontal");
    check_vec(d.reference.momentOrigin, 1.0, 2.0, 3.0);
    // The box and the areas do not depend on the reference mode.
    check_vec(d.boxMin, -20.0, -22.0, -20.06);
    CHECK(d.frontalArea == doctest::Approx(0.48));
    CHECK(d.planformArea == doctest::Approx(4.0));

    // A body without x extent needs manual reference values but still has a domain.
    const double plate[6] = {1.0, 1.0, -2.0, 2.0, -1.0, 1.0};
    const DomainInfo p = compute_domain(plate, 8.0, 0.0, value);
    CHECK(p.largestExtent == doctest::Approx(4.0));
    check_vec(p.boxMin, 1.0 - 20.0, -2.0 - 20.0, -1.0 - 20.0);
    CHECK(p.reference.length == 0.5);
}

TEST_CASE("blockage is the frontal area over the box cross-section") {
    const double cube[6] = {0.0, 1.0, 0.0, 1.0, 0.0, 1.0};
    Case value = default_case();
    value.domain.lateral = 1.0;   // y: -1 .. 2, size 3
    value.domain.vertical = 2.0;  // z: -2 .. 3, size 5
    const DomainInfo d = compute_domain(cube, 1.0, 1.0, value);
    CHECK(d.blockage == doctest::Approx(1.0 / 15.0));
    // Upstream and downstream distances do not change it.
    value.domain.upstream = 50.0;
    value.domain.downstream = 50.0;
    CHECK(compute_domain(cube, 1.0, 1.0, value).blockage == doctest::Approx(1.0 / 15.0));
}

TEST_CASE("bodies the domain cannot be built around") {
    const Case value = default_case();
    const double point[6] = {1.0, 1.0, 2.0, 2.0, 3.0, 3.0};
    Failure f = failure_of([&] { compute_domain(point, 0.0, 0.0, value); });
    CHECK(f.code == AERO_ERR_GEOMETRY);
    CHECK(contains(f.message, "zero extent"));

    const double nan = std::numeric_limits<double>::quiet_NaN();
    const double withNan[6] = {0.0, 1.0, -2.0, nan, -0.06, 0.06};
    CHECK(failure_of([&] { compute_domain(withNan, 0.48, 4.0, value); }).code == AERO_ERR_GEOMETRY);
    const double inf = std::numeric_limits<double>::infinity();
    const double empty[6] = {inf, -inf, inf, -inf, inf, -inf};  // bounds of an empty point set
    CHECK(failure_of([&] { compute_domain(empty, 0.0, 0.0, value); }).code == AERO_ERR_GEOMETRY);

    const double inverted[6] = {1.0, 0.0, -2.0, 2.0, -0.06, 0.06};
    f = failure_of([&] { compute_domain(inverted, 0.48, 4.0, value); });
    CHECK(f.code == AERO_ERR_GEOMETRY);
    CHECK(contains(f.message, "inverted"));

    // Auto reference values need an x extent and the chosen area.
    const double plate[6] = {1.0, 1.0, -2.0, 2.0, -1.0, 1.0};
    f = failure_of([&] { compute_domain(plate, 8.0, 0.0, value); });
    CHECK(f.code == AERO_ERR_GEOMETRY);
    CHECK(contains(f.message, "reference length"));
    f = failure_of([&] { compute_domain(kWing, 0.48, 0.0, value); });
    CHECK(f.code == AERO_ERR_GEOMETRY);
    CHECK(contains(f.message, "planform area is zero"));

    CHECK(failure_of([&] { compute_domain(kWing, -0.48, 4.0, value); }).code == AERO_ERR_GEOMETRY);
    CHECK(failure_of([&] { compute_domain(kWing, 0.48, nan, value); }).code == AERO_ERR_GEOMETRY);

    // A box that overflows to infinity.
    const double huge[6] = {-1e308, 1e308, 0.0, 1.0, 0.0, 1.0};
    f = failure_of([&] { compute_domain(huge, 1.0, 1.0, value); });
    CHECK(f.code == AERO_ERR_GEOMETRY);
    CHECK(contains(f.message, "too large"));

    CHECK(failure_of([&] { compute_domain(nullptr, 1.0, 1.0, value); }).code == AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("case values the domain cannot use") {
    Case value = default_case();
    value.domain.downstream = 0.0;
    Failure f = failure_of([&] { compute_domain(kWing, 0.48, 4.0, value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.domain.downstream"));

    value = default_case();
    value.domain.vertical = std::numeric_limits<double>::quiet_NaN();
    f = failure_of([&] { compute_domain(kWing, 0.48, 4.0, value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.domain.vertical"));

    value = default_case();
    value.reference.mode = ReferenceMode::Manual;
    value.reference.area = 0.0;
    f = failure_of([&] { compute_domain(kWing, 0.48, 4.0, value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.reference.area"));

    value = default_case();
    value.reference.areaKind = "wetted";
    f = failure_of([&] { compute_domain(kWing, 0.48, 4.0, value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.reference.areaKind"));
}

TEST_CASE("domain JSON has the documented layout") {
    const json j = domain_to_json(compute_domain(kWing, kWingFrontal, kWingPlanform, default_case()));
    REQUIRE(j.is_object());
    std::string keys;
    for (const auto& item : j.items()) keys += item.key() + ",";
    CHECK(keys == "body,box,reference,frontalArea,planformArea,blockage,");

    keys.clear();
    for (const auto& item : j["body"].items()) keys += item.key() + ",";
    CHECK(keys == "min,max,size,largestExtent,");
    keys.clear();
    for (const auto& item : j["box"].items()) keys += item.key() + ",";
    CHECK(keys == "min,max,size,");
    keys.clear();
    for (const auto& item : j["reference"].items()) keys += item.key() + ",";
    CHECK(keys == "length,area,areaKind,momentOrigin,momentOriginModel,");  // D-032

    CHECK(j["body"]["min"].size() == 3);
    CHECK(j["body"]["max"][1].get<double>() == doctest::Approx(2.0));
    CHECK(j["body"]["largestExtent"].get<double>() == doctest::Approx(4.0));
    CHECK(j["box"]["min"][0].get<double>() == doctest::Approx(-20.0));
    CHECK(j["box"]["max"][2].get<double>() == doctest::Approx(20.06));
    CHECK(j["box"]["size"][0].get<double>() == doctest::Approx(61.0));
    CHECK(j["reference"]["length"].get<double>() == doctest::Approx(1.0));
    CHECK(j["reference"]["area"].get<double>() == doctest::Approx(4.0));
    CHECK(j["reference"]["areaKind"] == "planform");
    CHECK(j["reference"]["momentOrigin"][0].get<double>() == doctest::Approx(0.25));
    CHECK(j["frontalArea"].get<double>() == doctest::Approx(0.48));
    CHECK(j["planformArea"].get<double>() == doctest::Approx(4.0));
    CHECK(j["blockage"].get<double>() == doctest::Approx(0.48 / (44.0 * 40.12)));
}

TEST_CASE("box edge render mesh") {
    const DomainInfo d = compute_domain(kWing, kWingFrontal, kWingPlanform, default_case());
    const RenderMesh mesh = domain_box_render_mesh(d);
    CHECK(mesh.primitive == AERO_PRIMITIVE_LINES);
    CHECK(mesh.vertex_count() == 8);
    CHECK(mesh.indices.size() == 24);
    CHECK(mesh.normals.empty());
    CHECK(mesh.fields.empty());
    // Bounds equal the box (positions are floats).
    const double box[6] = {-20.0, 41.0, -22.0, 22.0, -20.06, 20.06};
    for (int i = 0; i < 6; ++i) CHECK(mesh.bounds[i] == doctest::Approx(box[i]).epsilon(1e-6));

    // Every vertex is a distinct corner; the 12 segments are distinct, each runs along one
    // axis over the full box size, 4 per axis, and every corner ends 3 of them.
    std::set<std::pair<std::uint32_t, std::uint32_t>> segments;
    int perAxis[3] = {0, 0, 0};
    int perVertex[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    const double size[3] = {61.0, 44.0, 40.12};
    for (std::size_t s = 0; s < 12; ++s) {
        const std::uint32_t a = mesh.indices[2 * s];
        const std::uint32_t b = mesh.indices[2 * s + 1];
        REQUIRE(a < 8);
        REQUIRE(b < 8);
        segments.insert({std::min(a, b), std::max(a, b)});
        ++perVertex[a];
        ++perVertex[b];
        int changed = 0;
        int axis = -1;
        for (int k = 0; k < 3; ++k) {
            const double delta = std::fabs(double(mesh.positions[3 * a + k]) - double(mesh.positions[3 * b + k]));
            if (delta > 0.0) {
                ++changed;
                axis = k;
                CHECK(delta == doctest::Approx(size[k]).epsilon(1e-6));
            }
        }
        CHECK(changed == 1);
        if (axis >= 0) ++perAxis[axis];
    }
    CHECK(segments.size() == 12);
    for (int k = 0; k < 3; ++k) CHECK(perAxis[k] == 4);
    for (int v = 0; v < 8; ++v) CHECK(perVertex[v] == 3);
    std::set<std::tuple<float, float, float>> corners;
    for (std::size_t v = 0; v < 8; ++v) {
        corners.insert({mesh.positions[3 * v], mesh.positions[3 * v + 1], mesh.positions[3 * v + 2]});
    }
    CHECK(corners.size() == 8);
}

TEST_CASE("D-032: the domain stays in the model frame; the moment origin hosts copy is turned by W") {
    Case value = default_case();  // auto reference values
    const DomainInfo plain = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    CHECK_FALSE(plain.rotated);
    CHECK(plain.momentOriginModel.x == plain.reference.momentOrigin.x);
    CHECK(plain.momentOriginModel.y == plain.reference.momentOrigin.y);
    CHECK(plain.momentOriginModel.z == plain.reference.momentOrigin.z);
    CHECK_FALSE(domain_to_json(plain).contains("meshToWind"));

    value.geometry.rotationDeg = {0.0, 10.0, 0.0};
    value.geometry.translation = {1.0, 0.0, 0.5};
    const DomainInfo tilted = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    CHECK(tilted.rotated);
    // Body, box and reference sizes do not depend on the attitude.
    CHECK(tilted.boxMin.x == plain.boxMin.x);
    CHECK(tilted.boxMax.z == plain.boxMax.z);
    CHECK(tilted.reference.length == plain.reference.length);
    CHECK(tilted.reference.area == plain.reference.area);
    // p_m = (0.25, 0, 0); wind axes R(p_m - t) + t with R = Ry(10 deg), written out by hand.
    const double c = std::cos(10.0 * 3.14159265358979323846 / 180.0), s = std::sin(10.0 * 3.14159265358979323846 / 180.0);
    CHECK(tilted.momentOriginModel.x == 0.25);
    CHECK(tilted.reference.momentOrigin.x == doctest::Approx(c * -0.75 + s * -0.5 + 1.0).epsilon(1e-14));
    CHECK(tilted.reference.momentOrigin.y == doctest::Approx(0.0));
    CHECK(tilted.reference.momentOrigin.z == doctest::Approx(-s * -0.75 + c * -0.5 + 0.5).epsilon(1e-14));
    const json j = domain_to_json(tilted);
    std::string keys;
    for (const auto& item : j.items()) keys += item.key() + ",";
    CHECK(keys == "body,box,reference,frontalArea,planformArea,blockage,meshToWind,");
    CHECK(j["reference"]["momentOriginModel"][0].get<double>() == 0.25);
    CHECK(j["meshToWind"]["rotationDeg"][1].get<double>() == 10.0);
    CHECK(j["meshToWind"]["about"][2].get<double>() == 0.5);
    CHECK(j["meshToWind"]["matrix"].size() == 16);
    CHECK(j["meshToWind"]["matrix"][0].get<double>() == doctest::Approx(c).epsilon(1e-15));
    CHECK(j["meshToWind"]["matrix"][8].get<double>() == doctest::Approx(s).epsilon(1e-15));  // element (0, 2)

    // Manual mode: the case's origin (wind axes) is kept; the model frame gets R^T(m - t) + t.
    value.reference.mode = ReferenceMode::Manual;
    value.reference.length = 1.0;
    value.reference.area = 4.0;
    value.reference.momentOrigin = {0.3, 0.1, 0.2};
    const DomainInfo manual = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    CHECK(manual.reference.momentOrigin.x == 0.3);
    CHECK(manual.momentOriginModel.x == doctest::Approx(c * -0.7 - s * -0.3 + 1.0).epsilon(1e-14));
    CHECK(manual.momentOriginModel.y == doctest::Approx(0.1).epsilon(1e-14));
    CHECK(manual.momentOriginModel.z == doctest::Approx(s * -0.7 + c * -0.3 + 0.5).epsilon(1e-14));
}

TEST_CASE("D-032: the box render mesh is drawn in wind axes, mapped by W") {
    Case value = default_case();
    value.geometry.rotationDeg = {0.0, 10.0, 0.0};
    value.geometry.translation = {1.0, 0.0, 0.5};
    const DomainInfo tilted = compute_domain(kWing, kWingFrontal, kWingPlanform, value);
    const RenderMesh box = domain_box_render_mesh(tilted);
    REQUIRE(box.vertex_count() == 8);
    // Corner 0 is the box minimum; R(p - t) + t with R = Ry(10 deg), written out by hand.
    const double c = std::cos(10.0 * 3.14159265358979323846 / 180.0), s = std::sin(10.0 * 3.14159265358979323846 / 180.0);
    const Vec3 lo = tilted.boxMin;
    const Vec3 q{lo.x - 1.0, lo.y, lo.z - 0.5};
    CHECK(box.positions[0] == doctest::Approx(c * q.x + s * q.z + 1.0).epsilon(1e-6));
    CHECK(box.positions[1] == doctest::Approx(lo.y).epsilon(1e-6));
    CHECK(box.positions[2] == doctest::Approx(-s * q.x + c * q.z + 0.5).epsilon(1e-6));
    // Without a rotation the corners are the box's own.
    const RenderMesh plain = domain_box_render_mesh(compute_domain(kWing, kWingFrontal, kWingPlanform, default_case()));
    CHECK(plain.positions[0] == static_cast<float>(compute_domain(kWing, kWingFrontal, kWingPlanform, default_case()).boxMin.x));
}
