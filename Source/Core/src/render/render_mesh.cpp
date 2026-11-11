#include "render/render_mesh.hpp"

#include <cmath>
#include <limits>
#include <utility>

#include "common/error.hpp"

namespace aero {

void RenderMesh::add_field(std::string name, std::vector<float> values) {
    if (values.size() != vertex_count()) {
        fail(AERO_ERR_INTERNAL, "render field '" + name + "' has " + std::to_string(values.size()) +
                                    " values for " + std::to_string(vertex_count()) + " vertices");
    }
    if (find_field(name) != nullptr) {
        fail(AERO_ERR_INTERNAL, "render field '" + name + "' added twice");
    }
    RenderField field;
    field.name = std::move(name);
    double minimum = std::numeric_limits<double>::infinity();
    double maximum = -std::numeric_limits<double>::infinity();
    for (const float v : values) {
        if (!std::isfinite(v)) continue;
        if (v < minimum) minimum = v;
        if (v > maximum) maximum = v;
    }
    if (minimum > maximum) {  // no finite value at all
        minimum = 0.0;
        maximum = 0.0;
    }
    field.minimum = minimum;
    field.maximum = maximum;
    field.values = std::move(values);
    fields.push_back(std::move(field));
}

const RenderField* RenderMesh::find_field(const std::string& name) const {
    for (const RenderField& field : fields) {
        if (field.name == name) return &field;
    }
    return nullptr;
}

void RenderMesh::finalize() {
    if (positions.size() % 3 != 0) fail(AERO_ERR_INTERNAL, "render mesh: positions are not xyz triples");
    const std::size_t vertices = vertex_count();
    if (!normals.empty() && normals.size() != positions.size()) {
        fail(AERO_ERR_INTERNAL, "render mesh: normals do not match positions");
    }
    const std::size_t perElement = (primitive == AERO_PRIMITIVE_LINES) ? 2 : 3;
    if (indices.size() % perElement != 0) {
        fail(AERO_ERR_INTERNAL, "render mesh: index count does not match the primitive type");
    }
    if (vertices > std::numeric_limits<std::uint32_t>::max()) {
        fail(AERO_ERR_UNSUPPORTED, "render mesh: more than 2^32 vertices");
    }
    for (const std::uint32_t index : indices) {
        if (index >= vertices) fail(AERO_ERR_INTERNAL, "render mesh: index out of range");
    }
    for (const RenderField& field : fields) {
        if (field.values.size() != vertices) {
            fail(AERO_ERR_INTERNAL, "render mesh: field '" + field.name + "' has the wrong size");
        }
    }

    double lo[3] = {std::numeric_limits<double>::infinity(), std::numeric_limits<double>::infinity(),
                    std::numeric_limits<double>::infinity()};
    double hi[3] = {-lo[0], -lo[1], -lo[2]};
    bool any = false;
    for (std::size_t v = 0; v < vertices; ++v) {
        const float* p = &positions[v * 3];
        if (!std::isfinite(p[0]) || !std::isfinite(p[1]) || !std::isfinite(p[2])) continue;
        any = true;
        for (int axis = 0; axis < 3; ++axis) {
            if (p[axis] < lo[axis]) lo[axis] = p[axis];
            if (p[axis] > hi[axis]) hi[axis] = p[axis];
        }
    }
    for (int axis = 0; axis < 3; ++axis) {
        bounds[axis * 2] = any ? lo[axis] : 0.0;
        bounds[axis * 2 + 1] = any ? hi[axis] : 0.0;
    }
}

RayHit raycast(const RenderMesh& mesh, const double origin[3], const double direction[3]) {
    RayHit best;
    if (mesh.primitive != AERO_PRIMITIVE_TRIANGLES) return best;

    const double length = std::sqrt(direction[0] * direction[0] + direction[1] * direction[1] +
                                    direction[2] * direction[2]);
    if (!(length > 0.0)) return best;
    const double d[3] = {direction[0] / length, direction[1] / length, direction[2] / length};

    double nearest = std::numeric_limits<double>::infinity();
    const std::size_t triangles = mesh.indices.size() / 3;
    for (std::size_t t = 0; t < triangles; ++t) {
        const std::uint32_t ia = mesh.indices[t * 3];
        const std::uint32_t ib = mesh.indices[t * 3 + 1];
        const std::uint32_t ic = mesh.indices[t * 3 + 2];
        const float* a = &mesh.positions[static_cast<std::size_t>(ia) * 3];
        const float* b = &mesh.positions[static_cast<std::size_t>(ib) * 3];
        const float* c = &mesh.positions[static_cast<std::size_t>(ic) * 3];

        // Moeller-Trumbore in double precision.
        const double e1[3] = {double(b[0]) - a[0], double(b[1]) - a[1], double(b[2]) - a[2]};
        const double e2[3] = {double(c[0]) - a[0], double(c[1]) - a[1], double(c[2]) - a[2]};
        const double p[3] = {d[1] * e2[2] - d[2] * e2[1], d[2] * e2[0] - d[0] * e2[2],
                             d[0] * e2[1] - d[1] * e2[0]};
        const double det = e1[0] * p[0] + e1[1] * p[1] + e1[2] * p[2];
        const double scale = std::fabs(e1[0]) + std::fabs(e1[1]) + std::fabs(e1[2]) +
                             std::fabs(e2[0]) + std::fabs(e2[1]) + std::fabs(e2[2]);
        if (std::fabs(det) <= 1e-14 * scale * scale) continue;  // parallel or degenerate
        const double inv = 1.0 / det;
        const double s[3] = {origin[0] - a[0], origin[1] - a[1], origin[2] - a[2]};
        const double u = (s[0] * p[0] + s[1] * p[1] + s[2] * p[2]) * inv;
        if (u < 0.0 || u > 1.0) continue;
        const double q[3] = {s[1] * e1[2] - s[2] * e1[1], s[2] * e1[0] - s[0] * e1[2],
                             s[0] * e1[1] - s[1] * e1[0]};
        const double v = (d[0] * q[0] + d[1] * q[1] + d[2] * q[2]) * inv;
        if (v < 0.0 || u + v > 1.0) continue;
        const double distance = (e2[0] * q[0] + e2[1] * q[1] + e2[2] * q[2]) * inv;
        if (distance <= 0.0 || distance >= nearest) continue;

        nearest = distance;
        best.hit = true;
        best.distance = distance;
        best.vertices[0] = ia;
        best.vertices[1] = ib;
        best.vertices[2] = ic;
        best.weights[0] = 1.0 - u - v;
        best.weights[1] = u;
        best.weights[2] = v;
    }
    return best;
}

aero_render_mesh* make_render_mesh_handle(RenderMesh&& mesh) {
    mesh.finalize();
    return new aero_render_mesh{std::move(mesh)};
}

} // namespace aero
