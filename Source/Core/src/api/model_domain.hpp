#pragma once

// The domain around the body in the model frame (D-032), shared by the domain and
// meshing glue: the domain a host previews is the one that gets meshed and costed.
// Header-only because CMake compiles only src/api/api_<module>.cpp as glue.

#include "domain/domain.hpp"
#include "geometry/trimesh.hpp"
#include "model/case.hpp"

namespace aero::api {

/// Bounds and projected areas of the body placed with model_matrix (the placement
/// without its rotation), and compute_domain on them.
inline DomainInfo model_domain(const aero_geometry* geometry, const Case& value) {
    const Mat4 matrix = model_matrix(value.geometry);
    double bounds[6];
    placed_bounds(geometry->mesh, matrix, bounds);
    const double frontal = projected_area(geometry->mesh, matrix, ProjectionAxis::X);
    const double planform = projected_area(geometry->mesh, matrix, ProjectionAxis::Z);
    return compute_domain(bounds, frontal, planform, value);
}

} // namespace aero::api
