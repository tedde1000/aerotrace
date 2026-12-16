#pragma once

#include <string>
#include <vector>

#include "render/render_mesh.hpp"
#include "volmesh/su2_mesh.hpp"

namespace aero {

/// The faces of one marker (all markers when `marker` is null), finalized for
/// drawing: triangles (quadrilaterals split along their 0-2 diagonal) on the nodes
/// those faces use, with area-weighted vertex normals that follow the node order in
/// the file (right-hand rule). A 2D mesh gives line segments without normals.
/// Error(AERO_ERR_NOT_FOUND), listing the markers, when no marker has that name.
RenderMesh boundary_render_mesh(const Su2Mesh& mesh, const std::string* marker);

/// "Crinkle cut", finalized for drawing: the cells with a node on or behind the
/// plane and a node in front of it (signed distance <= 0 and > 0), drawn as their
/// faces that two such cells do not share. Every face has its own vertices and a
/// flat normal pointing out of its cell, so each cell shows its own value of the
/// per-vertex field "quality" (from `cellQuality`, one value per cell).
/// 3D meshes only (AERO_ERR_UNSUPPORTED). AERO_ERR_INVALID_ARGUMENT for a zero or
/// non-finite normal, a non-finite origin, or a quality list of the wrong size.
RenderMesh slice_render_mesh(const Su2Mesh& mesh, const std::vector<float>& cellQuality,
                             const double origin[3], const double normal[3]);

} // namespace aero
