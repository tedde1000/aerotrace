#pragma once

namespace aero {

/// Files in a mesh work directory. The Gmsh script names the surface and the mesh
/// relative to it: the job runs in the work directory.
namespace mesh_files {
inline constexpr const char* kSurface = "surface.stl";
inline constexpr const char* kScript = "domain.geo";
inline constexpr const char* kInputs = "mesh-inputs.json";
inline constexpr const char* kLog = "gmsh.log";        // Gmsh's own -log file, read by the mesh report
inline constexpr const char* kOutput = "gmsh-output.log";  // the host's capture of stdout and stderr (item 14)
inline constexpr const char* kMesh = "mesh.su2";
} // namespace mesh_files

/// Physical groups of the Gmsh script. Gmsh writes the surface groups as the SU2
/// markers; the volmesh report requires "wall" and "farfield".
namespace mesh_groups {
inline constexpr const char* kWall = "wall";
inline constexpr const char* kFarfield = "farfield";
inline constexpr const char* kFluid = "fluid";
} // namespace mesh_groups

} // namespace aero
