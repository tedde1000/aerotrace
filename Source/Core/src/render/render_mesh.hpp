#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "aerocore.h"

namespace aero {

/// One float per vertex, with the range over its finite values.
struct RenderField {
    std::string name;
    std::vector<float> values;
    double minimum = 0.0;
    double maximum = 0.0;
};

/// What the core hands to a renderer: triangles or line segments with optional
/// normals and any number of named per-vertex scalars. Fill the vectors, add the
/// fields, then call finalize() once (or use make_render_mesh_handle, which does).
struct RenderMesh {
    std::vector<float> positions;        ///< x, y, z per vertex
    std::vector<float> normals;          ///< x, y, z per vertex, or empty
    std::vector<std::uint32_t> indices;  ///< 3 per triangle or 2 per segment
    aero_primitive primitive = AERO_PRIMITIVE_TRIANGLES;
    double bounds[6] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
    std::vector<RenderField> fields;

    std::size_t vertex_count() const { return positions.size() / 3; }

    /// Adds a field and computes its range. Throws if the size does not match
    /// the vertex count or the name is already used.
    void add_field(std::string name, std::vector<float> values);
    const RenderField* find_field(const std::string& name) const;

    /// Validates array sizes and index ranges and computes the bounds.
    /// Throws Error(AERO_ERR_INTERNAL) on inconsistent data.
    void finalize();
};

struct RayHit {
    bool hit = false;
    double distance = 0.0;
    std::uint32_t vertices[3] = {0, 0, 0};
    double weights[3] = {0.0, 0.0, 0.0};
};

/// Nearest intersection of a ray with a triangle mesh (both sides count).
/// Line meshes never hit. The direction need not be normalised; the distance is
/// measured in units of the normalised direction.
RayHit raycast(const RenderMesh& mesh, const double origin[3], const double direction[3]);

} // namespace aero

/// The opaque handle of the C API.
struct aero_render_mesh {
    aero::RenderMesh mesh;
};

namespace aero {

/// Finalizes `mesh` and moves it into a handle owned by the caller
/// (released with aero_render_mesh_release).
aero_render_mesh* make_render_mesh_handle(RenderMesh&& mesh);

} // namespace aero
