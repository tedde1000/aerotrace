#pragma once

#include "common/json_util.hpp"
#include "render/render_mesh.hpp"
#include "results/results_data.hpp"

namespace aero {

/// The layout of aero_results_info_json: points, cells and bounds of the volume (of the wall
/// without one), the field table, which files exist, the physics, the free stream, the wall's
/// topology and the issues found at open.
json results_info_json(const ResultsData& data);

/// The wall with every surface field, one vertex per surface node, quadrilaterals split into
/// two triangles, area-weighted normals pointing out of the body (as wound when the wall is
/// not closed). AERO_ERR_NOT_FOUND without surface_flow.vtu.
RenderMesh surface_render_mesh(const ResultsData& data);

} // namespace aero
