// C API: case model.

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "model/case.hpp"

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

} // extern "C"
