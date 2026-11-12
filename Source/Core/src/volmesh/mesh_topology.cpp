#include "volmesh/mesh_topology.hpp"

#include <algorithm>

namespace aero {

namespace {

// Outward faces for the node orders SU2 accepts without re-orienting
// (CPhysicalGeometry::Check_IntElem_Orientation): a tetrahedron's face 0-1-2 points
// towards node 3; a hexahedron's base 0-1-2-3 and a pyramid's base point towards
// the top; a prism's triangle 0-1-2 points away from triangle 3-4-5.
constexpr LocalFaces kNoFaces = {0, {}};
constexpr LocalFaces kTriangleEdges = {3, {{2, {0, 1}}, {2, {1, 2}}, {2, {2, 0}}}};
constexpr LocalFaces kQuadrilateralEdges = {4, {{2, {0, 1}}, {2, {1, 2}}, {2, {2, 3}}, {2, {3, 0}}}};
constexpr LocalFaces kTetrahedronFaces = {
    4, {{3, {0, 2, 1}}, {3, {0, 1, 3}}, {3, {1, 2, 3}}, {3, {0, 3, 2}}}};
constexpr LocalFaces kHexahedronFaces = {6,
                                         {{4, {0, 3, 2, 1}},
                                          {4, {4, 5, 6, 7}},
                                          {4, {0, 1, 5, 4}},
                                          {4, {1, 2, 6, 5}},
                                          {4, {2, 3, 7, 6}},
                                          {4, {3, 0, 4, 7}}}};
constexpr LocalFaces kPrismFaces = {
    5, {{3, {0, 1, 2}}, {3, {3, 5, 4}}, {4, {0, 3, 4, 1}}, {4, {1, 4, 5, 2}}, {4, {2, 5, 3, 0}}}};
constexpr LocalFaces kPyramidFaces = {
    5, {{4, {0, 3, 2, 1}}, {3, {0, 1, 4}}, {3, {1, 2, 4}}, {3, {2, 3, 4}}, {3, {3, 0, 4}}}};

struct FaceEntry {
    FaceKey key;
    CellFaceRef ref;
};

void append_faces(const Su2Mesh& mesh, std::uint32_t cell, std::vector<FaceEntry>& entries) {
    const LocalFaces& faces = local_faces(mesh.cells.types[cell]);
    for (std::uint8_t f = 0; f < faces.count; ++f) {
        const CellFaceRef ref{cell, f};
        std::uint32_t nodes[4];
        const std::size_t count = cell_face_nodes(mesh, ref, nodes);
        entries.push_back({face_key(nodes, count), ref});
    }
}

void sort_by_key(std::vector<FaceEntry>& entries) {
    std::sort(entries.begin(), entries.end(),
              [](const FaceEntry& a, const FaceEntry& b) { return a.key < b.key; });
}

/// Calls `visit(first, count)` for every run of entries with the same key.
template <class Visit>
void for_each_group(const std::vector<FaceEntry>& entries, Visit&& visit) {
    std::size_t first = 0;
    while (first < entries.size()) {
        std::size_t last = first + 1;
        while (last < entries.size() && entries[last].key == entries[first].key) ++last;
        visit(first, last - first);
        first = last;
    }
}

} // namespace

const LocalFaces& local_faces(std::uint8_t vtkType) {
    switch (vtkType) {
        case kVtkTriangle: return kTriangleEdges;
        case kVtkQuadrilateral: return kQuadrilateralEdges;
        case kVtkTetrahedron: return kTetrahedronFaces;
        case kVtkHexahedron: return kHexahedronFaces;
        case kVtkPrism: return kPrismFaces;
        case kVtkPyramid: return kPyramidFaces;
        default: return kNoFaces;
    }
}

FaceKey face_key(const std::uint32_t* nodes, std::size_t count) {
    FaceKey key = {kNoNode, kNoNode, kNoNode, kNoNode};
    for (std::size_t k = 0; k < count && k < 4; ++k) key[k] = nodes[k];
    std::sort(key.begin(), key.end());
    return key;
}

std::size_t cell_face_nodes(const Su2Mesh& mesh, CellFaceRef ref, std::uint32_t out[4]) {
    const LocalFace& face = local_faces(mesh.cells.types[ref.cell]).faces[ref.face];
    const std::uint32_t* cellNodes = mesh.cells.element_nodes(ref.cell);
    for (std::uint8_t k = 0; k < face.count; ++k) out[k] = cellNodes[face.nodes[k]];
    return face.count;
}

std::size_t BoundaryFaces::find(const FaceKey& key) const {
    const auto it = std::lower_bound(keys.begin(), keys.end(), key);
    if (it == keys.end() || *it != key) return npos;
    return static_cast<std::size_t>(it - keys.begin());
}

BoundaryFaces find_boundary_faces(const Su2Mesh& mesh) {
    std::size_t faceCount = 0;
    for (const std::uint8_t type : mesh.cells.types) faceCount += local_faces(type).count;
    std::vector<FaceEntry> entries;
    entries.reserve(faceCount);
    for (std::size_t c = 0; c < mesh.cell_count(); ++c) {
        append_faces(mesh, static_cast<std::uint32_t>(c), entries);
    }
    sort_by_key(entries);
    BoundaryFaces result;
    for_each_group(entries, [&](std::size_t first, std::size_t count) {
        if (count == 1) {
            result.keys.push_back(entries[first].key);
            result.faces.push_back(entries[first].ref);
        } else if (count > 2) {
            ++result.nonManifoldFaces;
        }
    });
    return result;
}

std::vector<CellFaceRef> outer_faces(const Su2Mesh& mesh, const std::vector<std::uint32_t>& cells) {
    std::vector<FaceEntry> entries;
    entries.reserve(cells.size() * 6);
    for (const std::uint32_t cell : cells) append_faces(mesh, cell, entries);
    sort_by_key(entries);
    std::vector<CellFaceRef> result;
    for_each_group(entries, [&](std::size_t first, std::size_t count) {
        if (count == 1) result.push_back(entries[first].ref);
    });
    // Back to cell order, so that each cell's faces are drawn together.
    std::sort(result.begin(), result.end(), [](const CellFaceRef& a, const CellFaceRef& b) {
        return a.cell != b.cell ? a.cell < b.cell : a.face < b.face;
    });
    return result;
}

} // namespace aero
