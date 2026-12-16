// C API: volume mesh (mesh report, opening an SU2 mesh, boundary and slice views).

#include <memory>
#include <string>
#include <vector>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "render/render_mesh.hpp"
#include "volmesh/mesh_render.hpp"
#include "volmesh/mesh_report.hpp"
#include "volmesh/quality.hpp"
#include "volmesh/su2_mesh.hpp"

struct aero_volume_mesh {
    aero::Su2Mesh mesh;
    std::vector<float> quality;  ///< per cell, for the slice's "quality" field
};

extern "C" {

aero_status aero_meshing_report_json(const char* work_dir, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(work_dir != nullptr && *work_dir != '\0', "work directory is null or empty");
        aero::api::require(out_json != nullptr, "output pointer is null");
        aero::api::return_string(out_json, aero::dump_json(aero::mesh_report(work_dir)));
    });
}

aero_status aero_volume_mesh_open(const char* su2_mesh_path, aero_volume_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(su2_mesh_path != nullptr && *su2_mesh_path != '\0', "mesh path is null or empty");
        aero::api::require(out_mesh != nullptr, "output pointer is null");
        *out_mesh = nullptr;
        auto handle = std::make_unique<aero_volume_mesh>();
        handle->mesh = aero::read_su2_mesh(su2_mesh_path);
        const std::vector<double> quality = aero::assess_cells(handle->mesh).values;
        handle->quality.reserve(quality.size());
        for (const double value : quality) handle->quality.push_back(static_cast<float>(value));
        *out_mesh = handle.release();
    });
}

void aero_volume_mesh_release(aero_volume_mesh* mesh) { delete mesh; }

aero_status aero_volume_mesh_boundary(const aero_volume_mesh* mesh, const char* marker,
                                      aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "volume mesh is null");
        aero::api::require(out_mesh != nullptr, "output pointer is null");
        *out_mesh = nullptr;
        const std::string name = marker != nullptr ? marker : "";
        *out_mesh = aero::make_render_mesh_handle(
            aero::boundary_render_mesh(mesh->mesh, marker != nullptr ? &name : nullptr));
    });
}

aero_status aero_volume_mesh_slice(const aero_volume_mesh* mesh, const double origin[3],
                                   const double normal[3], aero_render_mesh** out_mesh) {
    return aero::api::guard([&] {
        aero::api::require(mesh != nullptr, "volume mesh is null");
        aero::api::require(origin != nullptr && normal != nullptr, "slice plane is null");
        aero::api::require(out_mesh != nullptr, "output pointer is null");
        *out_mesh = nullptr;
        *out_mesh = aero::make_render_mesh_handle(
            aero::slice_render_mesh(mesh->mesh, mesh->quality, origin, normal));
    });
}

} // extern "C"
