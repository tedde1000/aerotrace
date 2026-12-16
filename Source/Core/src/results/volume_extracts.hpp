#pragma once

#include <string>

#include "common/json_util.hpp"
#include "render/render_mesh.hpp"
#include "results/results_data.hpp"

/// What hosts cut out of the volume solution: planes, isosurfaces and point probes. Every
/// volume field travels with them, interpolated linearly in the cells.
namespace aero {

/// The plane through `origin` with `normal` (any length but zero) cut through the volume,
/// triangulated; every vertex normal is the unit plane normal. A plane that misses the volume
/// gives an empty mesh. AERO_ERR_INVALID_ARGUMENT (non-finite origin, zero or non-finite
/// normal), AERO_ERR_NOT_FOUND (no volume).
RenderMesh slice_render_mesh(const ResultsData& data, const double origin[3], const double normal[3]);

/// Where the volume field `fieldId` equals `value`, with area-weighted vertex normals (their
/// side is not defined). A value outside the field's range gives an empty mesh.
/// AERO_ERR_NOT_FOUND (no such volume field, or no volume), AERO_ERR_INVALID_ARGUMENT
/// (non-finite value).
RenderMesh isosurface_render_mesh(const ResultsData& data, const std::string& fieldId, double value);

/// Every volume field at a point: interpolated in the containing cell, and the solver's own
/// values at the nearest node. Layout of aero_results_probe_json. AERO_ERR_INVALID_ARGUMENT
/// (non-finite point), AERO_ERR_NOT_FOUND (no volume).
json probe_json(const ResultsData& data, const double point[3]);

} // namespace aero
