#include <doctest/doctest.h>

#include <chrono>
#include <string>

#include "common/text.hpp"
#include "volmesh/mesh_topology.hpp"
#include "volmesh/su2_mesh.hpp"
#include "volmesh_test_support.hpp"

using namespace aero;
using namespace volmesh_test;

namespace {

/// Format error of parsing `text`: checks the code and that the message names the line.
std::string format_error(const std::string& text, std::size_t line) {
    const std::pair<aero_status, std::string> result = error_of([&] { parse_su2_mesh(text, "test.su2"); });
    CHECK(result.first == AERO_ERR_FORMAT);
    CHECK_MESSAGE(contains(result.second, "test.su2, line " + std::to_string(line) + ":"), result.second);
    return result.second;
}

const char* const kTetHeader = "NDIME= 3\nNELEM= 1\n";
const char* const kTetPoints = "NPOIN= 4\n0 0 0\n1 0 0\n0 1 0\n0 0 1\n";
const char* const kNoMarkers = "NMARK= 0\n";

std::string tet_mesh_with_cell(const std::string& cellLine) {
    return std::string(kTetHeader) + cellLine + "\n" + kTetPoints + kNoMarkers;
}

std::string tet_mesh_with_point_line(const std::string& pointLine) {
    return std::string(kTetHeader) + "10 0 1 2 3\nNPOIN= 4\n0 0 0\n1 0 0\n0 1 0\n" + pointLine + "\n" + kNoMarkers;
}

} // namespace

TEST_CASE("su2 mesh: a single tetrahedron is read completely") {
    const Su2Mesh mesh = parse_su2_mesh(kSingleTetrahedron, "test.su2");
    CHECK(mesh.dimension == 3);
    REQUIRE(mesh.node_count() == 4);
    REQUIRE(mesh.cell_count() == 1);
    CHECK(mesh.cells.types[0] == kVtkTetrahedron);
    CHECK(mesh.cells.node_count(0) == 4);
    const std::uint32_t* nodes = mesh.cells.element_nodes(0);
    CHECK(nodes[0] == 0);
    CHECK(nodes[3] == 3);
    CHECK(mesh.node(1).x == 1.0);
    CHECK(mesh.node(3).z == 1.0);
    REQUIRE(mesh.markers.size() == 2);
    CHECK(mesh.markers[0].name == "wall");
    CHECK(mesh.markers[0].faces.size() == 2);
    CHECK(mesh.markers[0].faces.types[1] == kVtkTriangle);
    CHECK(mesh.markers[0].faces.element_nodes(1)[2] == 3);
    CHECK(mesh.markers[1].name == "farfield");
    CHECK(mesh.find_marker("farfield") == &mesh.markers[1]);
    CHECK(mesh.find_marker("inlet") == nullptr);
    CHECK(mesh.marker_names() == "wall, farfield");
}

TEST_CASE("su2 mesh: mixed hexahedron and prism cells keep their own node counts") {
    const Su2Mesh mesh = parse_su2_mesh(kHexWithPrism, "test.su2");
    REQUIRE(mesh.cell_count() == 2);
    CHECK(mesh.cells.types[0] == kVtkHexahedron);
    CHECK(mesh.cells.types[1] == kVtkPrism);
    CHECK(mesh.cells.offsets == std::vector<std::uint32_t>{0, 8, 14});
    CHECK(mesh.cells.element_nodes(1)[2] == 8);
    CHECK(mesh.node(8).z == 1.5);
    const Su2Marker* farfield = mesh.find_marker("farfield");
    REQUIRE(farfield != nullptr);
    CHECK(farfield->faces.size() == 8);
    CHECK(farfield->faces.types[0] == kVtkQuadrilateral);
    CHECK(farfield->faces.types[4] == kVtkTriangle);
}

TEST_CASE("su2 mesh: a 2D mesh has z = 0, lines as marker faces") {
    const Su2Mesh mesh = parse_su2_mesh(kPlanarMixed, "test.su2");
    CHECK(mesh.dimension == 2);
    REQUIRE(mesh.node_count() == 6);
    CHECK(mesh.node(5).x == 2.0);
    CHECK(mesh.node(5).y == 1.0);
    CHECK(mesh.node(5).z == 0.0);
    CHECK(mesh.cells.types[0] == kVtkQuadrilateral);
    CHECK(mesh.cells.types[2] == kVtkTriangle);
    CHECK(mesh.markers[1].faces.size() == 5);
    CHECK(mesh.markers[1].faces.types[0] == kVtkLine);
}

TEST_CASE("su2 mesh: comments, blank lines, spaces around '=', CRLF and NPOIN before NELEM") {
    const std::string text =
        "% written by hand\r\n\r\nNDIME = 3\r\n   % indented comment\r\nNPOIN=4\r\n0 0 0\r\n"
        "1.0e0\t0 0 1\r\n0 1 0\r\n\r\n0 0 1\r\nNELEM =  1\r\n  10 0 1 2 3  \r\nNMARK= 1\r\n"
        "MARKER_TAG = farfield\r\nMARKER_ELEMS= 4\r\n5 0 2 1\r\n5 0 1 3\r\n5 1 2 3\r\n5 0 3 2";
    const Su2Mesh mesh = parse_su2_mesh(text, "test.su2");
    CHECK(mesh.node_count() == 4);
    CHECK(mesh.node(1).x == 1.0);
    CHECK(mesh.cell_count() == 1);
    REQUIRE(mesh.markers.size() == 1);
    CHECK(mesh.markers[0].name == "farfield");
    CHECK(mesh.markers[0].faces.size() == 4);
}

TEST_CASE("su2 mesh: the empty mesh Gmsh writes after a failure is valid input") {
    const Su2Mesh mesh = parse_su2_mesh(kEmptyMesh, "test.su2");
    CHECK(mesh.dimension == 3);
    CHECK(mesh.cell_count() == 0);
    CHECK(mesh.node_count() == 0);
    CHECK(mesh.markers.empty());
    CHECK(mesh.marker_names() == "none");
}

TEST_CASE("su2 mesh: the real Gmsh mesh matches its header") {
    const Su2Mesh mesh = read_su2_mesh(tiny_mesh_path());
    CHECK(mesh.dimension == 3);
    CHECK(mesh.cell_count() == kTinyCells);
    CHECK(mesh.node_count() == kTinyNodes);
    REQUIRE(mesh.markers.size() == 2);
    CHECK(mesh.markers[0].name == "wall");
    CHECK(mesh.markers[0].faces.size() == kTinyWallFaces);
    CHECK(mesh.markers[1].name == "farfield");
    CHECK(mesh.markers[1].faces.size() == kTinyFarfieldFaces);
    // First cell line "10 899 900 901 902 0"; first point line of the file.
    CHECK(mesh.cells.types[0] == kVtkTetrahedron);
    CHECK(mesh.cells.element_nodes(0)[0] == 899);
    CHECK(mesh.cells.element_nodes(0)[3] == 902);
    CHECK(mesh.cells.nodes.size() == 4 * kTinyCells);
    for (const std::uint8_t type : mesh.cells.types) REQUIRE(type == kVtkTetrahedron);
}

TEST_CASE("su2 mesh: a missing file is an I/O error") {
    const auto [code, message] = error_of([] { read_su2_mesh(join_path(test_tmp_dir(), "no-such-mesh.su2")); });
    CHECK(code == AERO_ERR_IO);
    CHECK(contains(message, "no-such-mesh.su2"));
}

TEST_CASE("su2 mesh: malformed files name the line and what was expected") {
    SUBCASE("empty text") {
        const std::string message = format_error("", 0);
        CHECK(contains(message, "without an NDIME= line"));
    }
    SUBCASE("NELEM before NDIME") {
        CHECK(contains(format_error("NELEM= 0\n", 1), "NELEM= comes before NDIME="));
    }
    SUBCASE("dimension 4") {
        CHECK(contains(format_error("NDIME= 4\n", 1), "NDIME= must be 2 or 3, found '4'"));
    }
    SUBCASE("count that is not a number") {
        CHECK(contains(format_error("NDIME= 3\nNELEM= many\n", 2),
                       "NELEM= must be followed by one whole number, found 'many'"));
    }
    SUBCASE("a second NELEM section") {
        CHECK(contains(format_error("NDIME= 3\nNELEM= 0\nNELEM= 0\n", 3),
                       "a second NELEM= section; the first is on line 2"));
    }
    SUBCASE("fewer element lines than NELEM announces") {
        const std::string text = std::string("NDIME= 3\nNELEM= 2\n10 0 1 2 3\n") + kTetPoints + kNoMarkers;
        CHECK(contains(format_error(text, 4), "found 'NPOIN= 4' after 1 of the 2 elements (NELEM=) announced on line 2"));
    }
    SUBCASE("more element lines than NELEM announces") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n10 0 1 2 3\n" + kTetPoints + kNoMarkers;
        CHECK(contains(format_error(text, 4), "data line '10 0 1 2 3' outside any section"));
    }
    SUBCASE("unknown element type") {
        CHECK(contains(format_error(tet_mesh_with_cell("7 0 1 2 3"), 3), "unknown element type '7'"));
    }
    SUBCASE("surface element as a cell of a 3D mesh") {
        CHECK(contains(format_error(tet_mesh_with_cell("5 0 1 2"), 3),
                       "a triangle (type 5) cannot be a cell of a 3-dimensional mesh"));
    }
    SUBCASE("too few node indices") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 2"), 3),
                       "a tetrahedron needs 4 node indices, but the line has 3"));
    }
    SUBCASE("non-numeric node index") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 x 3"), 3),
                       "expected a node index (a whole number), found 'x'"));
    }
    SUBCASE("negative node index") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 -2 3"), 3),
                       "expected a node index (a whole number), found '-2'"));
    }
    SUBCASE("number glued to text") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 2 3x"), 3),
                       "expected a node index (a whole number), found '3x'"));
    }
    SUBCASE("text after the optional index") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 2 3 0 7"), 3),
                       "unexpected text '0 7' after the 4 node indices of a tetrahedron"));
    }
    SUBCASE("node index out of range, reported after NPOIN is known") {
        CHECK(contains(format_error(tet_mesh_with_cell("10 0 1 2 9"), 3),
                       "node index 9 is out of range; NPOIN= on line 4 announces 4 points, numbered from 0"));
    }
    SUBCASE("non-numeric coordinate") {
        CHECK(contains(format_error(tet_mesh_with_point_line("0 abc 1"), 8),
                       "expected a coordinate (a number), found 'abc'"));
    }
    SUBCASE("too few coordinates") {
        CHECK(contains(format_error(tet_mesh_with_point_line("0 1"), 8),
                       "a point of a 3-dimensional mesh needs 3 coordinates, but the line has 2"));
    }
    SUBCASE("coordinate that is not finite") {
        CHECK(contains(format_error(tet_mesh_with_point_line("nan 0 1"), 8),
                       "coordinate 'nan' is not a finite number"));
    }
    SUBCASE("no NMARK section") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints;
        CHECK(contains(format_error(text, 8), "the file ends without an NMARK= section"));
    }
    SUBCASE("fewer markers than NMARK announces") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 2\nMARKER_TAG= wall\nMARKER_ELEMS= 1\n5 0 2 1\n";
        CHECK(contains(format_error(text, 12), "the file ends after 1 of the 2 markers announced by NMARK= on line 9"));
    }
    SUBCASE("fewer marker faces than MARKER_ELEMS announces") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 2\nMARKER_TAG= wall\nMARKER_ELEMS= 3\n5 0 2 1\n5 0 1 3\n"
                                 "MARKER_TAG= farfield\nMARKER_ELEMS= 0\n";
        CHECK(contains(format_error(text, 14),
                       "found 'MARKER_TAG= farfield' after 2 of the 3 faces of marker 'wall' (MARKER_ELEMS=) "
                       "announced on line 11"));
    }
    SUBCASE("MARKER_ELEMS missing") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= wall\n5 0 2 1\n";
        CHECK(contains(format_error(text, 11), "expected MARKER_ELEMS= after MARKER_TAG= wall (line 10)"));
    }
    SUBCASE("volume cell as a marker face") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= wall\nMARKER_ELEMS= 1\n10 0 1 2 3\n";
        CHECK(contains(format_error(text, 12),
                       "a tetrahedron (type 10) cannot be a face of marker 'wall' of a 3-dimensional mesh"));
    }
    SUBCASE("marker face node out of range") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= wall\nMARKER_ELEMS= 1\n5 0 1 4\n";
        CHECK(contains(format_error(text, 12), "node index 4 is out of range"));
    }
    SUBCASE("a marker defined twice") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 2\nMARKER_TAG= wall\nMARKER_ELEMS= 0\nMARKER_TAG= wall\nMARKER_ELEMS= 0\n";
        CHECK(contains(format_error(text, 12), "marker 'wall' is defined twice; the first is on line 10"));
    }
    SUBCASE("more markers than NMARK announces") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= wall\nMARKER_ELEMS= 0\nMARKER_TAG= farfield\n";
        CHECK(contains(format_error(text, 12), "MARKER_TAG= beyond the 1 markers announced by NMARK= on line 9"));
    }
    SUBCASE("a marker name SU2 would change") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= far field\nMARKER_ELEMS= 0\n";
        CHECK(contains(format_error(text, 10), "marker name 'far field' contains a space"));
    }
    SUBCASE("a marker name that is not ASCII is shown safely") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints +
                                 "NMARK= 1\nMARKER_TAG= w\xe4ll\nMARKER_ELEMS= 0\n";
        CHECK(contains(format_error(text, 10), "marker name 'w?ll' contains"));
    }
    SUBCASE("a hexadecimal coordinate, which SU2 would read as 0") {
        CHECK(contains(format_error(tet_mesh_with_point_line("0x1p3 0 1"), 8),
                       "expected a coordinate (a number), found '0x1p3'"));
    }
    SUBCASE("a keyword AeroCore does not read") {
        const std::string text = std::string(kTetHeader) + "10 0 1 2 3\n" + kTetPoints + kNoMarkers + "FFD_NBOX= 0\n";
        CHECK(contains(format_error(text, 10), "unsupported keyword 'FFD_NBOX='"));
    }
}

TEST_CASE("su2 mesh: an absurd count is refused as unsupported, not allocated") {
    const auto [code, message] = error_of([] { parse_su2_mesh("NDIME= 3\nNELEM= 99999999999\n", "test.su2"); });
    CHECK(code == AERO_ERR_UNSUPPORTED);
    CHECK(contains(message, "line 2"));
}

namespace {

/// The cube [0, n/(n+1)]^3 in n^3 sub-cubes of six tetrahedra each (Kuhn's split along
/// the main diagonal), coordinates at full precision as Gmsh writes them. Marker
/// "wall" is the face z = 0, "farfield" the other five; each boundary square is split
/// along the diagonal from its lowest to its highest corner, as Kuhn's split does.
std::string generated_cube_mesh(int n) {
    const int m = n + 1;
    auto id = [m](int i, int j, int k) { return static_cast<std::uint32_t>((k * m + j) * m + i); };
    std::string text = "NDIME= 3\nNELEM= " + std::to_string(6 * n * n * n) + "\n";
    text.reserve(static_cast<std::size_t>(n) * n * n * 6 * 36 + static_cast<std::size_t>(m) * m * m * 64);
    const int axes[6][3] = {{0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}};
    std::size_t cell = 0;
    for (int k = 0; k < n; ++k)
        for (int j = 0; j < n; ++j)
            for (int i = 0; i < n; ++i)
                for (const auto& order : axes) {
                    int corner[3] = {i, j, k};
                    std::uint32_t nodes[4];
                    nodes[0] = id(corner[0], corner[1], corner[2]);
                    for (int step = 0; step < 3; ++step) {
                        ++corner[order[step]];
                        nodes[step + 1] = id(corner[0], corner[1], corner[2]);
                    }
                    // Odd permutations of the axes give left-handed tetrahedra.
                    const bool odd = order[0] == 0 ? order[1] == 2 : (order[0] == 1 ? order[1] == 0 : order[1] == 1);
                    if (odd) std::swap(nodes[1], nodes[2]);
                    text += "10 " + std::to_string(nodes[0]) + " " + std::to_string(nodes[1]) + " " +
                            std::to_string(nodes[2]) + " " + std::to_string(nodes[3]) + " " +
                            std::to_string(cell++) + "\n";
                }
    text += "NPOIN= " + std::to_string(m * m * m) + "\n";
    const double h = 1.0 / m;
    for (int k = 0; k < m; ++k)
        for (int j = 0; j < m; ++j)
            for (int i = 0; i < m; ++i) {
                text += format_number(i * h) + " " + format_number(j * h) + " " + format_number(k * h) + " " +
                        std::to_string(id(i, j, k)) + "\n";
            }
    // Boundary squares: (fixed axis, value) and the two in-plane axes.
    std::string wall, farfield;
    std::size_t wallFaces = 0, farfieldFaces = 0;
    for (int axis = 0; axis < 3; ++axis) {
        const int u = (axis + 1) % 3, v = (axis + 2) % 3;
        for (const int level : {0, n}) {
            for (int a = 0; a < n; ++a)
                for (int b = 0; b < n; ++b) {
                    auto node = [&](int du, int dv) {
                        int c[3];
                        c[axis] = level;
                        c[u] = a + du;
                        c[v] = b + dv;
                        return std::to_string(id(c[0], c[1], c[2]));
                    };
                    const std::string lines = "5 " + node(0, 0) + " " + node(1, 0) + " " + node(1, 1) + "\n5 " +
                                              node(0, 0) + " " + node(0, 1) + " " + node(1, 1) + "\n";
                    if (axis == 2 && level == 0) {
                        wall += lines;
                        wallFaces += 2;
                    } else {
                        farfield += lines;
                        farfieldFaces += 2;
                    }
                }
        }
    }
    text += "NMARK= 2\nMARKER_TAG= wall\nMARKER_ELEMS= " + std::to_string(wallFaces) + "\n" + wall;
    text += "MARKER_TAG= farfield\nMARKER_ELEMS= " + std::to_string(farfieldFaces) + "\n" + farfield;
    return text;
}

} // namespace

TEST_CASE("su2 mesh: a 196,608-tetrahedron file of about 9 MB reads in well under a second") {
    constexpr int n = 32;
    const std::string dir = fresh_dir("speed");
    const std::string path = join_path(dir, "mesh.su2");
    const std::string text = generated_cube_mesh(n);
    write_text(path, text);
    MESSAGE("generated mesh: " << text.size() << " bytes");
    CHECK(text.size() > 8000000);

    const auto start = std::chrono::steady_clock::now();
    const Su2Mesh mesh = read_su2_mesh(path);
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    MESSAGE("read_su2_mesh: " << seconds << " s for " << mesh.cell_count() << " cells");
    CHECK(seconds < 1.0);

    CHECK(mesh.cell_count() == static_cast<std::size_t>(6 * n * n * n));
    CHECK(mesh.node_count() == static_cast<std::size_t>((n + 1) * (n + 1) * (n + 1)));
    CHECK(mesh.markers[0].faces.size() == static_cast<std::size_t>(2 * n * n));
    CHECK(mesh.markers[1].faces.size() == static_cast<std::size_t>(10 * n * n));
    const BoundaryFaces boundary = find_boundary_faces(mesh);
    CHECK(boundary.keys.size() == static_cast<std::size_t>(12 * n * n));
    CHECK(boundary.nonManifoldFaces == 0);
}
