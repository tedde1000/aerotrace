// Render meshes, placed bounds and silhouette areas.

#include <cmath>
#include <string>

#include "doctest/doctest.h"
#include "geometry/trimesh.hpp"
#include "geometry_test_support.hpp"
#include "model/case.hpp"

using namespace aero;
using namespace geometry_test;

namespace {

Vec3 render_normal(const RenderMesh& m, std::uint32_t v) {
    return {m.normals[3 * v], m.normals[3 * v + 1], m.normals[3 * v + 2]};
}

Vec3 render_position(const RenderMesh& m, std::uint32_t v) {
    return {m.positions[3 * v], m.positions[3 * v + 1], m.positions[3 * v + 2]};
}

std::vector<float> defect_kinds(const RenderMesh& m) {
    const RenderField* field = m.find_field("defectKind");
    REQUIRE(field != nullptr);
    std::vector<float> kinds = field->values;
    std::sort(kinds.begin(), kinds.end());
    return kinds;
}

TriMesh unit_square() {  // two triangles in the plane z = 0
    TriMesh m;
    m.points = {0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0};
    m.triangles = {0, 1, 2, 0, 2, 3};
    return m;
}

} // namespace

TEST_CASE("the render mesh of the cube has 24 vertices with unit face normals") {
    const RenderMesh m = surface_render_mesh(cube());
    CHECK(m.primitive == AERO_PRIMITIVE_TRIANGLES);
    CHECK(m.vertex_count() == 24);
    CHECK(m.indices.size() == 36);
    CHECK(m.bounds[0] == 0.0);
    CHECK(m.bounds[5] == 1.0);
    for (std::size_t t = 0; t < 12; ++t) {
        const Vec3 a = render_position(m, m.indices[3 * t]);
        const Vec3 b = render_position(m, m.indices[3 * t + 1]);
        const Vec3 c = render_position(m, m.indices[3 * t + 2]);
        const Vec3 face = normalized(cross(b - a, c - a));
        for (std::size_t k = 0; k < 3; ++k) {
            const Vec3 n = render_normal(m, m.indices[3 * t + k]);
            CHECK(norm(n) == doctest::Approx(1.0).epsilon(1e-6));
            CHECK(dot(n, face) == doctest::Approx(1.0).epsilon(1e-6));
        }
    }
}

TEST_CASE("a smooth sphere keeps one render vertex per surface vertex") {
    const TriMesh sphere = uv_sphere(2.0, 32, 16);
    const RenderMesh m = surface_render_mesh(sphere);
    CHECK(m.vertex_count() == sphere.vertex_count());
    for (std::uint32_t v = 0; v < m.vertex_count(); ++v) {
        CHECK(dot(render_normal(m, v), normalized(render_position(m, v))) > 0.995);
    }
    // A crease angle below the angle between neighbouring faces (at least 1.1 degrees,
    // at the poles) splits every vertex, except across the diagonals of the band quads:
    // each is a planar trapezoid, so its two triangles stay joined at two corners.
    const std::size_t bandQuads = 14 * 32;
    CHECK(surface_render_mesh(sphere, 0.5).vertex_count() == 3 * sphere.triangle_count() - 2 * bandQuads);
}

TEST_CASE("defect edges carry their kind") {
    const RenderMesh closed = defect_edges_render_mesh(cube());
    CHECK(closed.primitive == AERO_PRIMITIVE_LINES);
    CHECK(closed.vertex_count() == 0);
    CHECK(closed.indices.empty());
    CHECK(defect_kinds(closed).empty());

    TriMesh open = cube();
    open.triangles.resize(open.triangles.size() - 3);
    const RenderMesh holes = defect_edges_render_mesh(open);
    CHECK(holes.vertex_count() == 6);
    CHECK(holes.indices.size() == 6);
    CHECK(defect_kinds(holes) == std::vector<float>(6, 1.0f));

    TriMesh fin = cube();
    fin.points.insert(fin.points.end(), {0.5, -1.0, -1.0});
    fin.triangles.insert(fin.triangles.end(), {0, 1, 8});
    CHECK(defect_kinds(defect_edges_render_mesh(fin)) == std::vector<float>{1, 1, 1, 1, 2, 2});

    TriMesh mixed = cube();
    std::swap(mixed.triangles[1], mixed.triangles[2]);
    CHECK(defect_kinds(defect_edges_render_mesh(mixed)) == std::vector<float>(6, 3.0f));
}

TEST_CASE("placed bounds follow the placement: unit scale 0.001 and a forward axis") {
    GeometryPlacement millimetres;
    millimetres.unitScale = 0.001;
    double bounds[6];
    placed_bounds(cube(1000.0, {-500.0, 0.0, 0.0}), placement_matrix(millimetres), bounds);
    const double expected[6] = {-0.5, 0.5, 0.0, 1.0, 0.0, 1.0};
    for (int k = 0; k < 6; ++k) CHECK(bounds[k] == doctest::Approx(expected[k]).epsilon(1e-12));

    GeometryPlacement noseAlongX;  // nose along +x: wind x = -model x, wind y = -model y
    noseAlongX.forward = "+x";
    placed_bounds(cube(), placement_matrix(noseAlongX), bounds);
    const double flipped[6] = {-1.0, 0.0, -1.0, 0.0, 0.0, 1.0};
    for (int k = 0; k < 6; ++k) CHECK(bounds[k] == doctest::Approx(flipped[k]).epsilon(1e-12));
}

TEST_CASE("projected areas are silhouettes, not halved sums of triangle areas") {
    const Mat4 identity = Mat4::identity();
    for (const ProjectionAxis axis : {ProjectionAxis::X, ProjectionAxis::Y, ProjectionAxis::Z}) {
        CHECK(projected_area(cube(), identity, axis) == doctest::Approx(1.0).epsilon(1e-12));
    }
    // Two cubes one behind the other along x: frontal 1 (the halved sum would give 2).
    const TriMesh pair = combined(cube(), cube(1.0, {3.0, 0.0, 0.0}));
    CHECK(projected_area(pair, identity, ProjectionAxis::X) == doctest::Approx(1.0).epsilon(1e-12));
    CHECK(projected_area(pair, identity, ProjectionAxis::Z) == doctest::Approx(2.0).epsilon(1e-12));

    // Edge-on surfaces have no silhouette.
    CHECK(projected_area(unit_square(), identity, ProjectionAxis::X) == 0.0);
    CHECK(projected_area(unit_square(), identity, ProjectionAxis::Z) == doctest::Approx(1.0));

    // Scale: unit scale 0.001 on a 1000 mm cube.
    GeometryPlacement millimetres;
    millimetres.unitScale = 0.001;
    CHECK(projected_area(cube(1000.0), placement_matrix(millimetres), ProjectionAxis::X) ==
          doctest::Approx(1.0).epsilon(1e-12));
}

TEST_CASE("projected area accuracy on curved outlines") {
    // Seen along its pole axis a UV sphere's silhouette is the equator polygon.
    const int slices = 64;
    const double polygon = 0.5 * slices * std::sin(2.0 * kPi / slices);
    const double area = projected_area(uv_sphere(1.0, slices, 32), Mat4::identity(), ProjectionAxis::Z);
    CHECK(area == doctest::Approx(polygon).epsilon(1e-3));

    // Wing: planform = chord x span (outline on cell borders: exact).
    const Wing wing = naca0012_wing(40, 8);
    CHECK(projected_area(wing.mesh, Mat4::identity(), ProjectionAxis::Z) == doctest::Approx(4.0).epsilon(1e-12));
    // Frontal = largest thickness x span. The silhouette is 33 times longer than thick,
    // so only about 61 cells span the thickness and its flat top and bottom can each be
    // off by half a cell: the documented worst case of +-1.6 % applies here.
    CHECK(projected_area(wing.mesh, Mat4::identity(), ProjectionAxis::X) ==
          doctest::Approx(4.0 * wing.thickness).epsilon(0.02));
}
