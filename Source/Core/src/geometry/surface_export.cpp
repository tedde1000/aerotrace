// The placed, cleaned surface written as STL for the mesher.

#include <algorithm>
#include <numeric>
#include <string>
#include <utility>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "geometry/surface_patches.hpp"
#include "geometry/surface_topology.hpp"
#include "geometry/trimesh.hpp"

namespace aero {

namespace {

using geometry_detail::area_vector;
using geometry_detail::corner_vertex;
using geometry_detail::vertex_of;

std::string count_of(std::size_t n, const char* singular, const char* plural) {
    return std::to_string(n) + " " + (n == 1 ? singular : plural);
}

std::string unmeshable_message(const GeometryReport& r) {
    std::vector<std::string> defects;
    if (r.openEdges > 0) defects.push_back(count_of(r.openEdges, "open edge", "open edges"));
    if (r.nonManifoldEdges > 0) {
        defects.push_back(count_of(r.nonManifoldEdges, "non-manifold edge", "non-manifold edges"));
    }
    if (r.inconsistentEdges > 0) {
        defects.push_back(
            count_of(r.inconsistentEdges, "inconsistently oriented edge", "inconsistently oriented edges"));
    }
    if (defects.empty()) {
        return "The surface cannot be meshed: no triangle is left after removing degenerate and duplicate "
               "triangles.";
    }
    std::string list = defects[0];
    for (std::size_t i = 1; i < defects.size(); ++i) list += (i + 1 == defects.size() ? " and " : ", ") + defects[i];
    return "The surface cannot be meshed: it has " + list +
           ". It must be closed, with every edge joining exactly two consistently oriented triangles.";
}

std::string triple(const Vec3& v) {
    return format_number(v.x) + " " + format_number(v.y) + " " + format_number(v.z);
}

/// One `solid` per patch, coordinates with format_number (full precision, and shared
/// vertices written identically). Feature patches are named "patch_N", a plain
/// single solid "surface".
std::string ascii_stl(const TriMesh& s, const geometry_detail::PatchPartition& patches, bool featurePatches) {
    std::vector<std::vector<std::size_t>> members(patches.patches);
    for (std::size_t t = 0; t < s.triangle_count(); ++t) members[patches.patchOf[t]].push_back(t);
    std::string out;
    out.reserve(s.triangle_count() * 260);
    for (std::size_t p = 0; p < members.size(); ++p) {
        const std::string name = featurePatches ? "patch_" + std::to_string(p + 1) : std::string("surface");
        out += "solid " + name + "\n";
        for (const std::size_t t : members[p]) {
            out += "  facet normal " + triple(normalized(area_vector(s, t))) + "\n    outer loop\n";
            for (int corner = 0; corner < 3; ++corner) {
                out += "      vertex " + triple(vertex_of(s, corner_vertex(s, t, corner))) + "\n";
            }
            out += "    endloop\n  endfacet\n";
        }
        out += "endsolid " + name + "\n";
    }
    return out;
}

} // namespace

SurfaceExport export_surface_stl(const TriMesh& mesh, const Mat4& placement, const std::string& path,
                                 bool featurePatches, double featureAngleDeg) {
    using namespace geometry_detail;
    if (!(featureAngleDeg > 0.0 && featureAngleDeg < 180.0)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The feature angle must lie between 0 and 180 degrees.");
    }
    const SurfaceAnalysis analysis = analyse_surface(mesh);
    if (!analysis.report.meshable) fail(AERO_ERR_GEOMETRY, unmeshable_message(analysis.report));

    // The placed surface without degenerate and duplicate triangles.
    TriMesh placed;
    placed.points.reserve(mesh.points.size());
    for (std::size_t i = 0; i < mesh.vertex_count(); ++i) {
        const Vec3 p = placement.transform_point(vertex_of(mesh, static_cast<std::uint32_t>(i)));
        placed.points.insert(placed.points.end(), {p.x, p.y, p.z});
    }
    for (const std::size_t t : analysis.classes.kept) {
        for (int c = 0; c < 3; ++c) placed.triangles.push_back(corner_vertex(mesh, t, c));
    }
    std::vector<std::size_t> all(placed.triangle_count());
    std::iota(all.begin(), all.end(), std::size_t{0});

    SurfaceExport info;
    double volume = signed_volume(placed, all);
    if (volume < 0.0) {
        for (std::size_t t = 0; t < placed.triangle_count(); ++t) {
            std::swap(placed.triangles[3 * t + 1], placed.triangles[3 * t + 2]);
        }
        info.flipped = true;
        volume = -volume;
    }
    info.triangles = placed.triangle_count();
    info.removedTriangles = analysis.classes.degenerate + analysis.classes.duplicate;
    info.enclosedVolume = volume;
    info.surfaceArea = surface_area(placed, all);
    bool first = true;
    for (const std::uint32_t v : placed.triangles) {
        const Vec3 p = vertex_of(placed, v);
        const double c[3] = {p.x, p.y, p.z};
        for (int k = 0; k < 3; ++k) {
            info.bounds[2 * k] = first ? c[k] : std::min(info.bounds[2 * k], c[k]);
            info.bounds[2 * k + 1] = first ? c[k] : std::max(info.bounds[2 * k + 1], c[k]);
        }
        first = false;
    }

    if (featurePatches) {
        const PatchPartition patches = feature_patches(placed, featureAngleDeg);
        info.patches = patches.patches;
        info.unresolvedSharpEdges = patches.unresolvedSharpEdges;
        write_file(path, ascii_stl(placed, patches, true));
    } else {
        PatchPartition single;  // one solid; sharp edges are not looked for
        single.patches = 1;
        single.patchOf.assign(placed.triangle_count(), 0);
        info.patches = 1;
        write_file(path, ascii_stl(placed, single, false));
    }
    return info;
}

json surface_export_to_json(const SurfaceExport& info) {
    json out = json::object();
    out["triangles"] = info.triangles;
    out["removedTriangles"] = info.removedTriangles;
    out["patches"] = info.patches;
    out["unresolvedSharpEdges"] = info.unresolvedSharpEdges;
    out["flipped"] = info.flipped;
    out["enclosedVolume"] = info.enclosedVolume;
    out["surfaceArea"] = info.surfaceArea;
    json bounds = json::array();
    for (const double b : info.bounds) bounds.push_back(b);
    out["bounds"] = bounds;
    return out;
}

} // namespace aero
