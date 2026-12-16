#pragma once

// Interface of the geometry module (implemented in src/geometry/*.cpp).
// Other modules and the C glue use only what is declared here.

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "common/json_util.hpp"
#include "common/math.hpp"
#include "model/case.hpp"
#include "render/render_mesh.hpp"

namespace aero {

/// A welded triangle surface in file coordinates and file units.
struct TriMesh {
    std::vector<double> points;            ///< x, y, z per vertex
    std::vector<std::uint32_t> triangles;  ///< three vertex indices per triangle
    std::string format;                    ///< stl | obj | ply | gltf | glb
    std::string path;                      ///< file it was read from
    double weldTolerance = 0.0;            ///< tolerance the loader welded with (file units)
    std::size_t mergedWithinTolerance = 0; ///< distinct input positions moved onto a vertex within it
    std::vector<std::string> readerWarnings;  ///< warnings of the file reader, each once

    std::size_t vertex_count() const { return points.size() / 3; }
    std::size_t triangle_count() const { return triangles.size() / 3; }
};

struct LoadOptions {
    double weldTolerance = 0.0;  ///< absolute, in file units; 0 = automatic
};

/// Reads STL (ASCII or binary), OBJ, PLY, glTF or GLB, triangulates polygons and
/// welds coincident vertices. Degenerate and duplicate triangles are kept so that
/// validation can report them. Throws AERO_ERR_IO (missing/unreadable),
/// AERO_ERR_UNSUPPORTED (unknown extension) or AERO_ERR_FORMAT (no triangles).
TriMesh load_trimesh(const std::string& path, const LoadOptions& options = {});

/// {"format","path","vertices","triangles","bounds":{"min":[],"max":[]},"size":[],
///  "surfaceArea","components","weld":{"tolerance","mergedWithinTolerance"},
///  "readerWarnings":[text]} in file
/// units. Area and components count the non-degenerate, de-duplicated triangles.
json geometry_info_to_json(const TriMesh& mesh);

struct GeometryReport {
    bool watertight = false;   ///< no open and no non-manifold edges
    bool meshable = false;     ///< a volume mesh can be attempted
    std::string orientation;   ///< outward | inward | inconsistent | open
    std::size_t openEdges = 0;
    std::size_t nonManifoldEdges = 0;
    std::size_t inconsistentEdges = 0;
    std::size_t degenerateTriangles = 0;
    std::size_t duplicateTriangles = 0;
    std::size_t components = 0;
    double enclosedVolume = 0.0;  ///< signed, file units cubed
    double surfaceArea = 0.0;
    std::vector<Issue> issues;
};

GeometryReport validate_trimesh(const TriMesh& mesh);
json geometry_report_to_json(const GeometryReport& report);

/// Triangles with normals that are smooth except across edges sharper than the
/// crease angle (vertices are duplicated there). File coordinates.
RenderMesh surface_render_mesh(const TriMesh& mesh, double creaseAngleDeg = 40.0);

/// Line segments along defective edges with the per-vertex field "defectKind":
/// 1 open, 2 non-manifold, 3 inconsistently oriented. File coordinates.
RenderMesh defect_edges_render_mesh(const TriMesh& mesh);

/// Bounds after `placement` (xmin, xmax, ymin, ymax, zmin, zmax).
void placed_bounds(const TriMesh& mesh, const Mat4& placement, double outBounds[6]);

enum class ProjectionAxis { X, Y, Z };

/// Silhouette area of the placed surface seen along an axis of the wind frame
/// (X: frontal area, Z: planform area). The projected triangles are cut by 4096 row
/// lines through the centres of equal strips across the shorter side of the
/// silhouette's bounding box; on each line the covered length is the exact union of
/// the triangle intervals, and the area is strip height times total length. Exact for
/// outlines that are straight across the rows; otherwise the error comes only from the
/// row sampling: about half a strip height times the outline's extent along the rows
/// at its top and bottom, below 0.05 % for a wing seen from the front (rows across the
/// thickness) and below 0.001 % for compact outlines.
double projected_area(const TriMesh& mesh, const Mat4& placement, ProjectionAxis axis);

struct SurfaceExport {
    std::size_t triangles = 0;             ///< written
    std::size_t removedTriangles = 0;      ///< degenerate or duplicate, dropped
    std::size_t patches = 0;               ///< solids written (1 without feature patches)
    std::size_t unresolvedSharpEdges = 0;  ///< sharp edges still inside a patch (0 without patches)
    bool flipped = false;                  ///< orientation was inward and was reversed
    double enclosedVolume = 0.0;           ///< m^3 after placement, positive
    double surfaceArea = 0.0;              ///< m^2 after placement
    double bounds[6] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
};

/// Writes the placed surface for the mesher, without degenerate and duplicate
/// triangles and reversed if its volume is negative. With `featurePatches` an ASCII
/// STL with one `solid patch_N` per patch (N = 1 the largest; coordinates written with
/// format_number, so shared vertices stay identical), patches being bounded by edges
/// sharper than `featureAngleDeg` (so the mesher keeps those edges; algorithm in
/// surface_patches.hpp); otherwise an ASCII STL with the single solid "surface". Both
/// write every coordinate at full double precision.
/// Throws AERO_ERR_GEOMETRY naming the defects if the surface is not meshable.
SurfaceExport export_surface_stl(const TriMesh& mesh, const Mat4& placement,
                                 const std::string& path, bool featurePatches,
                                 double featureAngleDeg = 40.0);
json surface_export_to_json(const SurfaceExport& info);

} // namespace aero

/// The opaque handle of the C API.
struct aero_geometry {
    aero::TriMesh mesh;
};
