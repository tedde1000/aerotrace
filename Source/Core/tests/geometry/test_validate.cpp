// Validation: the exact definitions of the specification, case by case.

#include <string>

#include "doctest/doctest.h"
#include "geometry/trimesh.hpp"
#include "geometry_test_support.hpp"

using namespace aero;
using namespace geometry_test;

namespace {

std::string issue_codes(const GeometryReport& report) {
    std::string codes;
    for (const Issue& issue : report.issues) {
        const char* severity = issue.severity == Severity::Error ? "E" : issue.severity == Severity::Warning ? "W" : "I";
        codes += std::string(severity) + ":" + issue.code + ",";
    }
    return codes;
}

const Issue* find_issue(const GeometryReport& report, const std::string& code) {
    for (const Issue& issue : report.issues) {
        if (issue.code == code) return &issue;
    }
    return nullptr;
}

} // namespace

TEST_CASE("a closed outward cube is meshable") {
    const GeometryReport r = validate_trimesh(cube());
    CHECK(r.watertight);
    CHECK(r.meshable);
    CHECK(r.orientation == "outward");
    CHECK(r.openEdges == 0);
    CHECK(r.nonManifoldEdges == 0);
    CHECK(r.inconsistentEdges == 0);
    CHECK(r.degenerateTriangles == 0);
    CHECK(r.duplicateTriangles == 0);
    CHECK(r.components == 1);
    CHECK(r.enclosedVolume == doctest::Approx(1.0).epsilon(1e-14));
    CHECK(r.surfaceArea == doctest::Approx(6.0).epsilon(1e-14));
    CHECK(issue_codes(r) == "I:self_intersections_not_checked,");
    CHECK(find_issue(r, "self_intersections_not_checked")->message.find("not detected") != std::string::npos);
}

TEST_CASE("an inward cube is meshable with a warning") {
    const GeometryReport r = validate_trimesh(reversed(cube()));
    CHECK(r.enclosedVolume == doctest::Approx(-1.0));
    CHECK(r.orientation == "inward");
    CHECK(r.meshable);
    CHECK(issue_codes(r) == "W:inward_orientation,I:self_intersections_not_checked,");
}

TEST_CASE("a cube with one triangle removed has three open edges") {
    TriMesh open = cube();
    open.triangles.resize(open.triangles.size() - 3);
    const GeometryReport r = validate_trimesh(open);
    CHECK(r.openEdges == 3);
    CHECK_FALSE(r.watertight);
    CHECK(r.orientation == "open");
    CHECK_FALSE(r.meshable);
    CHECK(issue_codes(r) == "E:open_edges,I:self_intersections_not_checked,");
    CHECK(find_issue(r, "open_edges")->message.find("3 open edges") != std::string::npos);
}

TEST_CASE("one reversed triangle makes its three edges inconsistent") {
    TriMesh mixed = cube();
    std::swap(mixed.triangles[1], mixed.triangles[2]);
    const GeometryReport r = validate_trimesh(mixed);
    CHECK(r.inconsistentEdges == 3);
    CHECK(r.watertight);
    CHECK(r.orientation == "inconsistent");
    CHECK_FALSE(r.meshable);
    CHECK(issue_codes(r) == "E:inconsistent_orientation,I:self_intersections_not_checked,");
}

TEST_CASE("degenerate and duplicate triangles are counted and left out of the edge checks") {
    TriMesh m = cube();
    m.points.insert(m.points.end(), {0.5, 0.0, 0.0});  // vertex 8, on the edge 0-1
    m.triangles.insert(m.triangles.end(), {0, 2, 1,     // exact duplicate of triangle 0
                                           0, 1, 2,     // same vertices, reversed: also a duplicate
                                           0, 0, 1,     // repeated vertex: degenerate
                                           0, 8, 1});   // zero area: degenerate
    const GeometryReport r = validate_trimesh(m);
    CHECK(r.degenerateTriangles == 2);
    CHECK(r.duplicateTriangles == 2);
    CHECK(r.watertight);
    CHECK(r.meshable);
    CHECK(r.orientation == "outward");
    CHECK(r.enclosedVolume == doctest::Approx(1.0));
    CHECK(r.surfaceArea == doctest::Approx(6.0));
    CHECK(issue_codes(r) ==
          "W:degenerate_triangles,W:duplicate_triangles,I:self_intersections_not_checked,");
    CHECK(find_issue(r, "degenerate_triangles")->message.rfind("2 degenerate triangles", 0) == 0);
}

TEST_CASE("degenerate by area uses 1e-12 times the squared box diagonal") {
    TriMesh m = cube();
    const double diagonal2 = 3.0;
    m.points.insert(m.points.end(), {0.5, 0.0, 1e-12 * diagonal2});  // area 0.5e-12 * d^2 <= limit
    m.points.insert(m.points.end(), {0.5, 0.0, 4e-12 * diagonal2});  // area 2e-12 * d^2 > limit
    m.triangles.insert(m.triangles.end(), {0, 8, 1, 0, 9, 1});
    const GeometryReport r = validate_trimesh(m);
    CHECK(r.degenerateTriangles == 1);
}

TEST_CASE("two separate cubes are two components") {
    const GeometryReport r = validate_trimesh(combined(cube(), cube(1.0, {3.0, 0.0, 0.0})));
    CHECK(r.components == 2);
    CHECK(r.meshable);
    CHECK(r.enclosedVolume == doctest::Approx(2.0));
    CHECK(issue_codes(r) == "I:multiple_components,I:self_intersections_not_checked,");
}

TEST_CASE("a fin on a cube edge makes it non-manifold") {
    TriMesh m = cube();
    m.points.insert(m.points.end(), {0.5, -1.0, -1.0});
    m.triangles.insert(m.triangles.end(), {0, 1, 8});
    const GeometryReport r = validate_trimesh(m);
    CHECK(r.nonManifoldEdges == 1);
    CHECK(r.openEdges == 2);
    CHECK(r.components == 1);
    CHECK_FALSE(r.watertight);
    CHECK_FALSE(r.meshable);
    CHECK(r.orientation == "open");
    CHECK(issue_codes(r) == "E:open_edges,E:non_manifold_edges,I:self_intersections_not_checked,");
}

TEST_CASE("a surface with only degenerate triangles is not watertight") {
    TriMesh m;
    m.points = {0, 0, 0, 1, 0, 0, 2, 0, 0};
    m.triangles = {0, 1, 2, 0, 0, 1};
    const GeometryReport r = validate_trimesh(m);
    CHECK(r.degenerateTriangles == 2);
    CHECK_FALSE(r.watertight);
    CHECK_FALSE(r.meshable);
    CHECK(r.orientation == "open");
    CHECK(r.components == 0);
    CHECK(issue_codes(r) ==
          "E:no_valid_triangles,W:degenerate_triangles,I:self_intersections_not_checked,");
}

TEST_CASE("the report JSON follows the documented layout") {
    const json out = geometry_report_to_json(validate_trimesh(reversed(cube())));
    std::string keys;
    for (const auto& item : out.items()) keys += item.key() + ",";
    CHECK(keys == "watertight,meshable,orientation,openEdges,nonManifoldEdges,inconsistentEdges,"
                  "degenerateTriangles,duplicateTriangles,components,enclosedVolume,surfaceArea,"
                  "selfIntersections,issues,");
    CHECK(out["selfIntersections"].is_null());
    CHECK(out["orientation"] == "inward");
    CHECK(out["enclosedVolume"].get<double>() == doctest::Approx(-1.0));
    REQUIRE(out["issues"].size() == 2);
    CHECK(out["issues"][0]["severity"] == "warning");
    CHECK(out["issues"][0]["code"] == "inward_orientation");
    CHECK(out["issues"][1]["severity"] == "info");
}
