#pragma once

#include <string>

#include "common/json_util.hpp"
#include "domain/domain.hpp"
#include "meshing/mesh_plan.hpp"
#include "model/case.hpp"
#include "model/tools.hpp"

namespace aero {

// What aero_meshing_prepare does, in its order, apart from the two steps that need the
// geometry module (computing the domain from the placed surface and exporting
// surface.stl, which the glue does between prepare_mesh_directory and write_mesh_inputs).

/// The job spec that runs Gmsh in `workDirectory` (absolute):
/// <tools.gmsh> domain.geo -nt <plan.threads> -log gmsh.log -
/// with the log gmsh-output.log (the host's capture of stdout and stderr; Gmsh writes its own
/// gmsh.log, so the two never share a file) and the output {"mesh": "mesh.su2"}. Gmsh reads the script,
/// which meshes and saves, then exits ("-"). Error(AERO_ERR_INVALID_ARGUMENT) when no Gmsh
/// command is configured; nothing is written.
json mesh_job_spec(const std::string& workDirectory, const MeshPlan& plan, const Tools& tools);

/// Creates `workDirectory` if needed and removes the outputs of an earlier mesh run
/// there (mesh.su2, gmsh.log, gmsh-output.log), so a run that fails cannot leave an old mesh looking
/// new. Returns the names removed. Error(AERO_ERR_IO), before anything is removed, when
/// such a file exists but the directory has no mesh-inputs.json: AeroCore does not
/// delete files it did not put there.
json prepare_mesh_directory(const std::string& workDirectory);

/// Writes domain.geo (gmsh_script) and mesh-inputs.json = {"case": the normalised case,
/// "surface": `surface` (surface_export_to_json), "domain", "plan", "previousOutputsRemoved"}
/// into `workDirectory`. The volmesh report reads surface.enclosedVolume from it.
void write_mesh_inputs(const std::string& workDirectory, const Case& value, const DomainInfo& domain,
                       const MeshPlan& plan, const json& surface, const json& previousOutputsRemoved);

} // namespace aero
