#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

#include "common/math.hpp"
#include "volmesh/su2_mesh.hpp"

namespace aero {

/// Signed volume of a 3D cell, or signed area in the xy plane of a 2D cell, for the
/// node orders SU2 accepts without re-orienting; not positive means inverted.
/// Faces of hexahedra, prisms and pyramids are split into triangles about their
/// centroid, which is exact for planar faces.
double cell_signed_measure(std::uint8_t vtkType, const Vec3* points);

/// 3 * inradius / circumradius: 1 for the regular tetrahedron, towards 0 for slivers,
/// 0 when the signed volume is not positive.
double tetrahedron_radius_ratio(const Vec3* points);

/// 2 * inradius / circumradius in the xy plane: 1 for the equilateral triangle,
/// 0 when the signed area is not positive.
double triangle_radius_ratio(const Vec3* points);

/// Minimum over the corners of the scaled Jacobian (the determinant of a corner's
/// edge vectors divided by the product of their lengths), clamped to [0, 1].
/// Normalised as in the Verdict library so that the ideal cell scores 1: x 2/sqrt(3)
/// for prisms (equilateral triangles), x sqrt(2) for pyramids (only the four base
/// corners; equilateral side triangles). For hexahedra, prisms, pyramids and
/// quadrilaterals; 0 for other types.
double scaled_jacobian(std::uint8_t vtkType, const Vec3* points);

/// Radius ratio for tetrahedra and triangles, scaled Jacobian otherwise; 0 when the
/// cell is inverted.
double cell_quality(std::uint8_t vtkType, const Vec3* points);

struct CellQuality {
    std::vector<double> values;         ///< per cell, in [0, 1]
    std::size_t invertedCells = 0;      ///< signed volume (area in 2D) not positive
    std::size_t firstInvertedCell = 0;  ///< meaningful when invertedCells > 0
    bool allSimplices = true;           ///< every cell is a tetrahedron or a triangle
};

CellQuality assess_cells(const Su2Mesh& mesh);

} // namespace aero
