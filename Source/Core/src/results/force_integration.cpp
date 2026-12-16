#include "results/force_integration.hpp"

#include <algorithm>
#include <cmath>
#include <string>

#include <vtkDataArray.h>
#include <vtkPointData.h>

#include "common/error.hpp"
#include "common/text.hpp"

namespace aero {
namespace {

/// Pressure, friction and momentum parts of the force and moment coefficient vectors.
struct Parts {
    Vec3 forcePressure, forceFriction, momentPressure, momentFriction;
};

json number_or_null(double value) {
    if (std::isfinite(value)) return value;
    return nullptr;
}

json parts_json(double pressure, double friction) {
    json result = json::object();
    result["total"] = number_or_null(pressure + friction);
    result["pressure"] = number_or_null(pressure);
    result["friction"] = number_or_null(friction);
    result["momentum"] = 0.0;
    return result;
}

bool differs(double a, double b) { return std::fabs(a - b) > 1e-9 * std::max({1.0, std::fabs(a), std::fabs(b)}); }

/// The solver's rule (src/solver/forces.cpp): same dynamic pressure and reference values.
bool same_scaling(const Case& a, const Case& b) {
    const Vec3& oa = a.reference.momentOrigin;
    const Vec3& ob = b.reference.momentOrigin;
    return !differs(flow_state(a).dynamicPressure, flow_state(b).dynamicPressure) &&
           !differs(a.reference.area, b.reference.area) && !differs(a.reference.length, b.reference.length) &&
           !differs(oa.x, ob.x) && !differs(oa.y, ob.y) && !differs(oa.z, ob.z);
}

vtkDataArray* surface_field(vtkUnstructuredGrid& surface, const char* id) {
    return surface.GetPointData()->GetArray(id);
}

} // namespace

json integrate_forces_json(const ResultsData& data, const Case& caller) {
    vtkUnstructuredGrid& surface = require_surface(data);
    const SurfaceTopology& topology = data.topology;
    if (!topology.closed) {
        fail(AERO_ERR_UNSUPPORTED, "The wall in surface_flow.vtu is not closed or not consistently wound (" +
                                       std::to_string(topology.offendingEdges) +
                                       " edges are not used exactly once in each direction): it has no defined "
                                       "outside, so the forces on it cannot be integrated.");
    }
    vtkDataArray* cp = surface_field(surface, "pressureCoefficient");
    if (cp == nullptr) {
        fail(AERO_ERR_NOT_FOUND, "surface_flow.vtu has no Pressure_Coefficient array, so the pressure force cannot be "
                                 "integrated.");
    }
    vtkDataArray* friction[3] = {surface_field(surface, "skinFrictionX"), surface_field(surface, "skinFrictionY"),
                                 surface_field(surface, "skinFrictionZ")};
    const bool hasFriction = friction[0] != nullptr && friction[1] != nullptr && friction[2] != nullptr;

    const Case& run = data.snapshot;
    const FlowState& flow = data.flow;
    const Vec3 origin = run.reference.momentOrigin;
    Parts sums;
    std::size_t undefinedPressure = 0;
    std::size_t undefinedFriction = 0;
    for (vtkIdType node = 0; node < surface.GetNumberOfPoints(); ++node) {
        const Vec3& area = topology.nodeArea[static_cast<std::size_t>(node)];
        if (area.x == 0.0 && area.y == 0.0 && area.z == 0.0) continue; // in no cell
        double p[3];
        surface.GetPoint(node, p);
        const Vec3 arm = Vec3{p[0], p[1], p[2]} - origin;
        const double coefficient = cp->GetComponent(node, 0);
        if (!std::isfinite(coefficient)) ++undefinedPressure;
        const Vec3 pressure = (-coefficient) * area;
        sums.forcePressure = sums.forcePressure + pressure;
        sums.momentPressure = sums.momentPressure + cross(arm, pressure);
        if (hasFriction) {
            const Vec3 cf{friction[0]->GetComponent(node, 0), friction[1]->GetComponent(node, 0),
                          friction[2]->GetComponent(node, 0)};
            if (!std::isfinite(cf.x) || !std::isfinite(cf.y) || !std::isfinite(cf.z)) ++undefinedFriction;
            const Vec3 shear = norm(area) * cf;
            sums.forceFriction = sums.forceFriction + shear;
            sums.momentFriction = sums.momentFriction + cross(arm, shear);
        }
    }
    const double forceScale = 1.0 / run.reference.area;
    const double momentScale = 1.0 / (run.reference.area * run.reference.length);
    const Vec3 cfP = forceScale * sums.forcePressure;
    const Vec3 cfF = forceScale * sums.forceFriction;
    const Vec3 cmP = momentScale * sums.momentPressure;
    const Vec3 cmF = momentScale * sums.momentFriction;

    json coefficients = json::object();
    coefficients["cl"] = parts_json(dot(cfP, flow.liftDirection), dot(cfF, flow.liftDirection));
    coefficients["cd"] = parts_json(dot(cfP, flow.dragDirection), dot(cfF, flow.dragDirection));
    coefficients["csf"] = parts_json(dot(cfP, flow.sideDirection), dot(cfF, flow.sideDirection));
    coefficients["cmx"] = parts_json(cmP.x, cmF.x);
    coefficients["cmy"] = parts_json(cmP.y, cmF.y);
    coefficients["cmz"] = parts_json(cmP.z, cmF.z);
    coefficients["cfx"] = parts_json(cfP.x, cfF.x);
    coefficients["cfy"] = parts_json(cfP.y, cfF.y);
    coefficients["cfz"] = parts_json(cfP.z, cfF.z);
    const Vec3 cf = cfP + cfF;
    const double cl = dot(cf, flow.liftDirection);
    const double cd = dot(cf, flow.dragDirection);
    const double csf = dot(cf, flow.sideDirection);

    json notes = json::array();
    if (!same_scaling(run, caller)) {
        notes.push_back("The case passed in differs from the one this run was prepared with (case.snapshot.json): "
                        "the forces use the run's own dynamic pressure and reference values.");
    }
    if (!is_viscous(run.solver.physics)) {
        notes.push_back("Inviscid (Euler) flow has no viscous stresses: friction is zero by construction and all "
                        "forces are pressure forces. Pressure drag on coarse meshes is unreliable and can even have "
                        "the wrong sign.");
    }
    // D-032: the same predicate as aero_solver_forces_json. SU2's own files hold its axes, from the velocity it was
    // given: d_m = R^T d in the mesh frame (d itself without a meshToWind record).
    if (!run_axes(data.frame, &run).passThrough) {
        const Vec3 d = flow.dragDirection;
        const Mat4& r = data.frame.rotation;
        const Vec3 dm = data.frame.recorded ? Vec3{r.at(0, 0) * d.x + r.at(1, 0) * d.y + r.at(2, 0) * d.z,
                                                   r.at(0, 1) * d.x + r.at(1, 1) * d.y + r.at(2, 1) * d.z,
                                                   r.at(0, 2) * d.x + r.at(1, 2) * d.y + r.at(2, 2) * d.z}
                                              : d;
        const double vx = dm.x != 0.0 ? dm.x : 1e-10;  // SU2's guard (CConfig.cpp)
        notes.push_back(std::string("The integrated CL, CD and CSF are on the case's wind axes, like "
                                    "aero_solver_forces_json's. SU2's own forces_breakdown.dat and history.csv hold "
                                    "them on its axes from the inflow velocity") +
                        (data.frame.recorded ? " in the mesh frame" : "") + " (angle of attack " +
                        format_fixed(rad_to_deg(std::atan(dm.z / vx)), 4) + " deg, sideslip " +
                        format_fixed(rad_to_deg(std::atan(dm.y / vx)), 4) + " deg: atan(Vz/Vx), atan(Vy/Vx))" +
                        (data.frame.recorded ? ", and their CFx-CFz and moments in the mesh frame" : "") +
                        ", so those files differ from these values.");
    }
    if (hasFriction) {
        notes.push_back("The friction part integrates SU2's skin-friction coefficient (tangential wall stress only) "
                        "and has not been checked against a viscous run.");
    }
    if (undefinedPressure > 0) {
        notes.push_back(std::to_string(undefinedPressure) +
                        " wall nodes have no finite pressure coefficient, so the integrated forces are undefined "
                        "(null).");
    }
    if (undefinedFriction > 0) {
        notes.push_back(std::to_string(undefinedFriction) +
                        " wall nodes have no finite skin-friction coefficient, so the friction part and the totals "
                        "are undefined (null).");
    }

    const double scale = flow.dynamicPressure * run.reference.area;
    json forces = json::object();
    forces["lift"] = number_or_null(cl * scale);
    forces["drag"] = number_or_null(cd * scale);
    forces["side"] = number_or_null(csf * scale);
    json reference = json::object();
    reference["area"] = run.reference.area;
    reference["length"] = run.reference.length;
    reference["momentOrigin"] = vec3_to_json(origin);
    reference["dynamicPressure"] = flow.dynamicPressure;
    json wall = json::object();
    wall["triangles"] = topology.triangles.size();
    wall["area"] = topology.area;
    wall["enclosedVolume"] = topology.enclosedVolume;
    wall["components"] = topology.components;
    wall["componentsReversed"] = topology.componentsReversed;
    wall["orientationReversed"] = topology.componentsReversed > 0;

    json result = json::object();
    result["coefficients"] = std::move(coefficients);
    result["forces"] = std::move(forces);
    result["liftToDrag"] = number_or_null(cl / cd);
    result["reference"] = std::move(reference);
    result["source"] = "integration";
    result["notes"] = std::move(notes);
    result["surface"] = std::move(wall);
    return result;
}

} // namespace aero
