// C API: the air domain around the geometry, in the model frame (D-032).
//
// Only the glue calls the geometry module (bounds and projected areas through
// api/model_domain.hpp); the domain module itself works on plain numbers.

#include "aerocore.h"
#include "api/model_domain.hpp"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "domain/domain.hpp"
#include "geometry/trimesh.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"

extern "C" {

aero_status aero_domain_json(const aero_geometry* geometry, const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::domain_to_json(aero::api::model_domain(geometry, value))));
    });
}

aero_status aero_domain_render_mesh(const aero_geometry* geometry, const char* case_json,
                                    aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_mesh != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        *out_mesh = aero::make_render_mesh_handle(aero::domain_box_render_mesh(aero::api::model_domain(geometry, value)));
    });
}

} // extern "C"
