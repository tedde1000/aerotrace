#pragma once

// Private to the geometry module: the division of a surface into patches bounded by
// sharp edges. Gmsh keeps a sharp edge when re-meshing only if it separates two
// patches, so every sharp edge should end up between two different patches.

#include <array>
#include <cstddef>
#include <vector>

#include "common/math.hpp"
#include "geometry/trimesh.hpp"

namespace aero::geometry_detail {

struct PatchPartition {
    std::vector<std::size_t> patchOf;      ///< per triangle; patch 0 has the largest area
    std::size_t patches = 0;
    std::size_t sharpEdges = 0;            ///< edges whose normals differ by more than the angle
    std::size_t unresolvedSharpEdges = 0;  ///< sharp edges with the same patch on both sides
};

/// `surface` must contain no degenerate or duplicate triangles. (a) A manifold edge is
/// sharp when its two triangle normals differ by more than `featureAngleDeg`. (b)
/// Triangles are flood-filled across non-sharp edges into regions. (c) A region is
/// acceptable when no sharp edge has it on both sides and it has a border edge (it is
/// not a closed surface on its own). Unacceptable regions are split by the sign of
/// n . a (a: principal axis of the area-weighted covariance of their normals), then
/// re-filled within each half; at most three rounds.
PatchPartition feature_patches(const TriMesh& surface, double featureAngleDeg);

/// Unit eigenvector of the largest eigenvalue of a symmetric 3x3 matrix (row-major),
/// by Jacobi rotations.
Vec3 principal_axis(const std::array<double, 9>& matrix);

} // namespace aero::geometry_detail
