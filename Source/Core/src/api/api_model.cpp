// C API: case model.

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "common/error.hpp"
#include "common/files.hpp"
#include "model/case.hpp"
#include "model/run_frame.hpp"

extern "C" {

aero_status aero_capabilities_json(char** out_json) {
    return aero::api::guard([&] {
        aero::api::return_string(out_json, aero::dump_json(aero::capabilities_json()));
    });
}

aero_status aero_case_default_json(char** out_json) {
    return aero::api::guard([&] {
        aero::api::return_string(out_json, aero::dump_json(aero::case_to_json(aero::default_case())));
    });
}

aero_status aero_case_normalize_json(const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::case_to_json(value)));
    });
}

aero_status aero_case_validate_json(const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json,
                                 aero::dump_json(aero::issues_to_json(aero::validate_case(value))));
    });
}

aero_status aero_case_derived_json(const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        const aero::Case value = aero::parse_case(case_json);
        const aero::FlowState state = aero::flow_state(value);
        aero::api::return_string(out_json, aero::dump_json(aero::flow_state_to_json(value, state)));
    });
}

aero_status aero_case_placement_matrix(const char* case_json, double out_matrix[16]) {
    return aero::api::guard([&] {
        aero::api::require(out_matrix != nullptr, "output matrix is null");
        const aero::Case value = aero::parse_case(case_json);
        const aero::Mat4 matrix = aero::placement_matrix(value.geometry);
        for (std::size_t i = 0; i < 16; ++i) out_matrix[i] = matrix.m[i];
    });
}

aero_status aero_case_mesh_to_wind_matrix(const char* case_json, const char* mesh_dir, double out_matrix[16]) {
    return aero::api::guard([&] {
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_matrix != nullptr, "output matrix is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::Mat4 matrix = aero::mesh_to_wind_matrix(value.geometry);
        if (mesh_dir != nullptr && *mesh_dir != '\0') {
            // A mesh made before D-032 with its rotation applied holds the body as placed: drawn as it is. Without a
            // readable record the mesh counts as the model frame, as aero_solver_prepare treats it.
            const std::string file = aero::join_path(mesh_dir, "mesh-inputs.json");
            if (aero::file_exists(file)) {
                try {
                    const aero::json record = aero::parse_json(aero::read_file(file).c_str(), "mesh-inputs.json");
                    if (aero::mesh_record_body(record) == aero::MeshBody::Rotated) matrix = aero::Mat4::identity();
                } catch (const aero::Error&) {
                }
            }
        }
        for (std::size_t i = 0; i < 16; ++i) out_matrix[i] = matrix.m[i];
    });
}

} // extern "C"
