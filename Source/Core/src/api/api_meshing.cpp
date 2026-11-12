// C API: meshing (Gmsh input generation, cost estimate, Gmsh log parsing).
//
// Only this glue calls the geometry module (bounds, projected areas, surface area and
// the surface export of the placed geometry); the meshing module works on plain data.
// Until the geometry module is built, CMake compiles this file without linking it.

#include <string>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "domain/domain.hpp"
#include "geometry/trimesh.hpp"
#include "meshing/gmsh_output.hpp"
#include "meshing/mesh_job.hpp"
#include "meshing/mesh_names.hpp"
#include "meshing/mesh_plan.hpp"
#include "model/case.hpp"
#include "model/tools.hpp"

namespace {

/// The same computation as in api_domain.cpp, so the domain a host previews is the one
/// that gets meshed.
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

aero_status aero_meshing_estimate_json(const aero_geometry* geometry, const char* case_json, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(out_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        const aero::MeshPlan plan = aero::plan_mesh(domain_of(geometry, value), value, 0);
        // validate_trimesh reports the area in file units^2; the placement scales lengths
        // by unitScale * scale (rotations keep areas).
        const double scale = value.geometry.unitScale * value.geometry.scale;
        const double wettedArea = aero::validate_trimesh(geometry->mesh).surfaceArea * scale * scale;
        aero::api::return_string(out_json, aero::dump_json(aero::mesh_estimate(plan, wettedArea)));
    });
}

aero_status aero_meshing_prepare(const aero_geometry* geometry, const char* case_json, const char* work_dir,
                                 const char* tools_json, char** out_job_json) {
    return aero::api::guard([&] {
        aero::api::require(geometry != nullptr, "geometry is null");
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(work_dir != nullptr && *work_dir != '\0', "work directory is null or empty");
        aero::api::require(out_job_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::require_meshable(value);
        const aero::Tools tools = aero::parse_tools(tools_json);
        const std::string workDir = aero::absolute_path(work_dir);
        const aero::DomainInfo domain = domain_of(geometry, value);
        const aero::MeshPlan plan = aero::plan_mesh(domain, value, tools.threads);
        // The job spec first: a missing Gmsh command must fail before anything is written.
        const aero::json job = aero::mesh_job_spec(workDir, plan, tools);
        const aero::json removed = aero::prepare_mesh_directory(workDir);
        const aero::SurfaceExport surface =
            aero::export_surface_stl(geometry->mesh, aero::placement_matrix(value.geometry),
                                     aero::join_path(workDir, aero::mesh_files::kSurface), plan.remeshSurface,
                                     plan.featureAngleDeg);
        aero::write_mesh_inputs(workDir, value, domain, plan, aero::surface_export_to_json(surface), removed);
        aero::api::return_string(out_job_json, aero::dump_json(job));
    });
}

aero_status aero_meshing_parse_output(const char* text, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(text != nullptr, "text is null");
        aero::api::require(out_json != nullptr, "output pointer is null");
        aero::api::return_string(out_json, aero::dump_json(aero::parse_gmsh_output(text)));
    });
}

} // extern "C"
