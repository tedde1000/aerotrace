#include "geometry/surface_topology.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace aero::geometry_detail {

namespace {

/// Bounding box of all points; false for an empty mesh.
bool point_bounds(const TriMesh& mesh, double lo[3], double hi[3]) {
    if (mesh.points.empty()) return false;
    for (std::size_t k = 0; k < 3; ++k) lo[k] = hi[k] = mesh.points[k];
    for (std::size_t i = 0; i < mesh.points.size(); i += 3) {
        for (std::size_t k = 0; k < 3; ++k) {
            lo[k] = std::min(lo[k], mesh.points[i + k]);
            hi[k] = std::max(hi[k], mesh.points[i + k]);
        }
    }
    return true;
}

Vec3 bounding_centre(const TriMesh& mesh) {
    double lo[3], hi[3];
    if (!point_bounds(mesh, lo, hi)) return {};
    return {0.5 * (lo[0] + hi[0]), 0.5 * (lo[1] + hi[1]), 0.5 * (lo[2] + hi[2])};
}

} // namespace

Vec3 area_vector(const TriMesh& mesh, std::size_t triangle) {
    const Vec3 a = vertex_of(mesh, corner_vertex(mesh, triangle, 0));
    const Vec3 b = vertex_of(mesh, corner_vertex(mesh, triangle, 1));
    const Vec3 c = vertex_of(mesh, corner_vertex(mesh, triangle, 2));
    return cross(b - a, c - a);
}

double bounding_diagonal(const TriMesh& mesh) {
    double lo[3], hi[3];
    if (!point_bounds(mesh, lo, hi)) return 0.0;
    return norm(Vec3{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]});
}

TriangleClasses classify_triangles(const TriMesh& mesh) {
    const std::size_t count = mesh.triangle_count();
    const double diagonal = bounding_diagonal(mesh);
    const double areaLimit = 1e-12 * diagonal * diagonal;

    TriangleClasses out;
    out.kind.assign(count, TriangleKind::Kept);

    // Sorted vertex triples of the non-degenerate triangles; equal triples after
    // sorting are duplicates of the earliest one.
    std::vector<std::pair<std::array<std::uint32_t, 3>, std::size_t>> keys;
    keys.reserve(count);
    for (std::size_t t = 0; t < count; ++t) {
        std::array<std::uint32_t, 3> v = {corner_vertex(mesh, t, 0), corner_vertex(mesh, t, 1),
                                          corner_vertex(mesh, t, 2)};
        const bool repeated = v[0] == v[1] || v[1] == v[2] || v[0] == v[2];
        if (repeated || 0.5 * norm(area_vector(mesh, t)) <= areaLimit) {
            out.kind[t] = TriangleKind::Degenerate;
            ++out.degenerate;
            continue;
        }
        std::sort(v.begin(), v.end());
        keys.emplace_back(v, t);
    }
    std::sort(keys.begin(), keys.end());
    for (std::size_t i = 1; i < keys.size(); ++i) {
        if (keys[i].first == keys[i - 1].first) {
            out.kind[keys[i].second] = TriangleKind::Duplicate;
            ++out.duplicate;
        }
    }
    for (std::size_t t = 0; t < count; ++t) {
        if (out.kind[t] == TriangleKind::Kept) out.kept.push_back(t);
    }
    return out;
}

EdgeTable build_edge_table(const TriMesh& mesh, const std::vector<std::size_t>& triangles) {
    EdgeTable table;
    table.edgeOf.assign(mesh.triangle_count() * 3, kNone);
    table.uses.reserve(triangles.size() * 3);
    for (const std::size_t t : triangles) {
        for (int c = 0; c < 3; ++c) {
            const std::uint32_t from = corner_vertex(mesh, t, c);
            const std::uint32_t to = corner_vertex(mesh, t, (c + 1) % 3);
            HalfEdge use;
            use.low = std::min(from, to);
            use.high = std::max(from, to);
            use.triangle = t;
            use.corner = c;
            use.forward = from < to;
            table.uses.push_back(use);
        }
    }
    std::sort(table.uses.begin(), table.uses.end(), [](const HalfEdge& a, const HalfEdge& b) {
        if (a.low != b.low) return a.low < b.low;
        if (a.high != b.high) return a.high < b.high;
        if (a.triangle != b.triangle) return a.triangle < b.triangle;
        return a.corner < b.corner;
    });

    for (std::size_t i = 0; i < table.uses.size();) {
        std::size_t j = i + 1;
        while (j < table.uses.size() && table.uses[j].low == table.uses[i].low &&
               table.uses[j].high == table.uses[i].high) {
            ++j;
        }
        EdgeInfo edge;
        edge.low = table.uses[i].low;
        edge.high = table.uses[i].high;
        edge.first = i;
        edge.count = j - i;
        edge.inconsistent = edge.count == 2 && table.uses[i].forward == table.uses[i + 1].forward;
        for (std::size_t k = i; k < j; ++k) {
            table.edgeOf[table.uses[k].triangle * 3 + static_cast<std::size_t>(table.uses[k].corner)] =
                table.edges.size();
        }
        table.edges.push_back(edge);
        i = j;
    }
    return table;
}

std::size_t neighbour(const EdgeTable& table, std::size_t triangle, int corner) {
    const std::size_t e = table.edgeOf[triangle * 3 + static_cast<std::size_t>(corner)];
    if (e == kNone || table.edges[e].count != 2) return kNone;
    const HalfEdge& a = table.uses[table.edges[e].first];
    const HalfEdge& b = table.uses[table.edges[e].first + 1];
    return a.triangle == triangle ? b.triangle : a.triangle;
}

std::size_t count_components(const TriMesh& mesh, const EdgeTable& table,
                             const std::vector<std::size_t>& triangles) {
    DisjointSets sets(mesh.triangle_count());
    for (const EdgeInfo& edge : table.edges) {
        for (std::size_t k = 1; k < edge.count; ++k) {
            sets.unite(table.uses[edge.first].triangle, table.uses[edge.first + k].triangle);
        }
    }
    std::size_t components = 0;
    for (const std::size_t t : triangles) {
        if (sets.find(t) == t) ++components;
    }
    return components;
}

double signed_volume(const TriMesh& mesh, const std::vector<std::size_t>& triangles) {
    // Measured from the box centre: the same for a closed surface, and free of the
    // cancellation that coordinates far from the origin would cause.
    const Vec3 origin = bounding_centre(mesh);
    double sixfold = 0.0;
    for (const std::size_t t : triangles) {
        const Vec3 a = vertex_of(mesh, corner_vertex(mesh, t, 0)) - origin;
        const Vec3 b = vertex_of(mesh, corner_vertex(mesh, t, 1)) - origin;
        const Vec3 c = vertex_of(mesh, corner_vertex(mesh, t, 2)) - origin;
        sixfold += dot(a, cross(b, c));
    }
    return sixfold / 6.0;
}

double surface_area(const TriMesh& mesh, const std::vector<std::size_t>& triangles) {
    double twice = 0.0;
    for (const std::size_t t : triangles) twice += norm(area_vector(mesh, t));
    return 0.5 * twice;
}

} // namespace aero::geometry_detail
