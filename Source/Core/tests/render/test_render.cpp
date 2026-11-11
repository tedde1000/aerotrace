#include <doctest/doctest.h>

#include <cmath>
#include <limits>
#include <utility>

#include "common/error.hpp"
#include "render/render_mesh.hpp"

using namespace aero;

namespace {
// Two triangles forming the unit square in the plane z = 1.
RenderMesh unit_square() {
    RenderMesh mesh;
    mesh.positions = {0, 0, 1, 1, 0, 1, 1, 1, 1, 0, 1, 1};
    mesh.normals = {0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1};
    mesh.indices = {0, 1, 2, 0, 2, 3};
    return mesh;
}
} // namespace

TEST_CASE("finalize computes bounds and field ranges ignore non-finite values") {
    RenderMesh mesh = unit_square();
    mesh.add_field("pressure", {1.0f, std::numeric_limits<float>::quiet_NaN(), -3.0f, 2.0f});
    mesh.finalize();
    CHECK(mesh.bounds[0] == doctest::Approx(0.0));
    CHECK(mesh.bounds[1] == doctest::Approx(1.0));
    CHECK(mesh.bounds[4] == doctest::Approx(1.0));
    CHECK(mesh.bounds[5] == doctest::Approx(1.0));
    const RenderField* field = mesh.find_field("pressure");
    REQUIRE(field != nullptr);
    CHECK(field->minimum == doctest::Approx(-3.0));
    CHECK(field->maximum == doctest::Approx(2.0));
    CHECK(mesh.find_field("missing") == nullptr);
}

TEST_CASE("inconsistent meshes are rejected") {
    RenderMesh mesh = unit_square();
    CHECK_THROWS_AS(mesh.add_field("short", {1.0f}), Error);
    mesh.add_field("a", {0, 0, 0, 0});
    CHECK_THROWS_AS(mesh.add_field("a", {0, 0, 0, 0}), Error);
    mesh.indices.push_back(9);
    CHECK_THROWS_AS(mesh.finalize(), Error);
}

TEST_CASE("raycast returns the nearest hit with barycentric weights") {
    RenderMesh mesh = unit_square();
    // A second, farther square at z = 3.
    for (int i = 0; i < 4; ++i) {
        mesh.positions.push_back(mesh.positions[static_cast<std::size_t>(i) * 3]);
        mesh.positions.push_back(mesh.positions[static_cast<std::size_t>(i) * 3 + 1]);
        mesh.positions.push_back(3.0f);
        mesh.normals.insert(mesh.normals.end(), {0, 0, 1});
    }
    mesh.indices.insert(mesh.indices.end(), {4, 5, 6, 4, 6, 7});
    mesh.finalize();

    const double origin[3] = {0.75, 0.25, -1.0};
    const double direction[3] = {0.0, 0.0, 5.0};  // not normalised on purpose
    const RayHit hit = raycast(mesh, origin, direction);
    REQUIRE(hit.hit);
    CHECK(hit.distance == doctest::Approx(2.0));
    CHECK(hit.vertices[0] == 0);
    double x = 0.0, y = 0.0, sum = 0.0;
    for (int i = 0; i < 3; ++i) {
        x += hit.weights[i] * mesh.positions[static_cast<std::size_t>(hit.vertices[i]) * 3];
        y += hit.weights[i] * mesh.positions[static_cast<std::size_t>(hit.vertices[i]) * 3 + 1];
        sum += hit.weights[i];
    }
    CHECK(sum == doctest::Approx(1.0));
    CHECK(x == doctest::Approx(0.75));
    CHECK(y == doctest::Approx(0.25));

    const double away[3] = {0.0, 0.0, -1.0};
    CHECK_FALSE(raycast(mesh, origin, away).hit);
    const double outside[3] = {5.0, 5.0, -1.0};
    CHECK_FALSE(raycast(mesh, outside, direction).hit);
}

TEST_CASE("line meshes validate and never hit") {
    RenderMesh lines;
    lines.primitive = AERO_PRIMITIVE_LINES;
    lines.positions = {0, 0, 0, 1, 0, 0};
    lines.indices = {0, 1};
    aero_render_mesh* handle = make_render_mesh_handle(std::move(lines));
    REQUIRE(handle != nullptr);
    const double origin[3] = {0.5, 0.0, -1.0};
    const double direction[3] = {0.0, 0.0, 1.0};
    CHECK_FALSE(raycast(handle->mesh, origin, direction).hit);
    delete handle;
}
