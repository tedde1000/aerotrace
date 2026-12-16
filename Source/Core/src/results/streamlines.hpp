#pragma once

#include "render/render_mesh.hpp"
#include "results/results_data.hpp"

namespace aero {

/// Streamlines of the volume's velocity ("aero:velocity", m/s) as line segments
/// (AERO_PRIMITIVE_LINES), with every volume field sampled along them plus
/// "integrationTime" [s] (negative along backward lines) and "seedIndex" (the seed's index in
/// the order given). A line ends at its last point inside the volume (VTK drops the step that
/// would leave it), up to half a cell length short of the boundary; its last integrationTime is
/// the time to that point. options_json may be null (default seed). Errors: AERO_ERR_INVALID_JSON,
/// AERO_ERR_INVALID_ARGUMENT (bad options naming the key; no seed inside the flow volume),
/// AERO_ERR_NOT_FOUND (no volume), AERO_ERR_UNSUPPORTED (more than 20 million line vertices).
RenderMesh streamlines_render_mesh(const ResultsData& data, const char* optionsJson);

} // namespace aero
