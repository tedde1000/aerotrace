#include <doctest/doctest.h>

#include <cmath>
#include <limits>
#include <set>
#include <string>
#include <vector>

#include "volmesh/mesh_render.hpp"
#include "volmesh/quality.hpp"
#include "volmesh/su2_mesh.hpp"
#include "volmesh_test_support.hpp"

using namespace aero;
using namespace volmesh_test;

namespace {

std::vector<float> float_quality(const Su2Mesh& mesh) {
    std::vector<float> values;
    for (const double value : assess_cells(mesh).values) values.push_back(static_cast<float>(value));
    return values;
}

Vec3 position(const RenderMesh& mesh, std::size_t vertex) {
    const float* p = &mesh.positions[vertex * 3];
    return {p[0], p[1], p[2]};
}

Vec3 normal_of(const RenderMesh& mesh, std::size_t vertex) {
    const float* n = &mesh.normals[vertex * 3];
    return {n[0], n[1], n[2]};
}

void check_unit_normals(const RenderMesh& mesh) {
    REQUIRE(mesh.normals.size() == mesh.positions.size());
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        REQUIRE(norm(normal_of(mesh, v)) == doctest::Approx(1.0).epsilon(1e-6));
    }
}

const double kXSlice[3] = {0.5, 0.0, 0.0};
const double kXNormal[3] = {1.0, 0.0, 0.0};

} // namespace

TEST_CASE("boundary render mesh: the real wall and all markers") {
    const Su2Mesh mesh = read_su2_mesh(tiny_mesh_path());
    const std::string wall = "wall";
    const RenderMesh wallMesh = boundary_render_mesh(mesh, &wall);
    CHECK(wallMesh.primitive == AERO_PRIMITIVE_TRIANGLES);
    CHECK(wallMesh.indices.size() == 3 * kTinyWallFaces);
    CHECK(wallMesh.vertex_count() == kTinyWallNodes);
    CHECK(wallMesh.fields.empty());
    check_unit_normals(wallMesh);
    // The wing spans 0..1 in x (chord); the normals follow Gmsh's node order, which
    // points out of the body: on average away from the middle of the wall.
    CHECK(wallMesh.bounds[0] == doctest::Approx(0.0).epsilon(1e-6));
    CHECK(wallMesh.bounds[1] == doctest::Approx(1.0).epsilon(1e-6));
    Vec3 middle;
    for (std::size_t v = 0; v < wallMesh.vertex_count(); ++v) middle = middle + position(wallMesh, v);
    middle = middle * (1.0 / static_cast<double>(wallMesh.vertex_count()));
    std::size_t outward = 0;
    for (std::size_t v = 0; v < wallMesh.vertex_count(); ++v) {
        if (dot(normal_of(wallMesh, v), position(wallMesh, v) - middle) > 0.0) ++outward;
    }
    CHECK(outward > wallMesh.vertex_count() * 9 / 10);

    const RenderMesh all = boundary_render_mesh(mesh, nullptr);
    CHECK(all.indices.size() == 3 * (kTinyWallFaces + kTinyFarfieldFaces));
    CHECK(all.vertex_count() == kTinyMarkerNodes);
}

TEST_CASE("boundary render mesh: quadrilaterals are split, 2D gives lines, unknown markers fail") {
    SUBCASE("hexahedron and prism") {
        const RenderMesh all = boundary_render_mesh(parse_su2_mesh(kHexWithPrism, "test.su2"), nullptr);
        // 7 quadrilaterals as 14 triangles plus 2 triangles; all 10 nodes are on the boundary.
        CHECK(all.indices.size() == 3 * 16);
        CHECK(all.vertex_count() == 10);
        check_unit_normals(all);
        const std::string wall = "wall";
        const RenderMesh bottom = boundary_render_mesh(parse_su2_mesh(kHexWithPrism, "test.su2"), &wall);
        CHECK(bottom.indices == std::vector<std::uint32_t>{0, 1, 2, 0, 2, 3});
        // The file lists the bottom as 0-1-2-3, counter-clockwise seen from above.
        for (std::size_t v = 0; v < 4; ++v) CHECK(normal_of(bottom, v).z == doctest::Approx(1.0));
    }
    SUBCASE("vertex normals are weighted by face area") {
        const RenderMesh all = boundary_render_mesh(parse_su2_mesh(kHexWithPrism, "test.su2"), nullptr);
        // Node 5 at (1, 0, 1): its triangles' area vectors sum to (2, -2.5, 1).
        bool found = false;
        for (std::size_t v = 0; v < all.vertex_count(); ++v) {
            const Vec3 p = position(all, v);
            if (p.x != 1.0 || p.y != 0.0 || p.z != 1.0) continue;
            found = true;
            const Vec3 expected = normalized(Vec3{2.0, -2.5, 1.0});
            const Vec3 actual = normal_of(all, v);
            CHECK(actual.x == doctest::Approx(expected.x).epsilon(1e-6));
            CHECK(actual.y == doctest::Approx(expected.y).epsilon(1e-6));
            CHECK(actual.z == doctest::Approx(expected.z).epsilon(1e-6));
        }
        CHECK(found);
    }
    SUBCASE("2D") {
        const RenderMesh lines = boundary_render_mesh(parse_su2_mesh(kPlanarMixed, "test.su2"), nullptr);
        CHECK(lines.primitive == AERO_PRIMITIVE_LINES);
        CHECK(lines.indices.size() == 12);
        CHECK(lines.vertex_count() == 6);
        CHECK(lines.normals.empty());
        CHECK(lines.bounds[5] == 0.0);
    }
    SUBCASE("unknown marker") {
        const Su2Mesh mesh = parse_su2_mesh(kCubeOfFive, "test.su2");
        const std::string inlet = "inlet";
        const auto [code, message] = error_of([&] { boundary_render_mesh(mesh, &inlet); });
        CHECK(code == AERO_ERR_NOT_FOUND);
        CHECK(message == "The mesh has no marker named 'inlet'; its markers are: wall, farfield.");
    }
}

TEST_CASE("slice render mesh: crinkle cut through the real mesh at half chord") {
    const Su2Mesh mesh = read_su2_mesh(tiny_mesh_path());
    const std::vector<float> quality = float_quality(mesh);
    const RenderMesh slice = slice_render_mesh(mesh, quality, kXSlice, kXNormal);
    // 705 cells cross x = 0.5; their 2820 faces less 2 x 1055 shared ones leave 710.
    CHECK(slice.primitive == AERO_PRIMITIVE_TRIANGLES);
    CHECK(slice.indices.size() == 3 * kTinySliceFacesAtHalfChord);
    CHECK(slice.vertex_count() == 3 * kTinySliceFacesAtHalfChord);
    check_unit_normals(slice);
    const RenderField* field = slice.find_field("quality");
    REQUIRE(field != nullptr);
    REQUIRE(field->values.size() == slice.vertex_count());
    const std::set<float> cellValues(quality.begin(), quality.end());
    for (const float value : field->values) {
        REQUIRE(value >= 0.0f);
        REQUIRE(value <= 1.0f);
        REQUIRE(cellValues.count(value) == 1);
    }
    // Each triangle belongs to one cell, so its three vertices carry one value.
    for (std::size_t t = 0; t < slice.indices.size(); t += 3) {
        REQUIRE(field->values[slice.indices[t]] == field->values[slice.indices[t + 1]]);
        REQUIRE(field->values[slice.indices[t]] == field->values[slice.indices[t + 2]]);
    }
    CHECK(field->minimum >= 0.0);
    CHECK(field->maximum <= 1.0);
    // Every drawn cell touches the plane, so the slab around it is thin.
    CHECK(slice.bounds[0] < 0.5);
    CHECK(slice.bounds[1] > 0.5);

    // The normal's length does not matter.
    const double longNormal[3] = {2.0, 0.0, 0.0};
    CHECK(slice_render_mesh(mesh, quality, kXSlice, longNormal).indices.size() == slice.indices.size());
    // Neither a tiny nor a huge normal underflows or overflows.
    const double tinyNormal[3] = {1e-200, 0.0, 0.0};
    const double hugeNormal[3] = {1e300, 0.0, 0.0};
    CHECK(slice_render_mesh(mesh, quality, kXSlice, tinyNormal).indices.size() == slice.indices.size());
    CHECK(slice_render_mesh(mesh, quality, kXSlice, hugeNormal).indices.size() == slice.indices.size());
    // A plane outside the domain crosses nothing.
    const double far[3] = {1000.0, 0.0, 0.0};
    CHECK(slice_render_mesh(mesh, quality, far, kXNormal).vertex_count() == 0);
}

TEST_CASE("slice render mesh: outer faces only, normals out of their cells") {
    // Every cell of the cube crosses z = 0.5. The middle tetrahedron shares all its faces
    // with the corner ones, so only the cube's 12 boundary triangles are drawn, all
    // with the corner value sqrt(3) - 1.
    const Su2Mesh mesh = parse_su2_mesh(kCubeOfFive, "test.su2");
    const double origin[3] = {0.5, 0.5, 0.5};
    const double up[3] = {0.0, 0.0, 1.0};
    const RenderMesh slice = slice_render_mesh(mesh, float_quality(mesh), origin, up);
    REQUIRE(slice.indices.size() == 36);
    const RenderField* field = slice.find_field("quality");
    REQUIRE(field != nullptr);
    CHECK(field->minimum == doctest::Approx(std::sqrt(3.0) - 1.0).epsilon(1e-6));
    CHECK(field->maximum == doctest::Approx(std::sqrt(3.0) - 1.0).epsilon(1e-6));
    const Vec3 center{0.5, 0.5, 0.5};
    for (std::size_t t = 0; t < slice.indices.size(); t += 3) {
        const Vec3 a = position(slice, slice.indices[t]);
        const Vec3 b = position(slice, slice.indices[t + 1]);
        const Vec3 c = position(slice, slice.indices[t + 2]);
        const Vec3 faceCenter = (a + b + c) * (1.0 / 3.0);
        // Normal and winding both point out of the cube.
        CHECK(dot(normal_of(slice, slice.indices[t]), faceCenter - center) > 0.0);
        CHECK(dot(cross(b - a, c - a), faceCenter - center) > 0.0);
    }
}

TEST_CASE("slice render mesh: cells touching the plane from below are drawn") {
    const Su2Mesh mesh = parse_su2_mesh(kCubeOfFive, "test.su2");
    const std::vector<float> quality = float_quality(mesh);
    const double up[3] = {0.0, 0.0, 1.0};
    const double bottom[3] = {0.0, 0.0, 0.0};
    const double top[3] = {0.0, 0.0, 1.0};
    // At z = 0 every cell has a node on the plane and one above it; at z = 1 none is above.
    CHECK(slice_render_mesh(mesh, quality, bottom, up).indices.size() == 36);
    CHECK(slice_render_mesh(mesh, quality, top, up).vertex_count() == 0);
}

TEST_CASE("slice render mesh: quadrilateral faces keep their winding and normals") {
    // z = 0.5 crosses only the hexahedron: its six quadrilaterals become 12 triangles.
    const Su2Mesh mesh = parse_su2_mesh(kHexWithPrism, "test.su2");
    const double origin[3] = {0.5, 0.5, 0.5};
    const double up[3] = {0.0, 0.0, 1.0};
    const RenderMesh slice = slice_render_mesh(mesh, float_quality(mesh), origin, up);
    REQUIRE(slice.indices.size() == 36);
    CHECK(slice.vertex_count() == 24);
    const Vec3 center{0.5, 0.5, 0.5};
    for (std::size_t t = 0; t < slice.indices.size(); t += 3) {
        const Vec3 a = position(slice, slice.indices[t]);
        const Vec3 b = position(slice, slice.indices[t + 1]);
        const Vec3 c = position(slice, slice.indices[t + 2]);
        const Vec3 faceCenter = (a + b + c) * (1.0 / 3.0);
        CHECK(dot(cross(b - a, c - a), faceCenter - center) > 0.0);
        CHECK(dot(normal_of(slice, slice.indices[t]), faceCenter - center) > 0.0);
    }
}

TEST_CASE("slice render mesh: invalid requests") {
    const Su2Mesh mesh = parse_su2_mesh(kCubeOfFive, "test.su2");
    const std::vector<float> quality = float_quality(mesh);
    const double zero[3] = {0.0, 0.0, 0.0};
    const double nan = std::numeric_limits<double>::quiet_NaN();
    const double badOrigin[3] = {nan, 0.0, 0.0};
    CHECK(error_of([&] { slice_render_mesh(mesh, quality, kXSlice, zero); }).first == AERO_ERR_INVALID_ARGUMENT);
    CHECK(error_of([&] { slice_render_mesh(mesh, quality, badOrigin, kXNormal); }).first == AERO_ERR_INVALID_ARGUMENT);
    CHECK(error_of([&] { slice_render_mesh(mesh, std::vector<float>(2, 1.0f), kXSlice, kXNormal); }).first ==
          AERO_ERR_INVALID_ARGUMENT);
    const Su2Mesh planar = parse_su2_mesh(kPlanarMixed, "test.su2");
    const auto [code, message] =
        error_of([&] { slice_render_mesh(planar, float_quality(planar), kXSlice, kXNormal); });
    CHECK(code == AERO_ERR_UNSUPPORTED);
    CHECK(message == "A slice needs a 3-dimensional mesh; this mesh is 2-dimensional.");
}
