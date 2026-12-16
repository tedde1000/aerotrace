#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "volmesh/su2_mesh.hpp"

namespace aero {

/// Local node numbers of one face of a cell, ordered so that the right-hand normal
/// points out of a correctly oriented cell (SU2/VTK conventions). The faces of a
/// 2D cell are its edges.
struct LocalFace {
    std::uint8_t count;
    std::uint8_t nodes[4];
};

struct LocalFaces {
    std::uint8_t count;
    LocalFace faces[6];
};

/// Faces of a cell type; count is 0 for types that are not cells.
const LocalFaces& local_faces(std::uint8_t vtkType);

/// A face independent of node order: its sorted node indices, padded with kNoNode.
constexpr std::uint32_t kNoNode = 0xffffffffu;
using FaceKey = std::array<std::uint32_t, 4>;
FaceKey face_key(const std::uint32_t* nodes, std::size_t count);

/// Face `face` (numbered as in local_faces()) of cell `cell`.
struct CellFaceRef {
    std::uint32_t cell;
    std::uint8_t face;
};

/// Global node indices of a cell face in outward order; returns the node count.
std::size_t cell_face_nodes(const Su2Mesh& mesh, CellFaceRef ref, std::uint32_t out[4]);

/// The faces used by exactly one cell, sorted by key, and the number of faces used
/// by more than two cells (which only happens when cells overlap).
struct BoundaryFaces {
    std::vector<FaceKey> keys;
    std::vector<CellFaceRef> faces;  ///< parallel to keys
    std::size_t nonManifoldFaces = 0;

    static constexpr std::size_t npos = static_cast<std::size_t>(-1);
    /// Index of the boundary face with this key, or npos.
    std::size_t find(const FaceKey& key) const;
};

BoundaryFaces find_boundary_faces(const Su2Mesh& mesh);

/// The faces of `cells` that are not shared by two of them.
std::vector<CellFaceRef> outer_faces(const Su2Mesh& mesh, const std::vector<std::uint32_t>& cells);

} // namespace aero
