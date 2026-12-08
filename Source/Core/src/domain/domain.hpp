#pragma once

#include "common/json_util.hpp"
#include "common/math.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"

namespace aero {

/// The air domain around the body, in the model frame (D-032: the body placed without
/// its rotation; x downstream, z up, metres). At zero rotation that is wind axes.
struct DomainInfo {
    Vec3 bodyMin;                ///< bounds of the body in the model frame
    Vec3 bodyMax;
    double largestExtent = 0.0;  ///< D, the largest of the body's three extents
    Vec3 boxMin;                 ///< the far-field box, model frame
    Vec3 boxMax;
    /// In effect: derived (mode Auto) or the case's (mode Manual). momentOrigin is in
    /// wind axes, the value hosts copy into the case: W(p_m) in mode Auto.
    ReferenceValues reference;
    Vec3 momentOriginModel;      ///< the same moment origin in the model frame (p_m in mode Auto)
    bool rotated = false;        ///< has_rotation: wind axes = meshToWind(model frame)
    Mat4 meshToWind = Mat4::identity();  ///< W = T·R·T^-1
    GeometryPlacement placement; ///< the case's placement (for the meshToWind record)
    double frontalArea = 0.0;    ///< body projected on the model's y-z plane, m^2
    double planformArea = 0.0;   ///< body projected on the model's x-y plane, m^2
    double blockage = 0.0;       ///< frontal area / box cross-section (y size x z size)

    Vec3 body_size() const { return bodyMax - bodyMin; }
    Vec3 box_size() const { return boxMax - boxMin; }
};

/// The domain around a body with the given bounds in the model frame (xmin, xmax, ymin,
/// ymax, zmin, zmax; the body placed with model_matrix) and projected areas.
///
/// Box: the body's bounds extended by case.domain's distances, which are multiples
/// of D: `upstream` before and `downstream` behind the body along x, `lateral` on
/// both sides in y, `vertical` on both sides in z.
/// Reference values, mode Auto: length = the body's x extent; area = the planform or
/// the frontal area (case.reference.areaKind); moment origin a quarter of the x
/// extent behind the body's front, centred in y and z, in the model frame (p_m;
/// momentOriginModel), and W(p_m) in reference.momentOrigin. Mode Manual: the case's
/// values; momentOriginModel = W^-1 of the case's origin. W is mesh_to_wind_matrix.
///
/// Errors: AERO_ERR_GEOMETRY for bounds that are not finite or inverted, a body of
/// zero extent, areas that are negative or not finite, a box too large to represent,
/// and (mode Auto) a body without x extent or without the chosen projected area.
/// AERO_ERR_INVALID_CASE for domain distances or manual reference values that are not
/// positive and for an unknown area kind.
DomainInfo compute_domain(const double placedBounds[6], double frontalArea, double planformArea,
                          const Case& value);

/// The layout documented at aero_domain_json in aerocore.h.
json domain_to_json(const DomainInfo& domain);

/// The 12 edges of the far-field box as line segments: 8 vertices, 24 indices,
/// no normals; finalized (bounds computed). In wind axes: with a rotation the model-frame
/// box is mapped by meshToWind (D-032).
RenderMesh domain_box_render_mesh(const DomainInfo& domain);

} // namespace aero
