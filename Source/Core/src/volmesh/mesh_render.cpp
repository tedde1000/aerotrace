#include "volmesh/mesh_render.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>

#include "common/error.hpp"
#include "volmesh/mesh_topology.hpp"

namespace aero {

namespace {

void push_position(RenderMesh& mesh, const Vec3& p) {
    mesh.positions.push_back(static_cast<float>(p.x));
    mesh.positions.push_back(static_cast<float>(p.y));
    mesh.positions.push_back(static_cast<float>(p.z));
}

void push_normal(RenderMesh& mesh, const Vec3& n) {
    mesh.normals.push_back(static_cast<float>(n.x));
    mesh.normals.push_back(static_cast<float>(n.y));
    mesh.normals.push_back(static_cast<float>(n.z));
}

bool is_finite(const Vec3& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }

/// Builds a render mesh on the nodes a set of faces uses, one vertex per node.
class SharedVertexBuilder {
public:
    explicit SharedVertexBuilder(const Su2Mesh& mesh)
        : mesh_(mesh), vertexOfNode_(mesh.node_count(), kNoNode) {}

    void add_line(std::uint32_t a, std::uint32_t b) {
        result_.indices.push_back(vertex(a));
        result_.indices.push_back(vertex(b));
    }

    /// Adds the triangle and its area vector to the normals of its vertices.
    void add_triangle(std::uint32_t a, std::uint32_t b, std::uint32_t c) {
        const std::uint32_t corners[3] = {vertex(a), vertex(b), vertex(c)};
        const Vec3 areaVector = cross(mesh_.node(b) - mesh_.node(a), mesh_.node(c) - mesh_.node(a));
        for (const std::uint32_t v : corners) {
            result_.indices.push_back(v);
            normalSums_[v] = normalSums_[v] + areaVector;
        }
    }

    RenderMesh finish(aero_primitive primitive) {
        result_.primitive = primitive;
        if (primitive == AERO_PRIMITIVE_TRIANGLES) {
            for (const Vec3& sum : normalSums_) push_normal(result_, normalized(sum));
        }
        result_.finalize();
        return std::move(result_);
    }

private:
    std::uint32_t vertex(std::uint32_t node) {
        std::uint32_t& v = vertexOfNode_[node];
        if (v == kNoNode) {
            v = static_cast<std::uint32_t>(result_.vertex_count());
            push_position(result_, mesh_.node(node));
            normalSums_.push_back(Vec3{});
        }
        return v;
    }

    const Su2Mesh& mesh_;
    std::vector<std::uint32_t> vertexOfNode_;
    std::vector<Vec3> normalSums_;
    RenderMesh result_;
};

Vec3 cell_center(const Su2Mesh& mesh, std::uint32_t cell) {
    const std::uint32_t* nodes = mesh.cells.element_nodes(cell);
    const std::size_t count = mesh.cells.node_count(cell);
    Vec3 sum;
    for (std::size_t k = 0; k < count; ++k) sum = sum + mesh.node(nodes[k]);
    return sum * (1.0 / static_cast<double>(count));
}

bool crosses_plane(const Su2Mesh& mesh, std::uint32_t cell, const Vec3& origin, const Vec3& unitNormal) {
    const std::uint32_t* nodes = mesh.cells.element_nodes(cell);
    const std::size_t count = mesh.cells.node_count(cell);
    bool behind = false;
    bool inFront = false;
    for (std::size_t k = 0; k < count; ++k) {
        const double distance = dot(mesh.node(nodes[k]) - origin, unitNormal);
        if (distance <= 0.0) behind = true;
        if (distance > 0.0) inFront = true;
    }
    return behind && inFront;
}

} // namespace

RenderMesh boundary_render_mesh(const Su2Mesh& mesh, const std::string* marker) {
    std::vector<const Su2Marker*> selected;
    if (marker == nullptr) {
        for (const Su2Marker& m : mesh.markers) selected.push_back(&m);
    } else {
        const Su2Marker* found = mesh.find_marker(*marker);
        if (found == nullptr) {
            fail(AERO_ERR_NOT_FOUND, "The mesh has no marker named '" + *marker +
                                         "'; its markers are: " + mesh.marker_names() + ".");
        }
        selected.push_back(found);
    }
    const bool lines = mesh.dimension == 2;
    SharedVertexBuilder builder(mesh);
    for (const Su2Marker* m : selected) {
        const ElementList& faces = m->faces;
        for (std::size_t f = 0; f < faces.size(); ++f) {
            const std::uint32_t* nodes = faces.element_nodes(f);
            if (lines) {
                builder.add_line(nodes[0], nodes[1]);
                continue;
            }
            builder.add_triangle(nodes[0], nodes[1], nodes[2]);
            if (faces.node_count(f) == 4) builder.add_triangle(nodes[0], nodes[2], nodes[3]);
        }
    }
    return builder.finish(lines ? AERO_PRIMITIVE_LINES : AERO_PRIMITIVE_TRIANGLES);
}

RenderMesh slice_render_mesh(const Su2Mesh& mesh, const std::vector<float>& cellQuality,
                             const double origin[3], const double normal[3]) {
    if (mesh.dimension != 3) {
        fail(AERO_ERR_UNSUPPORTED, "A slice needs a 3-dimensional mesh; this mesh is " +
                                       std::to_string(mesh.dimension) + "-dimensional.");
    }
    if (cellQuality.size() != mesh.cell_count()) {
        fail(AERO_ERR_INVALID_ARGUMENT, "slice: " + std::to_string(cellQuality.size()) +
                                            " quality values were given for " +
                                            std::to_string(mesh.cell_count()) + " cells.");
    }
    const Vec3 planeOrigin{origin[0], origin[1], origin[2]};
    const Vec3 planeNormal{normal[0], normal[1], normal[2]};
    if (!is_finite(planeOrigin) || !is_finite(planeNormal)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The slice plane's origin and normal must be finite numbers.");
    }
    // Scaled by its largest component first, so that tiny or huge normals neither
    // underflow nor overflow.
    const double largest = std::max({std::abs(planeNormal.x), std::abs(planeNormal.y), std::abs(planeNormal.z)});
    if (!(largest > 0.0)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The slice plane's normal must not be the zero vector.");
    }
    const Vec3 scaledNormal = planeNormal * (1.0 / largest);
    const Vec3 unitNormal = scaledNormal * (1.0 / norm(scaledNormal));

    std::vector<std::uint32_t> crossed;
    for (std::size_t c = 0; c < mesh.cell_count(); ++c) {
        const auto cell = static_cast<std::uint32_t>(c);
        if (crosses_plane(mesh, cell, planeOrigin, unitNormal)) crossed.push_back(cell);
    }
    const std::vector<CellFaceRef> faces = outer_faces(mesh, crossed);

    RenderMesh result;
    std::vector<float> quality;
    result.positions.reserve(faces.size() * 12);
    result.normals.reserve(faces.size() * 12);
    quality.reserve(faces.size() * 4);
    std::uint32_t centerCell = kNoNode;
    Vec3 center;
    for (const CellFaceRef& ref : faces) {
        if (ref.cell != centerCell) {
            centerCell = ref.cell;
            center = cell_center(mesh, ref.cell);
        }
        std::uint32_t nodes[4];
        const std::size_t count = cell_face_nodes(mesh, ref, nodes);
        Vec3 p[4];
        Vec3 faceCenter;
        for (std::size_t k = 0; k < count; ++k) {
            p[k] = mesh.node(nodes[k]);
            faceCenter = faceCenter + p[k];
        }
        faceCenter = faceCenter * (1.0 / static_cast<double>(count));
        Vec3 faceNormal = count == 3 ? cross(p[1] - p[0], p[2] - p[0]) : cross(p[2] - p[0], p[3] - p[1]);
        // Out of the cell whatever the node order, so that inverted cells look right too.
        const bool flip = dot(faceNormal, faceCenter - center) < 0.0;
        if (flip) faceNormal = faceNormal * -1.0;
        const Vec3 unitFaceNormal = normalized(faceNormal);
        const auto base = static_cast<std::uint32_t>(result.vertex_count());
        for (std::size_t k = 0; k < count; ++k) {
            push_position(result, p[k]);
            push_normal(result, unitFaceNormal);
            quality.push_back(cellQuality[ref.cell]);
        }
        const std::uint32_t second = flip ? 2 : 1;
        const std::uint32_t third = flip ? 1 : 2;
        result.indices.insert(result.indices.end(), {base, base + second, base + third});
        if (count == 4) {
            const std::uint32_t fourth = flip ? 2 : 3;
            const std::uint32_t fifth = flip ? 3 : 2;
            result.indices.insert(result.indices.end(), {base, base + fifth, base + fourth});
        }
    }
    result.add_field("quality", std::move(quality));
    result.finalize();
    return result;
}

} // namespace aero
