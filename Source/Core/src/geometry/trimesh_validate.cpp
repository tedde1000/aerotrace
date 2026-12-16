// Validation of a triangle surface: the checks that decide whether a volume mesh
// can be attempted.

#include <string>

#include "geometry/surface_topology.hpp"
#include "geometry/trimesh.hpp"

namespace aero {

namespace {

std::string count_of(std::size_t n, const char* singular, const char* plural) {
    return std::to_string(n) + " " + (n == 1 ? singular : plural);
}

void add_issue(std::vector<Issue>& issues, Severity severity, const char* code, std::string message) {
    Issue issue;
    issue.severity = severity;
    issue.code = code;
    issue.message = std::move(message);
    issues.push_back(std::move(issue));
}

std::vector<Issue> report_issues(const GeometryReport& r, bool anyTriangle,
                                 const std::vector<std::string>& readerWarnings) {
    std::vector<Issue> issues;
    if (!anyTriangle) {
        add_issue(issues, Severity::Error, "no_valid_triangles",
                  "No triangle is left after removing degenerate and duplicate triangles.");
    }
    if (r.openEdges > 0) {
        add_issue(issues, Severity::Error, "open_edges",
                  "The surface has " + count_of(r.openEdges, "open edge", "open edges") +
                      " (used by only one triangle), so it does not enclose a volume. Close the holes "
                      "in the modelling program.");
    }
    if (r.nonManifoldEdges > 0) {
        add_issue(issues, Severity::Error, "non_manifold_edges",
                  "The surface has " +
                      count_of(r.nonManifoldEdges, "non-manifold edge", "non-manifold edges") +
                      " (shared by more than two triangles). Every edge of a closed surface must join "
                      "exactly two triangles.");
    }
    if (r.inconsistentEdges > 0) {
        add_issue(issues, Severity::Error, "inconsistent_orientation",
                  count_of(r.inconsistentEdges, "edge joins", "edges join") +
                      " two triangles that face opposite ways, so inside and outside cannot be told "
                      "apart. Make the triangle orientation consistent in the modelling program.");
    }
    if (r.degenerateTriangles > 0) {
        add_issue(issues, Severity::Warning, "degenerate_triangles",
                  count_of(r.degenerateTriangles, "degenerate triangle (zero area or a repeated vertex) is",
                           "degenerate triangles (zero area or a repeated vertex) are") +
                      " ignored by these checks and removed on export.");
    }
    if (r.duplicateTriangles > 0) {
        add_issue(issues, Severity::Warning, "duplicate_triangles",
                  count_of(r.duplicateTriangles, "duplicate triangle (the same three vertices as an "
                                                 "earlier triangle) is",
                           "duplicate triangles (the same three vertices as an earlier triangle) are") +
                      " ignored by these checks and removed on export.");
    }
    if (r.orientation == "inward") {
        add_issue(issues, Severity::Warning, "inward_orientation",
                  "The triangles face inwards (the enclosed volume is negative); the export reverses them.");
    }
    if (r.components > 1) {
        add_issue(issues, Severity::Info, "multiple_components",
                  "The surface consists of " + std::to_string(r.components) +
                      " separate parts. They are treated as one body for the domain, the mesh and the forces.");
    }
    constexpr std::size_t kListedWarnings = 10;
    for (std::size_t i = 0; i < readerWarnings.size() && i < kListedWarnings; ++i) {
        add_issue(issues, Severity::Info, "reader_warning",
                  "The file reader reported: " + readerWarnings[i] +
                      " (this concerns data the core does not use, such as materials or animations, "
                      "unless the checks above say otherwise).");
    }
    if (readerWarnings.size() > kListedWarnings) {
        add_issue(issues, Severity::Info, "reader_warning",
                  "The file reader reported " + std::to_string(readerWarnings.size() - kListedWarnings) +
                      " further warnings that are not listed.");
    }
    add_issue(issues, Severity::Info, "self_intersections_not_checked",
              "Self-intersections are not detected: a surface that passes these checks can still cross "
              "itself, and the mesher then fails.");
    return issues;
}

} // namespace

namespace geometry_detail {

SurfaceAnalysis analyse_surface(const TriMesh& mesh) {
    SurfaceAnalysis a;
    a.classes = classify_triangles(mesh);
    a.edges = build_edge_table(mesh, a.classes.kept);

    GeometryReport& r = a.report;
    for (const EdgeInfo& edge : a.edges.edges) {
        if (edge.count == 1) ++r.openEdges;
        else if (edge.count > 2) ++r.nonManifoldEdges;
        else if (edge.inconsistent) ++r.inconsistentEdges;
    }
    r.degenerateTriangles = a.classes.degenerate;
    r.duplicateTriangles = a.classes.duplicate;
    r.components = count_components(mesh, a.edges, a.classes.kept);
    r.enclosedVolume = signed_volume(mesh, a.classes.kept);
    r.surfaceArea = surface_area(mesh, a.classes.kept);

    const bool anyTriangle = !a.classes.kept.empty();
    r.watertight = anyTriangle && r.openEdges == 0 && r.nonManifoldEdges == 0;
    if (!r.watertight) r.orientation = "open";
    else if (r.inconsistentEdges > 0) r.orientation = "inconsistent";
    else if (r.enclosedVolume > 0.0) r.orientation = "outward";
    else r.orientation = "inward";
    r.meshable = r.watertight && r.inconsistentEdges == 0;
    r.issues = report_issues(r, anyTriangle, mesh.readerWarnings);
    return a;
}

} // namespace geometry_detail

GeometryReport validate_trimesh(const TriMesh& mesh) {
    return geometry_detail::analyse_surface(mesh).report;
}

json geometry_report_to_json(const GeometryReport& report) {
    json out = json::object();
    out["watertight"] = report.watertight;
    out["meshable"] = report.meshable;
    out["orientation"] = report.orientation;
    out["openEdges"] = report.openEdges;
    out["nonManifoldEdges"] = report.nonManifoldEdges;
    out["inconsistentEdges"] = report.inconsistentEdges;
    out["degenerateTriangles"] = report.degenerateTriangles;
    out["duplicateTriangles"] = report.duplicateTriangles;
    out["components"] = report.components;
    out["enclosedVolume"] = report.enclosedVolume;
    out["surfaceArea"] = report.surfaceArea;
    out["selfIntersections"] = nullptr;  // not checked (see the info issue)
    json issues = json::array();
    for (const Issue& issue : report.issues) issues.push_back(issue_to_json(issue));
    out["issues"] = issues;
    return out;
}

} // namespace aero
