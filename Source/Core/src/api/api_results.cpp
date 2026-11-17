// C API: results.
#include <memory>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/error.hpp"
#include "common/json_util.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"
#include "results/force_integration.hpp"
#include "results/results_data.hpp"
#include "results/results_info.hpp"
#include "results/volume_extracts.hpp"

/// The opaque handle: the opened run (volume, wall, field table, wall orientation,
/// snapshot). The point locators shared by streamlines and probes arrive with stage B.
struct aero_results {
    aero::ResultsData data;
};

namespace {

[[noreturn]] void not_implemented(const char* what) {
    aero::fail(AERO_ERR_UNSUPPORTED, std::string(what) + " is not implemented yet.");
}

} // namespace

extern "C" {

aero_status aero_results_open(const char* run_dir, aero_results** out_results) {
    return aero::api::guard([&] {
        aero::api::require(run_dir != nullptr, "run directory is null");
        aero::api::require(out_results != nullptr, "output results are null");
        *out_results = nullptr;
        auto results = std::make_unique<aero_results>();
        results->data = aero::open_results(run_dir);
        *out_results = results.release();
    });
}

void aero_results_release(aero_results* results) { delete results; }

aero_status aero_results_info_json(const aero_results* results, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(out_json != nullptr, "output string is null");
        *out_json = nullptr;
        aero::api::return_string(out_json, aero::dump_json(aero::results_info_json(results->data)));
    });
}

aero_status aero_results_surface(aero_results* results, aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = nullptr;
        *out_mesh = aero::make_render_mesh_handle(aero::surface_render_mesh(results->data));
    });
}

aero_status aero_results_slice(aero_results* results, const double origin[3], const double normal[3],
                               aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(origin != nullptr, "origin is null");
        aero::api::require(normal != nullptr, "normal is null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = nullptr;
        *out_mesh = aero::make_render_mesh_handle(aero::slice_render_mesh(results->data, origin, normal));
    });
}

aero_status aero_results_streamlines(aero_results* results, const char* options_json, aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = nullptr;
        static_cast<void>(options_json); // null means the default seed (stage B)
        not_implemented("Tracing streamlines");
    });
}

aero_status aero_results_isosurface(aero_results* results, const char* field_id, double value,
                                    aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(field_id != nullptr, "field id is null");
        aero::api::require(out_mesh != nullptr, "output mesh is null");
        *out_mesh = nullptr;
        *out_mesh = aero::make_render_mesh_handle(aero::isosurface_render_mesh(results->data, field_id, value));
    });
}

aero_status aero_results_probe_json(aero_results* results, const double point[3], char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(point != nullptr, "point is null");
        aero::api::require(out_json != nullptr, "output string is null");
        *out_json = nullptr;
        aero::api::return_string(out_json, aero::dump_json(aero::probe_json(results->data, point)));
    });
}

aero_status aero_results_integrate_forces_json(aero_results* results, const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(results != nullptr, "results are null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_json != nullptr, "output string is null");
        *out_json = nullptr;
        const aero::Case caller = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::integrate_forces_json(results->data, caller)));
    });
}

} // extern "C"
