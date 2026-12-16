#include "volmesh/quality.hpp"

#include <algorithm>
#include <cmath>

#include "volmesh/mesh_topology.hpp"

namespace aero {

namespace {

double triple(const Vec3& a, const Vec3& b, const Vec3& c) { return dot(a, cross(b, c)); }

double cross_z(const Vec3& a, const Vec3& b) { return a.x * b.y - a.y * b.x; }

double clamp_unit(double value) {
    if (!(value > 0.0)) return 0.0;  // also NaN
    return value < 1.0 ? value : 1.0;
}

/// Volume of a polyhedron from its outward faces, split into triangles about the
/// face centroids and joined to the cell centroid.
double polyhedron_volume(std::uint8_t vtkType, const Vec3* p) {
    const int nodeCount = element_node_count(vtkType);
    Vec3 center;
    for (int k = 0; k < nodeCount; ++k) center = center + p[k];
    center = center * (1.0 / nodeCount);
    const LocalFaces& faces = local_faces(vtkType);
    double sixVolume = 0.0;
    for (std::uint8_t f = 0; f < faces.count; ++f) {
        const LocalFace& face = faces.faces[f];
        if (face.count == 3) {
            sixVolume += triple(p[face.nodes[0]] - center, p[face.nodes[1]] - center, p[face.nodes[2]] - center);
            continue;
        }
        Vec3 faceCenter;
        for (int k = 0; k < face.count; ++k) faceCenter = faceCenter + p[face.nodes[k]];
        faceCenter = faceCenter * (1.0 / face.count);
        for (int k = 0; k < face.count; ++k) {
            const Vec3& a = p[face.nodes[k]];
            const Vec3& b = p[face.nodes[(k + 1) % face.count]];
            sixVolume += triple(a - center, b - center, faceCenter - center);
        }
    }
    return sixVolume / 6.0;
}

/// det(a - corner, b - corner, c - corner) / (|a - corner| |b - corner| |c - corner|).
double corner_jacobian(const Vec3& corner, const Vec3& a, const Vec3& b, const Vec3& c) {
    const Vec3 e1 = a - corner, e2 = b - corner, e3 = c - corner;
    const double lengths = norm(e1) * norm(e2) * norm(e3);
    return lengths > 0.0 ? triple(e1, e2, e3) / lengths : 0.0;
}

// Corner neighbours in the order that gives a positive determinant for a correctly
// oriented cell (same conventions as local_faces()).
constexpr int kHexCorners[8][4] = {{0, 1, 3, 4}, {1, 2, 0, 5}, {2, 3, 1, 6}, {3, 0, 2, 7},
                                   {4, 7, 5, 0}, {5, 4, 6, 1}, {6, 5, 7, 2}, {7, 6, 4, 3}};
constexpr int kPrismCorners[6][4] = {{0, 2, 1, 3}, {1, 0, 2, 4}, {2, 1, 0, 5},
                                     {3, 4, 5, 0}, {4, 5, 3, 1}, {5, 3, 4, 2}};
constexpr int kPyramidCorners[4][4] = {{0, 1, 3, 4}, {1, 2, 0, 4}, {2, 3, 1, 4}, {3, 0, 2, 4}};

template <std::size_t N>
double minimum_corner_jacobian(const int (&corners)[N][4], const Vec3* p) {
    double minimum = 1.0e300;
    for (const auto& corner : corners) {
        minimum = std::min(minimum, corner_jacobian(p[corner[0]], p[corner[1]], p[corner[2]], p[corner[3]]));
    }
    return minimum;
}

double quadrilateral_scaled_jacobian(const Vec3* p) {
    double minimum = 1.0e300;
    for (int k = 0; k < 4; ++k) {
        const Vec3 next = p[(k + 1) % 4] - p[k];
        const Vec3 previous = p[(k + 3) % 4] - p[k];
        const double lengths = norm(next) * norm(previous);
        minimum = std::min(minimum, lengths > 0.0 ? cross_z(next, previous) / lengths : 0.0);
    }
    return minimum;
}

} // namespace

double cell_signed_measure(std::uint8_t vtkType, const Vec3* p) {
    switch (vtkType) {
        case kVtkTriangle: return 0.5 * cross_z(p[1] - p[0], p[2] - p[0]);
        case kVtkQuadrilateral: return 0.5 * cross_z(p[2] - p[0], p[3] - p[1]);
        case kVtkTetrahedron: return triple(p[1] - p[0], p[2] - p[0], p[3] - p[0]) / 6.0;
        case kVtkHexahedron:
        case kVtkPrism:
        case kVtkPyramid: return polyhedron_volume(vtkType, p);
        default: return 0.0;
    }
}

double tetrahedron_radius_ratio(const Vec3* p) {
    const Vec3 a = p[1] - p[0], b = p[2] - p[0], c = p[3] - p[0];
    const double sixVolume = triple(a, b, c);
    if (!(sixVolume > 0.0)) return 0.0;
    const double twiceArea = norm(cross(a, b)) + norm(cross(a, c)) + norm(cross(b, c)) +
                             norm(cross(b - a, c - a));
    const double inradius = sixVolume / twiceArea;  // 3 V / A
    const Vec3 toCircumcenter =
        (cross(b, c) * dot(a, a) + cross(c, a) * dot(b, b) + cross(a, b) * dot(c, c)) * (1.0 / (2.0 * sixVolume));
    return clamp_unit(3.0 * inradius / norm(toCircumcenter));
}

double triangle_radius_ratio(const Vec3* p) {
    const double area = 0.5 * cross_z(p[1] - p[0], p[2] - p[0]);
    if (!(area > 0.0)) return 0.0;
    const double la = norm(p[2] - p[1]), lb = norm(p[0] - p[2]), lc = norm(p[1] - p[0]);
    const double semiPerimeter = 0.5 * (la + lb + lc);
    // (2 r / R) with r = A / s and R = la lb lc / (4 A).
    return clamp_unit(8.0 * area * area / (semiPerimeter * la * lb * lc));
}

double scaled_jacobian(std::uint8_t vtkType, const Vec3* p) {
    switch (vtkType) {
        case kVtkHexahedron: return clamp_unit(minimum_corner_jacobian(kHexCorners, p));
        case kVtkPrism: return clamp_unit(minimum_corner_jacobian(kPrismCorners, p) * 2.0 / std::sqrt(3.0));
        case kVtkPyramid: return clamp_unit(minimum_corner_jacobian(kPyramidCorners, p) * std::sqrt(2.0));
        case kVtkQuadrilateral: return clamp_unit(quadrilateral_scaled_jacobian(p));
        default: return 0.0;
    }
}

double cell_quality(std::uint8_t vtkType, const Vec3* p) {
    if (!(cell_signed_measure(vtkType, p) > 0.0)) return 0.0;
    switch (vtkType) {
        case kVtkTetrahedron: return tetrahedron_radius_ratio(p);
        case kVtkTriangle: return triangle_radius_ratio(p);
        default: return scaled_jacobian(vtkType, p);
    }
}

CellQuality assess_cells(const Su2Mesh& mesh) {
    CellQuality result;
    const std::size_t cellCount = mesh.cell_count();
    result.values.resize(cellCount);
    Vec3 points[8];
    for (std::size_t c = 0; c < cellCount; ++c) {
        const std::uint8_t type = mesh.cells.types[c];
        const std::uint32_t* nodes = mesh.cells.element_nodes(c);
        const std::size_t count = mesh.cells.node_count(c);
        for (std::size_t k = 0; k < count && k < 8; ++k) points[k] = mesh.node(nodes[k]);
        if (!is_simplex(type)) result.allSimplices = false;
        if (!(cell_signed_measure(type, points) > 0.0)) {
            if (result.invertedCells == 0) result.firstInvertedCell = c;
            ++result.invertedCells;
            result.values[c] = 0.0;
            continue;
        }
        result.values[c] = cell_quality(type, points);
    }
    return result;
}

} // namespace aero
