// C API: geometry.

#include <memory>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "geometry/trimesh.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"

namespace {

/// The feature angle that bounds the patches of the exported surface.
constexpr double kFeatureAngleDeg = 40.0;

aero::LoadOptions parse_load_options(const char* optionsJson) {
    aero::LoadOptions options;
    if (optionsJson == nullptr) return options;
    const aero::json value = aero::parse_json(optionsJson, "geometry options");
    const aero::JsonReader reader(value, "options", AERO_ERR_INVALID_ARGUMENT);
    options.weldTolerance = reader.number("weldTolerance", 0.0);
    return options;
}

} // namespace

extern "C" {

aero_status aero_geometry_load(const char* path, const char* options_json, aero_geometry** out_geometry) {
    return aero::api::guard([&] {
        aero::api::require(path != nullptr, "path is null");
        aero::api::require(out_geometry != nullptr, "output geometry is null");
        *out_geometry = nullptr;
        auto geometry = std::make_unique<aero_geometry>();
        geometry->mesh = aero::load_trimesh(path, parse_load_options(options_json));
        *out_geometry = geometry.release();
    });
}

void aero_geometry_release(aero_geometry* geometry) { delete geometry; }

aero_status aero_geometry_info_json(const aero_geometry* geometry, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(out_json != nullptr, "output string is null");
        aero::api::return_string(out_json, aero::dump_json(aero::geometry_info_to_json(geometry->mesh)));
    });
}

aero_status aero_geometry_validate_json(const aero_geometry* geometry, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(out_json != nullptr, "output string is null");
        const aero::GeometryReport report = aero::validate_trimesh(geometry->mesh);
        aero::api::return_string(out_json, aero::dump_json(aero::geometry_report_to_json(report)));
    });
}

aero_status aero_geometry_render_mesh(const aero_geometry* geometry, aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = aero::make_render_mesh_handle(aero::surface_render_mesh(geometry->mesh));
    });
}

aero_status aero_geometry_defect_edges(const aero_geometry* geometry, aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = aero::make_render_mesh_handle(aero::defect_edges_render_mesh(geometry->mesh));
    });
}

aero_status aero_geometry_placed_bounds(const aero_geometry* geometry, const char* case_json,
                                        double out_bounds[6]) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_bounds != nullptr, "output bounds are null");
        const aero::Case value = aero::parse_case(case_json);
        aero::placed_bounds(geometry->mesh, aero::placement_matrix(value.geometry), out_bounds);
    });
}

aero_status aero_geometry_export_stl(const aero_geometry* geometry, const char* case_json, const char* path) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(path != nullptr, "path is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::export_surface_stl(geometry->mesh, aero::placement_matrix(value.geometry), path,
                                 value.mesh.remeshSurface, kFeatureAngleDeg);
    });
}

} // extern "C"
