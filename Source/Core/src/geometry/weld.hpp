#pragma once

// Private to the geometry module: welding of coincident vertices.

#include <cstddef>
#include <cstdint>
#include <vector>

namespace aero::geometry_detail {

struct WeldResult {
    std::vector<double> points;             ///< welded vertices, in order of first use
    std::vector<std::uint32_t> triangles;   ///< three indices into `points` per triangle
    double tolerance = 0.0;                 ///< the tolerance applied
    std::size_t mergedWithinTolerance = 0;  ///< distinct positions moved onto another vertex
};

/// Welds the vertices the triangles use; unused input points are dropped.
/// Rule: a position identical to an earlier one always merges with it; otherwise it
/// merges with the nearest earlier kept vertex at a distance <= tolerance, if any.
/// Kept vertices never move. tolerance = requestedTolerance if > 0, else 1e-9 times
/// the diagonal of the bounding box of the used points. `triangles` holds three raw
/// point indices per triangle. Throws AERO_ERR_FORMAT on non-finite coordinates.
WeldResult weld_vertices(const std::vector<double>& points, const std::vector<std::size_t>& triangles,
                         double requestedTolerance);

} // namespace aero::geometry_detail
