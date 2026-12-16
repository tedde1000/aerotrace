// Render meshes of a triangle surface: the surface itself and its defective edges.

#include <cmath>
#include <limits>

#include "geometry/surface_topology.hpp"
#include "geometry/trimesh.hpp"

namespace aero {

namespace {

using geometry_detail::area_vector;
using geometry_detail::corner_vertex;
using geometry_detail::vertex_of;

int corner_of(const TriMesh& mesh, std::size_t triangle, std::uint32_t vertex) {
    for (int c = 0; c < 3; ++c) {
        if (corner_vertex(mesh, triangle, c) == vertex) return c;
    }
    return 0;  // unreachable for a triangle that uses the vertex
}

void push_position(RenderMesh& out, const Vec3& p) {
    out.positions.push_back(static_cast<float>(p.x));
    out.positions.push_back(static_cast<float>(p.y));
    out.positions.push_back(static_cast<float>(p.z));
}

} // namespace

RenderMesh surface_render_mesh(const TriMesh& mesh, double creaseAngleDeg) {
    using namespace geometry_detail;
    const TriangleClasses classes = classify_triangles(mesh);
    const EdgeTable table = build_edge_table(mesh, classes.kept);

    // Corners (3 * triangle + corner) that share a vertex are smoothed together when
    // their triangles meet at an edge through that vertex that is not sharper than the
    // crease angle. Each resulting group becomes one render vertex.
    const double cosCrease = std::cos(deg_to_rad(creaseAngleDeg));
    DisjointSets groups(mesh.triangle_count() * 3);
    for (const EdgeInfo& edge : table.edges) {
        if (edge.count != 2 || edge.inconsistent) continue;
        const std::size_t t0 = table.uses[edge.first].triangle;
        const std::size_t t1 = table.uses[edge.first + 1].triangle;
        if (dot(normalized(area_vector(mesh, t0)), normalized(area_vector(mesh, t1))) < cosCrease) continue;
        for (const std::uint32_t v : {edge.low, edge.high}) {
            groups.unite(t0 * 3 + static_cast<std::size_t>(corner_of(mesh, t0, v)),
                         t1 * 3 + static_cast<std::size_t>(corner_of(mesh, t1, v)));
        }
    }

    std::vector<Vec3> normalSum(mesh.triangle_count() * 3);
    for (const std::size_t t : classes.kept) {
        const Vec3 weighted = area_vector(mesh, t);  // area-weighted face normal
        for (std::size_t c = 0; c < 3; ++c) {
            Vec3& sum = normalSum[groups.find(t * 3 + c)];
            sum = sum + weighted;
        }
    }

    RenderMesh out;
    out.primitive = AERO_PRIMITIVE_TRIANGLES;
    constexpr std::uint32_t kUnset = std::numeric_limits<std::uint32_t>::max();
    std::vector<std::uint32_t> renderVertex(mesh.triangle_count() * 3, kUnset);
    for (const std::size_t t : classes.kept) {
        for (int c = 0; c < 3; ++c) {
            const std::size_t root = groups.find(t * 3 + static_cast<std::size_t>(c));
            if (renderVertex[root] == kUnset) {
                renderVertex[root] = static_cast<std::uint32_t>(out.vertex_count());
                push_position(out, vertex_of(mesh, corner_vertex(mesh, t, c)));
                Vec3 n = normalSum[root];
                if (!(norm(n) > 0.0)) n = area_vector(mesh, t);
                n = normalized(n);
                out.normals.insert(out.normals.end(),
                                   {static_cast<float>(n.x), static_cast<float>(n.y), static_cast<float>(n.z)});
            }
            out.indices.push_back(renderVertex[root]);
        }
    }
    out.finalize();
    return out;
}

RenderMesh defect_edges_render_mesh(const TriMesh& mesh) {
    using namespace geometry_detail;
    const TriangleClasses classes = classify_triangles(mesh);
    const EdgeTable table = build_edge_table(mesh, classes.kept);

    RenderMesh out;
    out.primitive = AERO_PRIMITIVE_LINES;
    std::vector<float> kinds;
    for (const EdgeInfo& edge : table.edges) {
        float kind = 0.0f;
        if (edge.count == 1) kind = 1.0f;
        else if (edge.count > 2) kind = 2.0f;
        else if (edge.inconsistent) kind = 3.0f;
        else continue;
        for (const std::uint32_t v : {edge.low, edge.high}) {
            out.indices.push_back(static_cast<std::uint32_t>(out.vertex_count()));
            push_position(out, vertex_of(mesh, v));
            kinds.push_back(kind);
        }
    }
    out.add_field("defectKind", std::move(kinds));
    out.finalize();
    return out;
}

} // namespace aero
