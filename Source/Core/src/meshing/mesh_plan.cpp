#include "meshing/mesh_plan.hpp"

#include <cmath>
#include <string>

#include "common/error.hpp"
#include "common/text.hpp"

namespace aero {
namespace {

constexpr double kFeatureAngleDeg = 40.0;
constexpr int kDefaultThreads = 4;

bool positive(double value) { return std::isfinite(value) && value > 0.0; }

void require_setting(bool ok, const std::string& message) {
    if (!ok) fail(AERO_ERR_INVALID_CASE, message);
}

json unused_setting(const char* path, const char* reason) {
    json item = json::object();
    item["path"] = path;
    item["reason"] = reason;
    return item;
}

} // namespace

MeshPlan plan_mesh(const DomainInfo& domain, const Case& value, int toolThreads) {
    const double length = domain.reference.length;
    if (!positive(length)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The domain has no positive reference length to size the mesh with.");
    }
    const MeshSettings& mesh = value.mesh;
    require_setting(positive(mesh.surfaceSize),
                    "The surface mesh size (case.mesh.surfaceSize) must be greater than zero.");
    require_setting(std::isfinite(mesh.farSize) && mesh.farSize > mesh.surfaceSize,
                    "The far-field mesh size (case.mesh.farSize) must be larger than the surface size.");
    require_setting(std::isfinite(mesh.growthRate) && mesh.growthRate > 1.0,
                    "The growth rate (case.mesh.growthRate) must be greater than 1.");
    if (mesh.wake.enabled) {
        require_setting(positive(mesh.wake.length) && positive(mesh.wake.size),
                        "The wake refinement (case.mesh.wake) needs a positive length and cell size.");
    }

    MeshPlan plan;
    plan.referenceLength = length;
    plan.boxMin = domain.boxMin;
    plan.boxMax = domain.boxMax;
    plan.wallSize = mesh.surfaceSize * length;
    plan.farSize = mesh.farSize * length;
    plan.growthRate = mesh.growthRate;
    plan.distMin = plan.wallSize * 2.0 / 3.0;  // this order gives 0.02 for 0.03, not 0.019999999999999997
    // Neighbouring cells differ by the growth rate, so the size grows by (rate - 1)
    // per unit distance: from the wall size to the far-field size takes this distance.
    plan.distMax = plan.distMin + (plan.farSize - plan.wallSize) / (mesh.growthRate - 1.0);
    if (mesh.wake.enabled) {
        const Vec3 body = domain.body_size();
        plan.wake.enabled = true;
        plan.wake.min = {domain.bodyMax.x - 0.2 * body.x, domain.bodyMin.y - 0.3 * length,
                         domain.bodyMin.z - 0.5 * length};
        plan.wake.max = {domain.bodyMax.x + mesh.wake.length * body.x, domain.bodyMax.y + 0.3 * length,
                         domain.bodyMax.z + 0.5 * length};
        plan.wake.size = mesh.wake.size * length;
        plan.wake.thickness = 1.5 * length;
    }
    plan.threads = mesh.threads > 0 ? mesh.threads : (toolThreads > 0 ? toolThreads : kDefaultThreads);
    plan.optimize = mesh.optimize;
    plan.remeshSurface = mesh.remeshSurface;
    plan.featureAngleDeg = kFeatureAngleDeg;
    return plan;
}

json plan_to_json(const MeshPlan& plan) {
    json box = json::object();
    box["min"] = vec3_to_json(plan.boxMin);
    box["max"] = vec3_to_json(plan.boxMax);

    json wake = json::object();
    wake["enabled"] = plan.wake.enabled;
    if (plan.wake.enabled) {
        wake["min"] = vec3_to_json(plan.wake.min);
        wake["max"] = vec3_to_json(plan.wake.max);
        wake["size"] = plan.wake.size;
        wake["thickness"] = plan.wake.thickness;
    }

    json unused = json::array();
    unused.push_back(unused_setting(
        "case.mesh.minSize",
        "The tested Gmsh recipe has no separate minimum size: the smallest cells are the wall size."));
    unused.push_back(unused_setting(
        "case.mesh.curvatureElements",
        "Curvature-based sizing is off in the tested Gmsh recipe (Mesh.MeshSizeFromCurvature = 0): the "
        "wall size alone sets the surface resolution."));

    json out = json::object();
    out["referenceLength"] = plan.referenceLength;
    out["wallSize"] = plan.wallSize;
    out["farSize"] = plan.farSize;
    out["growthRate"] = plan.growthRate;
    out["distMin"] = plan.distMin;
    out["distMax"] = plan.distMax;
    out["box"] = std::move(box);
    out["wake"] = std::move(wake);
    out["threads"] = plan.threads;
    out["optimize"] = plan.optimize;
    out["remeshSurface"] = plan.remeshSurface;
    out["featureAngleDeg"] = plan.featureAngleDeg;
    out["unusedSettings"] = std::move(unused);
    return out;
}

// Rules of thumb, all measured on one body: the tracer wing (NACA 0012, chord 1,
// span 4, wetted area 8.31 m^2) meshed with Validation/tracer/wing_domain.geo by
// Gmsh 4.15.2 (HXT, 8 threads) and solved by serial SU2 8.6.0, on an M4.
//  - Wall triangles: about 2.4 x wetted area / wall size^2 (Documentation/research/
//    gmsh.md section 3.3; within 2 % of the sweep's counts).
//  - Cells: 8.5 tetrahedra per wall triangle at a far-field size of 2 L, scaled by
//    (2 L / far size)^0.8 (gmsh.md section 3.3: "8-9 tets per wall triangle at
//    lc_far 2"; the exponent sits between the sweep's x1.95 for half the far-field
//    size and x0.66 for double). The 8.5 is the TOTAL tetrahedra over the wall
//    triangles, so it already contains the recipe's wake box (x from 0.8 to 8 chords,
//    wake cells 4 to 5.3 times the wall size). The specification also added the wake
//    box volume over the volume of a regular tetrahedron of the wake size; that counts
//    the wake twice (1.8 to 2.3 times the measured counts on six of the seven sweep
//    rows) and is left out. Consequence: the estimate does not follow the wake
//    settings; it is calibrated at the recipe's wake. Against the sweep it gives 0.84
//    to 1.13 times the measured counts (tests/meshing/test_plan.cpp).
//  - Nodes: cells / 5.1 (the sweep's tetrahedra per node: 4.7 to 5.5).
//  - Mesh time: 1.4 x cells / 80000 s (gmsh.md section 3.3: 78-82k tetrahedra per
//    second of 3D meshing, whole run about 1.4 x the 3D time).
//  - Memory: 160 MB + 1.5 MB per thousand cells, the solver's peak resident memory
//    (Documentation/VALIDATION.md: linear fit to four runs from 196k to 3.45M cells).
//  - Solver time: 1.1 microseconds per cell and iteration (VALIDATION.md, the same
//    four runs).
json mesh_estimate(const MeshPlan& plan, double wettedArea) {
    if (!positive(wettedArea)) {
        fail(AERO_ERR_GEOMETRY, "The body's wetted area must be greater than zero to estimate the mesh.");
    }
    if (!positive(plan.wallSize) || !positive(plan.farSize) || !positive(plan.referenceLength)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The mesh plan has no positive sizes to estimate from.");
    }
    const double triangles = 2.4 * wettedArea / (plan.wallSize * plan.wallSize);
    const double cells = 8.5 * triangles * std::pow(2.0 * plan.referenceLength / plan.farSize, 0.8);
    // Counts stay exact integers in a double (and in JSON) below 2^53.
    constexpr double kLargest = 9.0e15;
    if (!(triangles < kLargest && cells < kLargest)) {
        const std::string about = std::isfinite(cells) ? " (about " + format_fixed(cells, 0) + " cells)" : "";
        fail(AERO_ERR_UNSUPPORTED, "These mesh settings would give an unrealistically large mesh" + about +
                                       "; check the sizes and the units.");
    }
    json out = json::object();
    out["surfaceTriangles"] = std::llround(triangles);
    out["cells"] = std::llround(cells);
    out["nodes"] = std::llround(cells / 5.1);
    out["memoryMB"] = 160.0 + 1.5 * cells / 1000.0;
    out["meshSeconds"] = 1.4 * cells / 80000.0;
    out["solveSecondsPerIteration"] = cells * 1.1e-6;
    out["confidence"] = "rough";
    return out;
}

void require_meshable(const Case& value) {
    for (const Issue& issue : validate_case(value)) {
        if (issue.severity == Severity::Error) fail(AERO_ERR_INVALID_CASE, issue.message);
    }
}

} // namespace aero
