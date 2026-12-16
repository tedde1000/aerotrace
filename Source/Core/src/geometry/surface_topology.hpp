#pragma once

// Private to the geometry module: triangle classification, the edge table and
// the surface analysis shared by validation, rendering and export.

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <numeric>
#include <vector>

#include "common/math.hpp"
#include "geometry/trimesh.hpp"

namespace aero::geometry_detail {

constexpr std::size_t kNone = static_cast<std::size_t>(-1);

/// Union-find over indices 0..size-1; the smallest index is each set's root.
class DisjointSets {
public:
    explicit DisjointSets(std::size_t size) : parent_(size) {
        std::iota(parent_.begin(), parent_.end(), std::size_t{0});
    }
    std::size_t find(std::size_t item) {
        while (parent_[item] != item) {
            parent_[item] = parent_[parent_[item]];
            item = parent_[item];
        }
        return item;
    }
    void unite(std::size_t a, std::size_t b) {
        a = find(a);
        b = find(b);
        if (a != b) parent_[std::max(a, b)] = std::min(a, b);
    }

private:
    std::vector<std::size_t> parent_;
};

inline Vec3 vertex_of(const TriMesh& mesh, std::uint32_t index) {
    const double* p = &mesh.points[static_cast<std::size_t>(index) * 3];
    return {p[0], p[1], p[2]};
}

inline std::uint32_t corner_vertex(const TriMesh& mesh, std::size_t triangle, int corner) {
    return mesh.triangles[triangle * 3 + static_cast<std::size_t>(corner)];
}

/// Cross product of two edges of the triangle: its direction is the normal given by
/// the vertex order, its length twice the area.
Vec3 area_vector(const TriMesh& mesh, std::size_t triangle);

/// Diagonal of the bounding box of all points (0 for an empty mesh).
double bounding_diagonal(const TriMesh& mesh);

enum class TriangleKind : std::uint8_t { Kept, Degenerate, Duplicate };

struct TriangleClasses {
    std::vector<TriangleKind> kind;  ///< one per triangle
    std::vector<std::size_t> kept;   ///< indices of the kept triangles, ascending
    std::size_t degenerate = 0;
    std::size_t duplicate = 0;
};

/// Degenerate: two equal vertex indices or area <= 1e-12 * diagonal^2. Duplicate:
/// the same three vertices (in any order) as an earlier non-degenerate triangle.
TriangleClasses classify_triangles(const TriMesh& mesh);

struct HalfEdge {
    std::uint32_t low = 0;   ///< smaller vertex index
    std::uint32_t high = 0;  ///< larger vertex index
    std::size_t triangle = 0;
    int corner = 0;          ///< the edge runs from this corner to the next one
    bool forward = false;    ///< traversed from low to high
};

struct EdgeInfo {
    std::uint32_t low = 0;
    std::uint32_t high = 0;
    std::size_t first = 0;      ///< first use in EdgeTable::uses
    std::size_t count = 0;      ///< triangles using the edge
    bool inconsistent = false;  ///< used twice, both times in the same direction
};

struct EdgeTable {
    std::vector<HalfEdge> uses;       ///< sorted by (low, high, triangle)
    std::vector<EdgeInfo> edges;
    std::vector<std::size_t> edgeOf;  ///< per corner (3 * triangle + corner); kNone if not tabled
};

/// Edges of the listed triangles (the others are ignored).
EdgeTable build_edge_table(const TriMesh& mesh, const std::vector<std::size_t>& triangles);

/// The other triangle across the edge that starts at `corner` when exactly two
/// triangles use that edge; kNone otherwise.
std::size_t neighbour(const EdgeTable& table, std::size_t triangle, int corner);

/// Groups of the listed triangles connected through edges they share.
std::size_t count_components(const TriMesh& mesh, const EdgeTable& table,
                             const std::vector<std::size_t>& triangles);

/// Signed volume by the divergence theorem (positive for outward normals).
double signed_volume(const TriMesh& mesh, const std::vector<std::size_t>& triangles);
double surface_area(const TriMesh& mesh, const std::vector<std::size_t>& triangles);

struct SurfaceAnalysis {
    TriangleClasses classes;
    EdgeTable edges;
    GeometryReport report;
};

/// Everything validate_trimesh reports, with the intermediate tables kept.
SurfaceAnalysis analyse_surface(const TriMesh& mesh);

} // namespace aero::geometry_detail
