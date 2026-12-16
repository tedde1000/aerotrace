#pragma once

#include <optional>
#include <string>

#include "common/json_util.hpp"
#include "volmesh/mesh_topology.hpp"
#include "volmesh/su2_mesh.hpp"

namespace aero {

/// Volume enclosed by the faces of marker "wall", measured on the side away from
/// the fluid: positive for a body inside the domain. Each face is oriented by the
/// cell it belongs to, so the marker's own node order does not matter; faces that
/// are not on the boundary are left out (the report flags them). Nothing for a 2D
/// mesh or a mesh without a "wall" marker.
std::optional<double> wall_enclosed_volume(const Su2Mesh& mesh, const BoundaryFaces& boundary);

/// Report on the mesh a mesher wrote into `workDir`: reads workDir/mesh.su2 and,
/// when present, workDir/mesh-inputs.json (surface.enclosedVolume: the volume of the
/// exported body surface; plan.remeshSurface: false when the mesher kept its triangles,
/// which tightens the wall-volume limit) and workDir/gmsh.log. Layout:
/// {"ok","dimension","nodes","cells","cellTypes":{"tetrahedron":n,...},
///  "markers":[{"name","faces"}],
///  "quality":{"measure","minimum","mean","maximum","percentile1",
///             "histogram":{"edges":[21],"counts":[20]},"poorCells","poorThreshold":0.1,
///             "invertedCells"},
///  "boundary":{"faces","unmarkedFaces","markerFacesNotOnBoundary","duplicateMarkerFaces",
///             "nonManifoldFaces"},
///  "wall":{"enclosedVolume","expectedVolume","relativeDifference"},
///  "verdict":"good|acceptable|poor|unusable","issues":[{"severity","code","path","message"}]}
/// The verdict rules are in mesh_report.cpp. Error(AERO_ERR_IO) when there is no
/// mesh.su2; Error(AERO_ERR_FORMAT) when it is malformed.
json mesh_report(const std::string& workDir);

} // namespace aero
