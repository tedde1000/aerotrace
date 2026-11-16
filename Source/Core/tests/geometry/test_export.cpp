// STL export for the mesher: cleaning, orientation, placement and feature patches.

#include <algorithm>
#include <cmath>
#include <map>
#include <set>
#include <string>

#include "doctest/doctest.h"
#include "geometry/surface_patches.hpp"
#include "geometry/trimesh.hpp"
#include "geometry_test_support.hpp"
#include "model/case.hpp"

using namespace aero;
using namespace geometry_test;

namespace {

std::size_t occurrences(const std::string& text, const std::string& word) {
    std::size_t count = 0;
    for (std::size_t at = text.find(word); at != std::string::npos; at = text.find(word, at + 1)) ++count;
    return count;
}

void check_reload(const std::string& path, std::size_t triangles, double volume) {
    const TriMesh again = load_trimesh(path);
    CHECK(again.triangle_count() == triangles);
    const GeometryReport report = validate_trimesh(again);
    CHECK(report.meshable);
    CHECK(report.orientation == "outward");
    CHECK(report.enclosedVolume == doctest::Approx(volume).epsilon(1e-6));
}

/// Patch per tag: every patch holds one tag only and every tag lies in one patch.
std::map<std::string, std::set<std::size_t>> patches_per_tag(const Wing& wing,
                                                              const geometry_detail::PatchPartition& p) {
    std::map<std::string, std::set<std::size_t>> perTag;
    for (std::size_t t = 0; t < wing.tags.size(); ++t) perTag[wing.tags[t]].insert(p.patchOf[t]);
    return perTag;
}

} // namespace

TEST_CASE("without feature patches the cube exports as one full-precision ASCII solid") {
    const std::string path = tmp_path("export-cube.stl");
    const SurfaceExport info = export_surface_stl(cube(), Mat4::identity(), path, false);
    CHECK(info.triangles == 12);
    CHECK(info.removedTriangles == 0);
    CHECK(info.patches == 1);
    CHECK(info.unresolvedSharpEdges == 0);
    CHECK_FALSE(info.flipped);
    CHECK(info.enclosedVolume == doctest::Approx(1.0).epsilon(1e-14));
    CHECK(info.surfaceArea == doctest::Approx(6.0).epsilon(1e-14));
    const double box[6] = {0, 1, 0, 1, 0, 1};
    for (int k = 0; k < 6; ++k) CHECK(info.bounds[k] == box[k]);

    const std::string text = read_file(path);
    CHECK(text.rfind("solid surface\n", 0) == 0);
    CHECK(text.find("endsolid surface\n") != std::string::npos);
    CHECK(occurrences(text, "facet normal") == 12);
    check_reload(path, 12, 1.0);
}

TEST_CASE("the single-solid export keeps coordinates at full precision") {
    // Two vertices 1e-9 apart, far below float32 resolution at 1000 (6e-5).
    TriMesh fine = cube(1.0, {1000.0, 0.0, 0.0});
    const std::string path = tmp_path("export-precision.stl");
    export_surface_stl(fine, Mat4::identity(), path, false);
    CHECK(read_file(path).find(format_number(1000.0 + 1.0)) != std::string::npos);
    TriMesh shifted = cube(1.0, {1000.0 + 1e-9, 0.0, 0.0});
    export_surface_stl(shifted, Mat4::identity(), path, false);
    CHECK(read_file(path).find(format_number(1000.0 + 1e-9)) != std::string::npos);
}

TEST_CASE("an inward surface is reversed on export") {
    const std::string path = tmp_path("export-inward.stl");
    const SurfaceExport info = export_surface_stl(reversed(cube()), Mat4::identity(), path, false);
    CHECK(info.flipped);
    CHECK(info.enclosedVolume == doctest::Approx(1.0));
    check_reload(path, 12, 1.0);
}

TEST_CASE("degenerate and duplicate triangles are dropped on export") {
    TriMesh m = cube();
    m.points.insert(m.points.end(), {0.5, 0.0, 0.0});
    m.triangles.insert(m.triangles.end(), {0, 2, 1, 0, 1, 2, 0, 0, 1, 0, 8, 1});
    const std::string path = tmp_path("export-cleaned.stl");
    const SurfaceExport info = export_surface_stl(m, Mat4::identity(), path, false);
    CHECK(info.triangles == 12);
    CHECK(info.removedTriangles == 4);
    check_reload(path, 12, 1.0);
}

TEST_CASE("surfaces that cannot be meshed are refused before anything is written") {
    TriMesh open = cube();
    open.triangles.resize(open.triangles.size() - 3);
    TriMesh mixed = cube();
    std::swap(mixed.triangles[1], mixed.triangles[2]);
    const std::string path = tmp_path("export-refused.stl");
    std::string message;
    CHECK(error_code([&] { export_surface_stl(open, Mat4::identity(), path, true); }, &message) ==
          AERO_ERR_GEOMETRY);
    CHECK(message.find("it has 3 open edges.") != std::string::npos);
    CHECK(error_code([&] { export_surface_stl(mixed, Mat4::identity(), path, false); }, &message) ==
          AERO_ERR_GEOMETRY);
    CHECK(message.find("3 inconsistently oriented edges") != std::string::npos);
    CHECK_FALSE(file_exists(path));

    CHECK(error_code([&] { export_surface_stl(cube(), Mat4::identity(), path, true, 0.0); }) ==
          AERO_ERR_INVALID_ARGUMENT);
    CHECK(error_code([&] { export_surface_stl(cube(), Mat4::identity(), tmp_path("no-folder/x.stl"), false); }) ==
          AERO_ERR_IO);
}

TEST_CASE("placement with unit scale 0.001 scales bounds, area and volume") {
    GeometryPlacement millimetres;
    millimetres.unitScale = 0.001;
    const std::string path = tmp_path("export-mm.stl");
    const SurfaceExport info = export_surface_stl(cube(1000.0), placement_matrix(millimetres), path, true);
    CHECK(info.enclosedVolume == doctest::Approx(1.0).epsilon(1e-12));
    CHECK(info.surfaceArea == doctest::Approx(6.0).epsilon(1e-12));
    CHECK(info.bounds[1] == doctest::Approx(1.0).epsilon(1e-12));
    const SurfaceExport small = export_surface_stl(cube(), placement_matrix(millimetres), path, true);
    CHECK(small.enclosedVolume == doctest::Approx(1e-9).epsilon(1e-12));
    CHECK(small.bounds[5] == doctest::Approx(0.001).epsilon(1e-12));
}

TEST_CASE("a cube gets six patches, one per face") {
    const std::string path = tmp_path("export-cube-patches.stl");
    const SurfaceExport info = export_surface_stl(cube(), Mat4::identity(), path, true);
    CHECK(info.patches == 6);
    CHECK(info.unresolvedSharpEdges == 0);
    const std::string text = read_file(path);
    CHECK(occurrences(text, "\nsolid patch_") + (text.rfind("solid patch_1\n", 0) == 0 ? 1 : 0) == 6);
    CHECK(text.find("endsolid patch_6\n") != std::string::npos);
    CHECK(occurrences(text, "facet normal") == 12);
    check_reload(path, 12, 1.0);
    CHECK(load_trimesh(path).vertex_count() == 8);  // shared vertices written identically
}

TEST_CASE("a closed smooth sphere is split into two patches") {
    const std::string path = tmp_path("export-sphere.stl");
    const TriMesh sphere = uv_sphere(1.0, 32, 16);
    const SurfaceExport info = export_surface_stl(sphere, Mat4::identity(), path, true);
    CHECK(info.patches == 2);
    CHECK(info.unresolvedSharpEdges == 0);
    check_reload(path, sphere.triangle_count(), info.enclosedVolume);

    const auto partition = geometry_detail::feature_patches(sphere, 40.0);
    CHECK(partition.sharpEdges == 0);
    std::size_t first = 0;
    for (const std::size_t p : partition.patchOf) first += p == 0 ? 1 : 0;
    CHECK(first == sphere.triangle_count() / 2);  // two equal halves
}

TEST_CASE("NACA 0012 wing: upper, lower and two tip patches with the trailing edge between them") {
    const Wing wing = naca0012_wing(40, 8);
    REQUIRE(validate_trimesh(wing.mesh).meshable);
    const auto partition = geometry_detail::feature_patches(wing.mesh, 40.0);
    CHECK(partition.patches == 4);
    CHECK(partition.sharpEdges == 8 + 2 * 80);  // trailing edge + both tip outlines
    CHECK(partition.unresolvedSharpEdges == 0);

    const auto perTag = patches_per_tag(wing, partition);
    REQUIRE(perTag.size() == 4);
    std::set<std::size_t> used;
    for (const auto& entry : perTag) {
        CAPTURE(entry.first);
        CHECK(entry.second.size() == 1);
        used.insert(*entry.second.begin());
    }
    CHECK(used.size() == 4);  // each tag its own patch
    CHECK(*perTag.at("upper").begin() <= 1);  // the skins are the two largest patches
    CHECK(*perTag.at("lower").begin() <= 1);

    // Every trailing-edge edge (both ends at x = 1) separates two different patches.
    std::size_t trailingEdges = 0;
    for (std::size_t t = 0; t < wing.mesh.triangle_count(); ++t) {
        if (wing.tags[t] != "upper") continue;
        for (int c = 0; c < 3; ++c) {
            const std::uint32_t a = wing.mesh.triangles[3 * t + static_cast<std::size_t>(c)];
            const std::uint32_t b = wing.mesh.triangles[3 * t + static_cast<std::size_t>((c + 1) % 3)];
            if (wing.mesh.points[3 * a] != 1.0 || wing.mesh.points[3 * b] != 1.0) continue;
            ++trailingEdges;
            for (std::size_t u = 0; u < wing.mesh.triangle_count(); ++u) {
                if (u == t || wing.tags[u] != "lower") continue;
                const auto* tri = &wing.mesh.triangles[3 * u];
                if (std::count(tri, tri + 3, a) == 1 && std::count(tri, tri + 3, b) == 1) {
                    CHECK(partition.patchOf[u] != partition.patchOf[t]);
                }
            }
        }
    }
    CHECK(trailingEdges == 8);

    const std::string path = tmp_path("export-wing.stl");
    const SurfaceExport info = export_surface_stl(wing.mesh, Mat4::identity(), path, true);
    CHECK(info.patches == 4);
    CHECK(info.unresolvedSharpEdges == 0);
    check_reload(path, wing.mesh.triangle_count(), info.enclosedVolume);
    CHECK(projected_area(wing.mesh, Mat4::identity(), ProjectionAxis::Z) == doctest::Approx(4.0).epsilon(0.01));
    CHECK(projected_area(cube(), Mat4::identity(), ProjectionAxis::X) == doctest::Approx(1.0).epsilon(0.01));
}

TEST_CASE("principal axis of a symmetric matrix") {
    using geometry_detail::principal_axis;
    const Vec3 y = principal_axis({1, 0, 0, 0, 3, 0, 0, 0, 2});
    CHECK(std::fabs(y.y) == doctest::Approx(1.0));
    // Largest eigenvalue 4 along (1,1,0)/sqrt(2): [[3,1,0],[1,3,0],[0,0,1]].
    const Vec3 diagonal = principal_axis({3, 1, 0, 1, 3, 0, 0, 0, 1});
    CHECK(std::fabs(diagonal.x) == doctest::Approx(std::sqrt(0.5)));
    CHECK(diagonal.x * diagonal.y > 0.0);
    CHECK(diagonal.z == doctest::Approx(0.0));
}

TEST_CASE("the export JSON has the layout the meshing job records") {
    SurfaceExport info;
    info.triangles = 25600;
    info.patches = 4;
    info.enclosedVolume = 0.32674;
    info.bounds[1] = 1.0;
    const json out = surface_export_to_json(info);
    std::string keys;
    for (const auto& item : out.items()) keys += item.key() + ",";
    CHECK(keys == "triangles,removedTriangles,patches,unresolvedSharpEdges,flipped,enclosedVolume,surfaceArea,bounds,");
    CHECK(out["bounds"] == json::parse("[0,1,0,0,0,0]"));
    CHECK(out["flipped"] == false);
}
