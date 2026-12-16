#include "domain/domain.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <iterator>
#include <string>

#include "common/error.hpp"

namespace aero {
namespace {

bool finite(const Vec3& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }

void require_distance(double value, const char* name, const char* path) {
    if (!(std::isfinite(value) && value > 0.0)) {
        fail(AERO_ERR_INVALID_CASE, std::string("The ") + name + " domain distance (" + path +
                                        ") must be greater than zero.");
    }
}

void require_manual_reference(double value, const char* name, const char* path) {
    if (!(std::isfinite(value) && value > 0.0)) {
        fail(AERO_ERR_INVALID_CASE,
             std::string("The reference ") + name + " (" + path + ") must be greater than zero.");
    }
}

} // namespace

DomainInfo compute_domain(const double placedBounds[6], double frontalArea, double planformArea,
                          const Case& value) {
    if (placedBounds == nullptr) fail(AERO_ERR_INVALID_ARGUMENT, "The body bounds are missing.");
    for (int i = 0; i < 6; ++i) {
        if (!std::isfinite(placedBounds[i])) {
            fail(AERO_ERR_GEOMETRY, "The placed body has no finite bounds; the geometry may be empty.");
        }
    }

    DomainInfo domain;
    domain.bodyMin = {placedBounds[0], placedBounds[2], placedBounds[4]};
    domain.bodyMax = {placedBounds[1], placedBounds[3], placedBounds[5]};
    const Vec3 size = domain.body_size();
    if (size.x < 0.0 || size.y < 0.0 || size.z < 0.0) {
        fail(AERO_ERR_GEOMETRY, "The body bounds are inverted: a minimum is larger than its maximum.");
    }
    domain.largestExtent = std::max({size.x, size.y, size.z});
    if (!(domain.largestExtent > 0.0)) {
        fail(AERO_ERR_GEOMETRY,
             "The body has zero extent (all its points coincide), so no domain can be built around it.");
    }
    if (!(std::isfinite(frontalArea) && frontalArea >= 0.0 && std::isfinite(planformArea) &&
          planformArea >= 0.0)) {
        fail(AERO_ERR_GEOMETRY, "The projected areas of the body must be finite and not negative.");
    }
    domain.frontalArea = frontalArea;
    domain.planformArea = planformArea;

    // ---- box
    const DomainSettings& distances = value.domain;
    require_distance(distances.upstream, "upstream", "case.domain.upstream");
    require_distance(distances.downstream, "downstream", "case.domain.downstream");
    require_distance(distances.lateral, "lateral", "case.domain.lateral");
    require_distance(distances.vertical, "vertical", "case.domain.vertical");
    const double d = domain.largestExtent;
    domain.boxMin = {domain.bodyMin.x - distances.upstream * d, domain.bodyMin.y - distances.lateral * d,
                     domain.bodyMin.z - distances.vertical * d};
    domain.boxMax = {domain.bodyMax.x + distances.downstream * d, domain.bodyMax.y + distances.lateral * d,
                     domain.bodyMax.z + distances.vertical * d};
    const Vec3 box = domain.box_size();
    if (!finite(domain.boxMin) || !finite(domain.boxMax) || !finite(box)) {
        fail(AERO_ERR_GEOMETRY, "The domain box is too large to represent; check the geometry's units.");
    }

    // ---- reference values
    const std::string& areaKind = value.reference.areaKind;
    if (areaKind != "planform" && areaKind != "frontal") {
        fail(AERO_ERR_INVALID_CASE, "Unknown reference area kind '" + areaKind +
                                        "' (case.reference.areaKind); expected planform or frontal.");
    }
    domain.reference = value.reference;
    if (value.reference.mode == ReferenceMode::Auto) {
        if (!(size.x > 0.0)) {
            fail(AERO_ERR_GEOMETRY,
                 "The body has no extent along the flow (x), so no reference length can be derived; "
                 "set the reference values manually.");
        }
        const bool planform = areaKind == "planform";
        const double area = planform ? planformArea : frontalArea;
        if (!(area > 0.0)) {
            fail(AERO_ERR_GEOMETRY, std::string("The body's ") + (planform ? "planform" : "frontal") +
                                        " area is zero, so it cannot be the reference area; choose "
                                        "the other area or set the reference values manually.");
        }
        domain.reference.length = size.x;
        domain.reference.area = area;
        domain.reference.momentOrigin = {domain.bodyMin.x + 0.25 * size.x,
                                         0.5 * (domain.bodyMin.y + domain.bodyMax.y),
                                         0.5 * (domain.bodyMin.z + domain.bodyMax.z)};
    } else {
        require_manual_reference(value.reference.length, "length", "case.reference.length");
        require_manual_reference(value.reference.area, "area", "case.reference.area");
        if (!finite(value.reference.momentOrigin)) {
            fail(AERO_ERR_INVALID_CASE, "The moment origin (case.reference.momentOrigin) must be finite.");
        }
    }

    // ---- frames (D-032): the body and box are in the model frame; the moment origin hosts
    // copy is in wind axes. Without a rotation both frames are one and nothing is turned.
    domain.placement = value.geometry;
    domain.rotated = has_rotation(value.geometry);
    if (value.reference.mode == ReferenceMode::Auto) {
        domain.momentOriginModel = domain.reference.momentOrigin;
        if (domain.rotated) {
            domain.meshToWind = mesh_to_wind_matrix(value.geometry);
            domain.reference.momentOrigin = domain.meshToWind.transform_point(domain.momentOriginModel);
        }
    } else {
        domain.momentOriginModel = domain.reference.momentOrigin;
        if (domain.rotated) {
            domain.meshToWind = mesh_to_wind_matrix(value.geometry);
            domain.momentOriginModel = wind_to_mesh_matrix(value.geometry).transform_point(domain.reference.momentOrigin);
        }
    }

    domain.blockage = frontalArea / (box.y * box.z);
    return domain;
}

json domain_to_json(const DomainInfo& domain) {
    json body = json::object();
    body["min"] = vec3_to_json(domain.bodyMin);
    body["max"] = vec3_to_json(domain.bodyMax);
    body["size"] = vec3_to_json(domain.body_size());
    body["largestExtent"] = domain.largestExtent;

    json box = json::object();
    box["min"] = vec3_to_json(domain.boxMin);
    box["max"] = vec3_to_json(domain.boxMax);
    box["size"] = vec3_to_json(domain.box_size());

    json reference = json::object();
    reference["length"] = domain.reference.length;
    reference["area"] = domain.reference.area;
    reference["areaKind"] = domain.reference.areaKind;
    reference["momentOrigin"] = vec3_to_json(domain.reference.momentOrigin);
    reference["momentOriginModel"] = vec3_to_json(domain.momentOriginModel);

    json out = json::object();
    out["body"] = std::move(body);
    out["box"] = std::move(box);
    out["reference"] = std::move(reference);
    out["frontalArea"] = domain.frontalArea;
    out["planformArea"] = domain.planformArea;
    out["blockage"] = domain.blockage;
    if (domain.rotated) out["meshToWind"] = mesh_to_wind_json(domain.placement);
    return out;
}

RenderMesh domain_box_render_mesh(const DomainInfo& domain) {
    const Vec3 lo = domain.boxMin;
    const Vec3 hi = domain.boxMax;
    // Corner and edge numbering of Validation/tracer/wing_domain.geo: 0-3 at zmin, 4-7 at zmax.
    Vec3 corners[8] = {{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {hi.x, hi.y, lo.z}, {lo.x, hi.y, lo.z},
                       {lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {hi.x, hi.y, hi.z}, {lo.x, hi.y, hi.z}};
    if (domain.rotated) {
        // D-032: the box is meshed around the unrotated model; hosts draw it in wind axes, tilted with the body.
        for (Vec3& corner : corners) corner = domain.meshToWind.transform_point(corner);
    }
    static constexpr std::uint32_t kEdges[24] = {0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6,
                                                 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7};
    RenderMesh mesh;
    mesh.primitive = AERO_PRIMITIVE_LINES;
    mesh.positions.reserve(24);
    for (const Vec3& corner : corners) {
        mesh.positions.push_back(static_cast<float>(corner.x));
        mesh.positions.push_back(static_cast<float>(corner.y));
        mesh.positions.push_back(static_cast<float>(corner.z));
    }
    mesh.indices.assign(std::begin(kEdges), std::end(kEdges));
    mesh.finalize();
    return mesh;
}

} // namespace aero
