#pragma once

#include <array>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <string>
#include <utility>
#include <vector>

#include "../test_support.hpp"
#include "common/error.hpp"
#include "common/files.hpp"
#include "common/math.hpp"
#include "common/text.hpp"

// Helpers shared by the volmesh tests. The real Gmsh mesh is tests/data/su2-tiny/tiny.su2;
// hand-written meshes are below. Outputs go under test_tmp_dir()/volmesh.
namespace volmesh_test {

namespace fs = std::filesystem;

inline std::string data_path(const std::string& relative) { return aero::join_path(test_data_dir(), relative); }
inline std::string tiny_mesh_path() { return data_path("su2-tiny/tiny.su2"); }

/// A new, empty directory under test_tmp_dir()/volmesh.
inline std::string fresh_dir(const std::string& name) {
    const fs::path path = fs::u8path(aero::join_path(aero::join_path(test_tmp_dir(), "volmesh"), name));
    fs::remove_all(path);
    fs::create_directories(path);
    return path.u8string();
}

inline void write_text(const std::string& path, const std::string& text) {
    std::ofstream out(fs::u8path(path), std::ios::binary);
    out << text;
}

inline void copy_data_file(const std::string& relative, const std::string& target) {
    fs::copy_file(fs::u8path(data_path(relative)), fs::u8path(target), fs::copy_options::overwrite_existing);
}

/// Status and message of the aero::Error `body` throws; AERO_OK if it throws none.
template <class Body>
std::pair<aero_status, std::string> error_of(Body&& body) {
    try {
        body();
    } catch (const aero::Error& e) {
        return {e.code(), e.what()};
    }
    return {AERO_OK, std::string()};
}

inline bool contains(const std::string& text, const std::string& part) {
    return text.find(part) != std::string::npos;
}

/// The cube [0, n/(n+1)]^3 in n^3 sub-cubes of six tetrahedra each (Kuhn's split along
/// the main diagonal), coordinates at full precision as Gmsh writes them. Marker
/// "wall" is the face z = 0, "farfield" the other five; each boundary square is split
/// along the diagonal from its lowest to its highest corner, as Kuhn's split does.
/// `extra` tetrahedra (positively ordered, away from the cube) are appended as
/// separate cells with their four faces in "farfield".
inline std::string generated_cube_mesh(int n, const std::vector<std::array<aero::Vec3, 4>>& extra = {}) {
    const int m = n + 1;
    auto id = [m](int i, int j, int k) { return static_cast<std::uint32_t>((k * m + j) * m + i); };
    const std::size_t cubeCells = static_cast<std::size_t>(6 * n * n * n);
    const std::size_t cubeNodes = static_cast<std::size_t>(m * m * m);
    std::string text = "NDIME= 3\nNELEM= " + std::to_string(cubeCells + extra.size()) + "\n";
    text.reserve(cubeCells * 36 + cubeNodes * 64);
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
    std::string farfield;
    std::size_t farfieldFaces = 0;
    for (std::size_t e = 0; e < extra.size(); ++e) {
        const std::size_t b = cubeNodes + 4 * e;
        auto node = [b](std::size_t local) { return std::to_string(b + local); };
        text += "10 " + node(0) + " " + node(1) + " " + node(2) + " " + node(3) + "\n";
        farfield += "5 " + node(0) + " " + node(2) + " " + node(1) + "\n5 " + node(0) + " " + node(1) + " " +
                    node(3) + "\n5 " + node(1) + " " + node(2) + " " + node(3) + "\n5 " + node(0) + " " +
                    node(3) + " " + node(2) + "\n";
        farfieldFaces += 4;
    }
    text += "NPOIN= " + std::to_string(cubeNodes + 4 * extra.size()) + "\n";
    const double h = 1.0 / m;
    for (int k = 0; k < m; ++k)
        for (int j = 0; j < m; ++j)
            for (int i = 0; i < m; ++i) {
                text += aero::format_number(i * h) + " " + aero::format_number(j * h) + " " +
                        aero::format_number(k * h) + " " + std::to_string(id(i, j, k)) + "\n";
            }
    for (const auto& tet : extra) {
        for (const aero::Vec3& p : tet) {
            text += aero::format_number(p.x) + " " + aero::format_number(p.y) + " " + aero::format_number(p.z) + "\n";
        }
    }
    std::string wall;
    std::size_t wallFaces = 0;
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

/// A tetrahedron of radius ratio 0.0440 (apex 0.08 above the base), shifted along x.
inline std::array<aero::Vec3, 4> poor_tetrahedron(double x) {
    return {aero::Vec3{x, 0, 0}, aero::Vec3{x + 1, 0, 0}, aero::Vec3{x, 1, 0}, aero::Vec3{x + 0.3, 0.3, 0.08}};
}

// --------------------------------------------------------------- test meshes

/// One tetrahedron at the corner of the unit cube (quality sqrt(3) - 1, volume 1/6),
/// all four faces marked.
inline const char* const kSingleTetrahedron = R"(NDIME= 3
NELEM= 1
10 0 1 2 3 0
NPOIN= 4
0 0 0 0
1 0 0 1
0 1 0 2
0 0 1 3
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 2
5 0 2 1
5 0 1 3
MARKER_TAG= farfield
MARKER_ELEMS= 2
5 1 2 3
5 0 3 2
)";

/// The unit cube as five tetrahedra: the regular one 0-5-2-7 (quality 1, volume 1/3)
/// and four corner ones (quality sqrt(3) - 1, volume 1/6). Wall: the face z = 0.
inline const char* const kCubeOfFive = R"(NDIME= 3
NELEM= 5
10 0 5 2 7 0
10 1 2 0 5 1
10 3 0 2 7 2
10 4 5 0 7 3
10 6 2 5 7 4
NPOIN= 8
0 0 0 0
1 0 0 1
1 1 0 2
0 1 0 3
0 0 1 4
1 0 1 5
1 1 1 6
0 1 1 7
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 2
5 0 1 2
5 0 2 3
MARKER_TAG= farfield
MARKER_ELEMS= 10
5 4 5 7
5 5 6 7
5 0 1 5
5 0 4 5
5 2 3 7
5 2 6 7
5 0 3 7
5 0 4 7
5 1 2 5
5 2 5 6
)";

/// The same cube with all twelve boundary triangles in "wall" (written in mixed node
/// orders) and an empty "farfield": the wall encloses the fluid.
inline const char* const kCubeWallAround = R"(NDIME= 3
NELEM= 5
10 0 5 2 7
10 1 2 0 5
10 3 0 2 7
10 4 5 0 7
10 6 2 5 7
NPOIN= 8
0 0 0
1 0 0
1 1 0
0 1 0
0 0 1
1 0 1
1 1 1
0 1 1
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 12
5 0 1 2
5 0 3 2
5 4 5 7
5 7 6 5
5 0 1 5
5 0 5 4
5 2 3 7
5 2 6 7
5 0 3 7
5 7 4 0
5 1 2 5
5 2 5 6
MARKER_TAG= farfield
MARKER_ELEMS= 0
)";

/// A unit cube hexahedron (quality 1, volume 1) with a prism roof on top
/// (quality sqrt(2/3), volume 1/4); they share the quadrilateral 4-5-6-7.
inline const char* const kHexWithPrism = R"(NDIME= 3
NELEM= 2
12 0 1 2 3 4 5 6 7 0
13 4 5 8 7 6 9 1
NPOIN= 10
0 0 0 0
1 0 0 1
1 1 0 2
0 1 0 3
0 0 1 4
1 0 1 5
1 1 1 6
0 1 1 7
0.5 0 1.5 8
0.5 1 1.5 9
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 1
9 0 1 2 3
MARKER_TAG= farfield
MARKER_ELEMS= 8
9 0 1 5 4
9 1 2 6 5
9 2 3 7 6
9 3 0 4 7
5 4 5 8
5 7 6 9
9 5 6 9 8
9 8 9 7 4
)";

/// 2D: the unit square as a quadrilateral (quality 1) and the square to its right as
/// two right isosceles triangles (quality 2 (sqrt(2) - 1)); six boundary edges.
inline const char* const kPlanarMixed = R"(NDIME= 2
NELEM= 3
9 0 1 2 3 0
5 1 4 5 1
5 1 5 2 2
NPOIN= 6
0 0 0
1 0 1
1 1 2
0 1 3
2 0 4
2 1 5
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 1
3 3 0
MARKER_TAG= farfield
MARKER_ELEMS= 5
3 0 1
3 1 4
3 4 5
3 5 2
3 2 3
)";

/// kSingleTetrahedron with two nodes swapped: negative volume.
inline const char* const kInvertedTetrahedron = R"(NDIME= 3
NELEM= 1
10 0 2 1 3
NPOIN= 4
0 0 0
1 0 0
0 1 0
0 0 1
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 2
5 0 2 1
5 0 1 3
MARKER_TAG= farfield
MARKER_ELEMS= 2
5 1 2 3
5 0 3 2
)";

/// kSingleTetrahedron with the face 0-3-2 in no marker.
inline const char* const kUnmarkedFace = R"(NDIME= 3
NELEM= 1
10 0 1 2 3
NPOIN= 4
0 0 0
1 0 0
0 1 0
0 0 1
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 2
5 0 2 1
5 0 1 3
MARKER_TAG= farfield
MARKER_ELEMS= 1
5 1 2 3
)";

/// A flat tetrahedron (apex 0.001 above the base): quality far below 0.02.
inline const char* const kFlatTetrahedron = R"(NDIME= 3
NELEM= 1
10 0 1 2 3
NPOIN= 4
0 0 0
1 0 0
0 1 0
0.3 0.3 0.001
NMARK= 2
MARKER_TAG= wall
MARKER_ELEMS= 2
5 0 2 1
5 0 1 3
MARKER_TAG= farfield
MARKER_ELEMS= 2
5 1 2 3
5 0 3 2
)";

/// What Gmsh writes when it could not mesh the volume (keep-going mode).
inline const char* const kEmptyMesh = "NDIME= 3\nNELEM= 0\nNPOIN= 0\nNMARK= 0\n";

/// A work directory with `meshText` as mesh.su2.
inline std::string work_dir_with_mesh(const std::string& name, const std::string& meshText) {
    const std::string dir = fresh_dir(name);
    write_text(aero::join_path(dir, "mesh.su2"), meshText);
    return dir;
}

/// A work directory with the real tiny Gmsh mesh as mesh.su2 (and its gmsh.log if asked).
inline std::string work_dir_with_tiny_mesh(const std::string& name, bool withLog) {
    const std::string dir = fresh_dir(name);
    copy_data_file("su2-tiny/tiny.su2", aero::join_path(dir, "mesh.su2"));
    if (withLog) copy_data_file("su2-tiny/gmsh.log", aero::join_path(dir, "gmsh.log"));
    return dir;
}

inline void write_mesh_inputs(const std::string& dir, double enclosedVolume) {
    write_text(aero::join_path(dir, "mesh-inputs.json"),
               "{\"surface\":{\"enclosedVolume\":" + aero::format_number(enclosedVolume) + "}}");
}

// Facts about tiny.su2, from its header and from an independent Python computation
// (tests/volmesh/reference_values.py: radius ratio via Cramer's rule,
// faces counted with a dictionary, wall volume from the file's own face orientation).
constexpr std::size_t kTinyCells = 4267;
constexpr std::size_t kTinyNodes = 1242;
constexpr std::size_t kTinyWallFaces = 1478;
constexpr std::size_t kTinyFarfieldFaces = 312;
constexpr std::size_t kTinyWallNodes = 741;
constexpr std::size_t kTinyMarkerNodes = 899;
constexpr double kTinyQualityMinimum = 0.06182382927198489;
constexpr double kTinyQualityMean = 0.5106206715520466;
constexpr double kTinyQualityMaximum = 0.9986942836293895;
constexpr double kTinyQualityPercentile1 = 0.13640653404309705;
constexpr std::size_t kTinyPoorCells = 14;
constexpr std::size_t kTinyHistogram[20] = {0,   14,  51,  108, 255, 319, 405, 426, 402, 311,
                                            268, 245, 237, 271, 198, 218, 211, 174, 126, 28};
constexpr double kTinyWallVolume = 0.31861557550404429;
constexpr double kWingStlVolume = 0.326740;  // wing_split.stl, the surface Gmsh meshed
constexpr std::size_t kTinySliceCellsAtHalfChord = 705;
constexpr std::size_t kTinySliceFacesAtHalfChord = 710;

} // namespace volmesh_test
