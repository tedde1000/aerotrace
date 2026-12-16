#include <doctest/doctest.h>

#include <algorithm>
#include <cmath>
#include <numeric>

#include "volmesh/quality.hpp"
#include "volmesh/su2_mesh.hpp"
#include "volmesh_test_support.hpp"

using namespace aero;
using namespace volmesh_test;

namespace {

const double kCornerTetQuality = std::sqrt(3.0) - 1.0;  // 3 r / R of a trirectangular tetrahedron
const double kRightTriangleQuality = 2.0 * (std::sqrt(2.0) - 1.0);

const Vec3 kUnitCube[8] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0},
                           {0, 0, 1}, {1, 0, 1}, {1, 1, 1}, {0, 1, 1}};

} // namespace

TEST_CASE("quality: radius ratio of tetrahedra") {
    const double h = std::sqrt(2.0 / 3.0);
    const Vec3 regular[4] = {{0, 0, 0}, {1, 0, 0}, {0.5, std::sqrt(3.0) / 2.0, 0}, {0.5, std::sqrt(3.0) / 6.0, h}};
    CHECK(tetrahedron_radius_ratio(regular) == doctest::Approx(1.0).epsilon(1e-12));
    const Vec3 corner[4] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
    CHECK(tetrahedron_radius_ratio(corner) == doctest::Approx(kCornerTetQuality).epsilon(1e-12));
    // Scaling and moving the cell do not change the measure.
    const Vec3 moved[4] = {{10, 20, 30}, {13, 20, 30}, {10, 23, 30}, {10, 20, 33}};
    CHECK(tetrahedron_radius_ratio(moved) == doctest::Approx(kCornerTetQuality).epsilon(1e-12));
    // A sliver: four nearly coplanar points on a square.
    const Vec3 sliver[4] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {1, 1, 0.01}};
    const double sliverQuality = tetrahedron_radius_ratio(sliver);
    CHECK(sliverQuality > 0.0);
    CHECK(sliverQuality < 0.02);
    // Inverted and degenerate.
    const Vec3 inverted[4] = {{0, 0, 0}, {0, 1, 0}, {1, 0, 0}, {0, 0, 1}};
    CHECK(tetrahedron_radius_ratio(inverted) == 0.0);
    const Vec3 flat[4] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {1, 1, 0}};
    CHECK(tetrahedron_radius_ratio(flat) == 0.0);
}

TEST_CASE("quality: radius ratio of triangles in the plane") {
    const Vec3 equilateral[3] = {{0, 0, 0}, {1, 0, 0}, {0.5, std::sqrt(3.0) / 2.0, 0}};
    CHECK(triangle_radius_ratio(equilateral) == doctest::Approx(1.0).epsilon(1e-12));
    const Vec3 right[3] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}};
    CHECK(triangle_radius_ratio(right) == doctest::Approx(kRightTriangleQuality).epsilon(1e-12));
    const Vec3 clockwise[3] = {{0, 0, 0}, {0, 1, 0}, {1, 0, 0}};
    CHECK(triangle_radius_ratio(clockwise) == 0.0);
    const Vec3 needle[3] = {{0, 0, 0}, {1, 0, 0}, {0.5, 0.001, 0}};
    CHECK(triangle_radius_ratio(needle) < 0.01);
}

TEST_CASE("quality: scaled Jacobian of hexahedra, prisms, pyramids and quadrilaterals") {
    CHECK(scaled_jacobian(kVtkHexahedron, kUnitCube) == doctest::Approx(1.0).epsilon(1e-12));
    // Top face shifted by half an edge: every corner has the angle atan(0.5) off square.
    Vec3 sheared[8];
    for (int k = 0; k < 8; ++k) sheared[k] = kUnitCube[k] + Vec3{k >= 4 ? 0.5 : 0.0, 0, 0};
    CHECK(scaled_jacobian(kVtkHexahedron, sheared) == doctest::Approx(2.0 / std::sqrt(5.0)).epsilon(1e-12));
    // A hexahedron folded over itself scores 0, not a negative number.
    Vec3 folded[8];
    for (int k = 0; k < 8; ++k) folded[k] = kUnitCube[k];
    folded[6] = {-1.0, -1.0, 1.0};
    CHECK(scaled_jacobian(kVtkHexahedron, folded) == 0.0);

    const double r3 = std::sqrt(3.0);
    const Vec3 equilateralPrism[6] = {{0, 0, 0}, {0.5, r3 / 2.0, 0}, {1, 0, 0}, {0, 0, 1}, {0.5, r3 / 2.0, 1}, {1, 0, 1}};
    CHECK(scaled_jacobian(kVtkPrism, equilateralPrism) == doctest::Approx(1.0).epsilon(1e-12));
    const Vec3 rightPrism[6] = {{0, 0, 0}, {0, 1, 0}, {1, 0, 0}, {0, 0, 1}, {0, 1, 1}, {1, 0, 1}};
    CHECK(scaled_jacobian(kVtkPrism, rightPrism) == doctest::Approx(std::sqrt(2.0 / 3.0)).epsilon(1e-12));

    const Vec3 idealPyramid[5] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}, {0.5, 0.5, 1.0 / std::sqrt(2.0)}};
    CHECK(scaled_jacobian(kVtkPyramid, idealPyramid) == doctest::Approx(1.0).epsilon(1e-12));

    const Vec3 square[4] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}};
    CHECK(scaled_jacobian(kVtkQuadrilateral, square) == doctest::Approx(1.0).epsilon(1e-12));
    const Vec3 rhombus[4] = {{0, 0, 0}, {1, 0, 0}, {1.5, std::sqrt(3.0) / 2.0, 0}, {0.5, std::sqrt(3.0) / 2.0, 0}};
    CHECK(scaled_jacobian(kVtkQuadrilateral, rhombus) == doctest::Approx(std::sqrt(3.0) / 2.0).epsilon(1e-12));
    CHECK(scaled_jacobian(kVtkTetrahedron, square) == 0.0);
}

TEST_CASE("quality: signed volumes follow SU2's orientation conventions") {
    const Vec3 tet[4] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
    CHECK(cell_signed_measure(kVtkTetrahedron, tet) == doctest::Approx(1.0 / 6.0).epsilon(1e-15));
    const Vec3 flipped[4] = {tet[0], tet[2], tet[1], tet[3]};
    CHECK(cell_signed_measure(kVtkTetrahedron, flipped) == doctest::Approx(-1.0 / 6.0).epsilon(1e-15));
    CHECK(cell_signed_measure(kVtkHexahedron, kUnitCube) == doctest::Approx(1.0).epsilon(1e-14));
    // SU2 wants a prism's triangle 0-1-2 to point away from 3-4-5.
    const Vec3 prism[6] = {{0, 0, 0}, {0, 1, 0}, {1, 0, 0}, {0, 0, 1}, {0, 1, 1}, {1, 0, 1}};
    CHECK(cell_signed_measure(kVtkPrism, prism) == doctest::Approx(0.5).epsilon(1e-14));
    const Vec3 pyramid[5] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}, {0.3, 0.2, 0.9}};
    CHECK(cell_signed_measure(kVtkPyramid, pyramid) == doctest::Approx(0.3).epsilon(1e-14));
    const Vec3 square[4] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}};
    CHECK(cell_signed_measure(kVtkQuadrilateral, square) == doctest::Approx(1.0).epsilon(1e-15));
    const Vec3 clockwise[3] = {{0, 0, 0}, {0, 1, 0}, {1, 0, 0}};
    CHECK(cell_signed_measure(kVtkTriangle, clockwise) == doctest::Approx(-0.5).epsilon(1e-15));
}

TEST_CASE("quality: the worst corner decides, for every corner of the table") {
    // One node moved so that its own corner is the unique minimum (values checked by
    // hand and with an independent Python computation).
    Vec3 hex[8];
    for (int k = 0; k < 8; ++k) hex[k] = kUnitCube[k];
    hex[7] = {-0.5, 1, 1};
    CHECK(scaled_jacobian(kVtkHexahedron, hex) == doctest::Approx(0.8).epsilon(1e-12));
    const double r3 = std::sqrt(3.0);
    const Vec3 prism[6] = {{0, 0, 0}, {0.5, r3 / 2.0, 0}, {1, 0, 0}, {0, 0, 1}, {0.5, r3 / 2.0, 1}, {1, 0, 1.5}};
    CHECK(scaled_jacobian(kVtkPrism, prism) == doctest::Approx(0.8).epsilon(1e-12));
    const Vec3 pyramid[5] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {-0.5, 1, 0}, {0.5, 0.5, 1.0 / std::sqrt(2.0)}};
    CHECK(scaled_jacobian(kVtkPyramid, pyramid) == doctest::Approx(0.676123403782813).epsilon(1e-12));
}

TEST_CASE("quality: cell values and counts over hand-written meshes") {
    SUBCASE("five tetrahedra in a cube") {
        const CellQuality quality = assess_cells(parse_su2_mesh(kCubeOfFive, "test.su2"));
        REQUIRE(quality.values.size() == 5);
        CHECK(quality.values[0] == doctest::Approx(1.0).epsilon(1e-12));
        for (int c = 1; c < 5; ++c) CHECK(quality.values[c] == doctest::Approx(kCornerTetQuality).epsilon(1e-12));
        CHECK(quality.invertedCells == 0);
        CHECK(quality.allSimplices);
    }
    SUBCASE("hexahedron and prism") {
        const CellQuality quality = assess_cells(parse_su2_mesh(kHexWithPrism, "test.su2"));
        CHECK(quality.values[0] == doctest::Approx(1.0).epsilon(1e-12));
        CHECK(quality.values[1] == doctest::Approx(std::sqrt(2.0 / 3.0)).epsilon(1e-12));
        CHECK_FALSE(quality.allSimplices);
        CHECK(quality.invertedCells == 0);
    }
    SUBCASE("2D quadrilateral and triangles") {
        const CellQuality quality = assess_cells(parse_su2_mesh(kPlanarMixed, "test.su2"));
        CHECK(quality.values[0] == doctest::Approx(1.0).epsilon(1e-12));
        CHECK(quality.values[1] == doctest::Approx(kRightTriangleQuality).epsilon(1e-12));
        CHECK(quality.values[2] == doctest::Approx(kRightTriangleQuality).epsilon(1e-12));
        CHECK_FALSE(quality.allSimplices);
    }
    SUBCASE("an inverted tetrahedron is counted and gets quality 0") {
        const CellQuality quality = assess_cells(parse_su2_mesh(kInvertedTetrahedron, "test.su2"));
        CHECK(quality.invertedCells == 1);
        CHECK(quality.firstInvertedCell == 0);
        CHECK(quality.values[0] == 0.0);
    }
    SUBCASE("a cell of zero volume counts as inverted") {
        const char* text = "NDIME= 3\nNELEM= 1\n10 0 1 2 3\nNPOIN= 4\n0 0 0\n1 0 0\n0 1 0\n0.3 0.3 0\nNMARK= 0\n";
        const CellQuality quality = assess_cells(parse_su2_mesh(text, "test.su2"));
        CHECK(quality.invertedCells == 1);
        CHECK(quality.values[0] == 0.0);
    }
    SUBCASE("a clockwise triangle in 2D counts as inverted") {
        const char* text = "NDIME= 2\nNELEM= 1\n5 0 2 1\nNPOIN= 3\n0 0\n1 0\n0 1\nNMARK= 0\n";
        const CellQuality quality = assess_cells(parse_su2_mesh(text, "test.su2"));
        CHECK(quality.invertedCells == 1);
    }
    SUBCASE("an inverted hexahedron is counted too") {
        // The hexahedron with its base and top swapped: every corner turns left-handed.
        const char* text = "NDIME= 3\nNELEM= 1\n12 4 5 6 7 0 1 2 3\nNPOIN= 8\n0 0 0\n1 0 0\n1 1 0\n0 1 0\n"
                           "0 0 1\n1 0 1\n1 1 1\n0 1 1\nNMARK= 0\n";
        const CellQuality quality = assess_cells(parse_su2_mesh(text, "test.su2"));
        CHECK(quality.invertedCells == 1);
        CHECK(quality.values[0] == 0.0);
    }
}

TEST_CASE("quality: the real Gmsh mesh, against an independent computation") {
    const CellQuality quality = assess_cells(read_su2_mesh(tiny_mesh_path()));
    REQUIRE(quality.values.size() == kTinyCells);
    CHECK(quality.invertedCells == 0);
    CHECK(quality.allSimplices);
    const auto [low, high] = std::minmax_element(quality.values.begin(), quality.values.end());
    CHECK(*low == doctest::Approx(kTinyQualityMinimum).epsilon(1e-12));
    CHECK(*high == doctest::Approx(kTinyQualityMaximum).epsilon(1e-12));
    const double mean = std::accumulate(quality.values.begin(), quality.values.end(), 0.0) / static_cast<double>(kTinyCells);
    CHECK(mean == doctest::Approx(kTinyQualityMean).epsilon(1e-12));
}
