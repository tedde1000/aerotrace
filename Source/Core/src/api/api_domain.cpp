// C API: the air domain around the placed geometry.
//
// Only this glue calls the geometry module (bounds and projected areas of the
// placed surface); the domain module itself works on plain numbers. Until the
// geometry module is built, CMake compiles this file without linking it.

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "domain/domain.hpp"
#include "geometry/trimesh.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"

namespace {

/// The same computation as in api_meshing.cpp, so the domain a host previews is
/// the one that gets meshed.
aero::DomainInfo domain_of(const aero_geometry* geometry, const aero::Case& value) {
    const aero::Mat4 matrix = aero::placement_matrix(value.geometry);
    double bounds[6];
    aero::placed_bounds(geometry->mesh, matrix, bounds);
    const double frontal = aero::projected_area(geometry->mesh, matrix, aero::ProjectionAxis::X);
    const double planform = aero::projected_area(geometry->mesh, matrix, aero::ProjectionAxis::Z);
    return aero::compute_domain(bounds, frontal, planform, value);
}

} // namespace

extern "C" {

aero_status aero_domain_json(const aero_geometry* geometry, const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::domain_to_json(domain_of(geometry, value))));
    });
}

aero_status aero_domain_render_mesh(const aero_geometry* geometry, const char* case_json,
                                    aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_mesh != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        *out_mesh = aero::make_render_mesh_handle(aero::domain_box_render_mesh(domain_of(geometry, value)));
    });
}

} // extern "C"
