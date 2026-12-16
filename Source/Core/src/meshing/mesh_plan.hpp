#pragma once

#include "common/json_util.hpp"
#include "common/math.hpp"
#include "domain/domain.hpp"
#include "model/case.hpp"

namespace aero {

/// The wake refinement box (a Gmsh Box field), metres.
struct WakeBox {
    bool enabled = false;
    Vec3 min;
    Vec3 max;
    double size = 0.0;       ///< cell size inside the box
    double thickness = 0.0;  ///< width of the transition from `size` to the far-field size outside
};

/// Absolute sizes (metres) and options for one Gmsh run.
struct MeshPlan {
    double referenceLength = 0.0;  ///< L, the domain's reference length
    Vec3 boxMin;                   ///< the far-field box, from the domain
    Vec3 boxMax;
    double wallSize = 0.0;         ///< cell size on the body
    double farSize = 0.0;          ///< cell size at the far field (and the largest anywhere)
    double growthRate = 0.0;
    double distMin = 0.0;          ///< up to this distance from the body the wall size holds
    double distMax = 0.0;          ///< from this distance on the far-field size holds
    WakeBox wake;
    int threads = 0;
    bool optimize = true;
    bool remeshSurface = true;     ///< remesh the body surface (else keep the exported triangles)
    double featureAngleDeg = 40.0; ///< the surface export splits patches along edges sharper than this
};

/// Absolute sizes from the case's relative settings and the domain's reference
/// length L (rules of the tested recipe, Validation/tracer/wing_domain.geo):
///   wall = surfaceSize L, far = farSize L, distMin = 2/3 wall,
///   distMax = distMin + (far - wall) / (growthRate - 1)  (linear growth at the rate),
///   wake box (when enabled): x from body xmax - 0.2 X extent to body xmax + wake.length
///   X extent, y the body's range widened by 0.3 L on each side, z by 0.5 L on each
///   side, cell size wake.size L, transition thickness 1.5 L;
///   threads = case.mesh.threads if > 0, else toolThreads if > 0, else 4.
/// Error(AERO_ERR_INVALID_CASE) for settings these rules cannot use: a surface size that
/// is not positive, a far-field size not larger than it, a growth rate not above 1, a
/// wake without positive length and size. Error(AERO_ERR_INVALID_ARGUMENT) for a domain
/// without a positive reference length.
MeshPlan plan_mesh(const DomainInfo& domain, const Case& value, int toolThreads);

/// The plan as written to mesh-inputs.json, with the case's mesh settings the plan
/// does not use and why ("unusedSettings").
json plan_to_json(const MeshPlan& plan);

/// Predicted cost before meshing: {"surfaceTriangles","cells","nodes","memoryMB",
/// "meshSeconds","solveSecondsPerIteration","confidence":"rough"}. `wettedArea` is the
/// placed body's surface area in m^2. Rules of thumb from the Gmsh size sweep and the
/// solver runs of one wing; see mesh_plan.cpp for their sources and limits.
/// Error(AERO_ERR_GEOMETRY) for a wetted area that is not positive.
json mesh_estimate(const MeshPlan& plan, double wettedArea);

/// Error(AERO_ERR_INVALID_CASE) with the message of the first error of validate_case.
void require_meshable(const Case& value);

} // namespace aero
