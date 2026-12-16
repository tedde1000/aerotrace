// C API: render meshes.

#include "aerocore.h"
#include "common/api_support.hpp"
#include "render/render_mesh.hpp"

namespace {

void fill_field_view(const aero::RenderField& field, aero_field_view* out) {
    out->name = field.name.c_str();
    out->values = field.values.empty() ? nullptr : field.values.data();
    out->count = field.values.size();
    out->minimum = field.minimum;
    out->maximum = field.maximum;
}

} // namespace

extern "C" {

void aero_render_mesh_release(aero_render_mesh* mesh) { delete mesh; }

aero_status aero_render_mesh_get_view(const aero_render_mesh* mesh, aero_mesh_view* out_view) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "render mesh is null");
        aero::api::require(out_view != nullptr, "output view is null");
        const aero::RenderMesh& m = mesh->mesh;
        out_view->positions = m.positions.empty() ? nullptr : m.positions.data();
        out_view->normals = m.normals.empty() ? nullptr : m.normals.data();
        out_view->vertex_count = m.vertex_count();
        out_view->indices = m.indices.empty() ? nullptr : m.indices.data();
        out_view->index_count = m.indices.size();
        out_view->primitive = m.primitive;
        for (int i = 0; i < 6; ++i) out_view->bounds[i] = m.bounds[i];
    });
}

int32_t aero_render_mesh_field_count(const aero_render_mesh* mesh) {
    return mesh == nullptr ? 0 : static_cast<int32_t>(mesh->mesh.fields.size());
}

aero_status aero_render_mesh_get_field(const aero_render_mesh* mesh, int32_t index,
                                       aero_field_view* out_field) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "render mesh is null");
        aero::api::require(out_field != nullptr, "output field is null");
        if (index < 0 || static_cast<std::size_t>(index) >= mesh->mesh.fields.size()) {
            aero::fail(AERO_ERR_INVALID_ARGUMENT, "field index out of range");
        }
        fill_field_view(mesh->mesh.fields[static_cast<std::size_t>(index)], out_field);
    });
}

aero_status aero_render_mesh_find_field(const aero_render_mesh* mesh, const char* name,
                                        aero_field_view* out_field) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "render mesh is null");
        aero::api::require(name != nullptr, "field name is null");
        aero::api::require(out_field != nullptr, "output field is null");
        const aero::RenderField* field = mesh->mesh.find_field(name);
        if (field == nullptr) {
            aero::fail(AERO_ERR_NOT_FOUND, std::string("no field named '") + name + "'");
        }
        fill_field_view(*field, out_field);
    });
}

aero_status aero_render_mesh_raycast(const aero_render_mesh* mesh, const double origin[3],
                                     const double direction[3], int32_t* out_hit,
                                     double* out_distance, uint32_t out_vertices[3],
                                     double out_weights[3]) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "render mesh is null");
        aero::api::require(origin != nullptr && direction != nullptr, "ray is null");
        aero::api::require(out_hit != nullptr, "output hit flag is null");
        const aero::RayHit hit = aero::raycast(mesh->mesh, origin, direction);
        *out_hit = hit.hit ? 1 : 0;
        if (out_distance != nullptr) *out_distance = hit.distance;
        for (int i = 0; i < 3; ++i) {
            if (out_vertices != nullptr) out_vertices[i] = hit.vertices[i];
            if (out_weights != nullptr) out_weights[i] = hit.weights[i];
        }
    });
}

} // extern "C"
