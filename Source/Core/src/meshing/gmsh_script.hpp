#pragma once

#include <string>

#include "meshing/mesh_plan.hpp"

namespace aero {

/// The Gmsh script (domain.geo) for `plan`: the tested recipe
/// Validation/tracer/wing_domain.geo with every number taken from the plan and written
/// inline, locale independent. In order: options (General.AbortOnError = 3 first, so
/// the first error ends the run with a non-zero exit code), Merge "surface.stl", the
/// body's surface (remeshSurface: CreateTopology and CreateGeometry over the patches of
/// the exported ASCII STL; otherwise the exported triangles are kept, a path not yet
/// validated: one manual run meshed, with poor cells along the wall), the far-field box
/// from built-in points, lines and plane
/// surfaces, the fluid volume with the body as a hole, the physical groups "wall",
/// "farfield" and "fluid", the size fields (Distance and Threshold, plus Box and Min
/// with the wake), Mesh 3 and Save "mesh.su2". File names are relative: Gmsh runs in
/// the work directory.
std::string gmsh_script(const MeshPlan& plan);

} // namespace aero
