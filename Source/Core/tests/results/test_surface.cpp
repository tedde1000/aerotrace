#include <doctest/doctest.h>

#include <cmath>
#include <string>
#include <vector>

#include "results/results_data.hpp"
#include "results/results_info.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

namespace {

/// z component of the render normal at the vertex with the largest z.
double normal_z_at_top(const RenderMesh& mesh) {
    std::size_t top = 0;
    for (std::size_t v = 1; v < mesh.vertex_count(); ++v) {
        if (mesh.positions[v * 3 + 2] > mesh.positions[top * 3 + 2]) top = v;
    }
    return mesh.normals[top * 3 + 2];
}

std::string rewritten_tiny_wall(const std::string& name,
                                vtkSmartPointer<vtkUnstructuredGrid> (*change)(vtkUnstructuredGrid*)) {
    const std::string dir = tiny_run(name, false, false);
    auto wall = read_grid(data_path("results/tiny/surface_flow.vtu"));
    write_grid(change(wall), join_path(dir, "surface_flow.vtu"));
    return dir;
}

} // namespace

TEST_CASE("[A] tiny's wall is one closed, outward-wound component") {
    const ResultsData data = open_results(tiny_run("surface-tiny"));
    const SurfaceTopology& wall = data.topology;
    CHECK(wall.closed);
    CHECK(wall.offendingEdges == 0);
    CHECK(wall.edges == 2217);
    CHECK(wall.triangles.size() == 1478);
    CHECK(wall.components == 1);
    CHECK(wall.componentsReversed == 0);
    CHECK(wall.enclosedVolume == doctest::Approx(0.31862).epsilon(1e-4));
}

TEST_CASE("[A] the wall normal at the highest vertex points up, whatever the winding") {
    SUBCASE("tiny") {
        const RenderMesh mesh = surface_render_mesh(open_results(tiny_run("surface-normal-tiny", false, true)));
        CHECK(normal_z_at_top(mesh) > 0.0);
    }
    SUBCASE("wing-draft") {
        const ResultsData data = open_results(wing_run("surface-normal-wing"));
        CHECK(data.topology.closed);
        CHECK(data.surface->GetNumberOfPoints() == 6257);
        CHECK(data.topology.triangles.size() == 12510);
        CHECK(normal_z_at_top(surface_render_mesh(data)) > 0.0);
    }
    SUBCASE("tiny with every triangle reversed") {
        const ResultsData data = open_results(rewritten_tiny_wall("surface-normal-reversed", reversed_winding));
        CHECK(data.topology.closed);
        CHECK(data.topology.componentsReversed == 1);
        CHECK(data.topology.enclosedVolume == doctest::Approx(0.31862).epsilon(1e-4));
        const RenderMesh mesh = surface_render_mesh(data);
        CHECK(normal_z_at_top(mesh) > 0.0);
        // The triangles were flipped too: their winding encloses a positive volume.
        double volume = 0.0;
        for (std::size_t i = 0; i < mesh.indices.size(); i += 3) {
            const float* a = &mesh.positions[mesh.indices[i] * 3];
            const float* b = &mesh.positions[mesh.indices[i + 1] * 3];
            const float* c = &mesh.positions[mesh.indices[i + 2] * 3];
            volume += (a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0]) +
                       a[2] * (b[0] * c[1] - b[1] * c[0])) / 6.0;
        }
        CHECK(volume == doctest::Approx(0.31862).epsilon(1e-3));
    }
}

TEST_CASE("[A] a wall with a missing triangle is not closed") {
    const ResultsData data = open_results(rewritten_tiny_wall(
        "surface-open", [](vtkUnstructuredGrid* grid) { return without_cell(grid, 0); }));
    CHECK(!data.topology.closed);
    CHECK(data.topology.offendingEdges == 3);
    CHECK(data.topology.componentsReversed == 0);
    bool flagged = false;
    for (const Issue& issue : data.issues) {
        if (issue.code != "surfaceNotClosed") continue;
        flagged = true;
        CHECK(issue.severity == Severity::Warning);
        CHECK(contains(issue.message, "3 edges"));
    }
    CHECK(flagged);
    // Normals as wound: the render mesh still exists.
    CHECK(surface_render_mesh(data).vertex_count() == 741);
}

TEST_CASE("[A] a closed box of quadrilaterals: area, volume and triangles") {
    const std::string dir = fresh_dir("surface-box");
    auto box = quad_box(1.0, 2.0, 3.0);
    set_su2_arrays(box, [](const double* p) { return p[0]; }, [](const double*, double* v) { v[0] = 1.0; v[1] = v[2] = 0.0; });
    write_grid(box, join_path(dir, "surface_flow.vtu"));
    write_snapshot(dir, generated_case());
    const ResultsData data = open_results(dir);
    CHECK(data.topology.closed);
    CHECK(data.topology.triangles.size() == 12);
    CHECK(data.topology.edges == 18);
    CHECK(data.topology.area == doctest::Approx(22.0));
    CHECK(data.topology.enclosedVolume == doctest::Approx(6.0));
    // SU2's dual faces on rectangles: a quarter of each face per corner.
    const Vec3& corner = data.topology.nodeArea[0]; // (0, 0, 0)
    CHECK(corner.x == doctest::Approx(-1.5));
    CHECK(corner.y == doctest::Approx(-0.75));
    CHECK(corner.z == doctest::Approx(-0.5));
}

TEST_CASE("[A] surface render mesh: one vertex per node, unit normals, every surface field") {
    const ResultsData data = open_results(tiny_run("surface-render"));
    const RenderMesh mesh = surface_render_mesh(data);
    CHECK(mesh.vertex_count() == 741);
    CHECK(mesh.indices.size() == 3 * 1478);
    CHECK(mesh.primitive == AERO_PRIMITIVE_TRIANGLES);
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        const double length = std::sqrt(mesh.normals[v * 3] * mesh.normals[v * 3] +
                                        mesh.normals[v * 3 + 1] * mesh.normals[v * 3 + 1] +
                                        mesh.normals[v * 3 + 2] * mesh.normals[v * 3 + 2]);
        REQUIRE(length == doctest::Approx(1.0).epsilon(1e-5));
    }
    std::vector<std::string> surfaceIds;
    for (const FieldInfo& info : data.fields) {
        if (info.onSurface) surfaceIds.push_back(info.id);
    }
    REQUIRE(mesh.fields.size() == surfaceIds.size());
    for (std::size_t i = 0; i < mesh.fields.size(); ++i) CHECK(mesh.fields[i].name == surfaceIds[i]);
    CHECK(mesh.find_field("qCriterion") == nullptr);
    const RenderField* cp = mesh.find_field("pressureCoefficient");
    REQUIRE(cp != nullptr);
    CHECK(cp->values[10] == doctest::Approx(data.surface->GetPointData()->GetArray("pressureCoefficient")->GetComponent(10, 0)));
    const auto error = error_of([&] { surface_render_mesh(open_results(tiny_run("surface-render-none", true, false))); });
    CHECK(error.first == AERO_ERR_NOT_FOUND);
    CHECK(contains(error.second, "surface_flow.vtu"));
}

TEST_CASE("[A] info: the documented layout with files, physics, free stream, wall and issues") {
    const json info = results_info_json(open_results(tiny_run("info-tiny")));
    std::vector<std::string> keys;
    for (const auto& item : info.items()) keys.push_back(item.key());
    CHECK(keys == std::vector<std::string>{"points", "cells", "bounds", "fields", "files", "physics", "freeStream",
                                           "surface", "issues"});
    CHECK(info["points"] == 1242);
    CHECK(info["cells"] == 4267);
    CHECK(info["bounds"]["min"][0].get<double>() == doctest::Approx(-10.0));
    CHECK(info["bounds"]["max"][1].get<double>() == doctest::Approx(12.0));
    REQUIRE(info["fields"].size() == 13);
    CHECK(info["fields"][12]["id"] == "qCriterion");
    CHECK(info["fields"][12]["onSurface"] == false);
    const json& pressure = info["fields"][0];
    std::vector<std::string> fieldKeys;
    for (const auto& item : pressure.items()) fieldKeys.push_back(item.key());
    CHECK(fieldKeys == std::vector<std::string>{"id", "label", "unit", "kind", "group", "range", "onVolume",
                                                "onSurface", "source", "definition"});
    CHECK(pressure["id"] == "pressure");
    CHECK(pressure["kind"] == "scalar");
    CHECK(pressure["range"].size() == 2);
    // The range covers the volume and the wall nodes together.
    const ResultsData data = open_results(tiny_run("info-range"));
    double low = 1e300, high = -1e300;
    for (vtkUnstructuredGrid* grid : {data.volume.Get(), data.surface.Get()}) {
        vtkDataArray* values = grid->GetPointData()->GetArray("pressure");
        for (vtkIdType node = 0; node < values->GetNumberOfTuples(); ++node) {
            low = std::min(low, values->GetComponent(node, 0));
            high = std::max(high, values->GetComponent(node, 0));
        }
    }
    CHECK(pressure["range"][0].get<double>() == low);
    CHECK(pressure["range"][1].get<double>() == high);
    CHECK(info["fields"][3]["kind"] == "magnitude");
    CHECK(info["files"]["volume"] == true);
    CHECK(info["files"]["surface"] == true);
    CHECK(info["physics"] == "inviscid");
    CHECK(info["freeStream"]["speed"].get<double>() == doctest::Approx(30.0));
    CHECK(info["freeStream"]["density"].get<double>() == doctest::Approx(1.225));
    CHECK(info["freeStream"]["temperature"].get<double>() == doctest::Approx(288.15));
    CHECK(info["freeStream"]["dynamicPressure"].get<double>() == doctest::Approx(551.25));
    CHECK(info["freeStream"]["pressureScale"].get<double>() == doctest::Approx(1102.5));
    CHECK(info["surface"]["points"] == 741);
    CHECK(info["surface"]["triangles"] == 1478);
    CHECK(info["surface"]["closed"] == true);
    CHECK(info["surface"]["components"] == 1);
    std::vector<std::string> codes;
    for (const json& issue : info["issues"]) {
        codes.push_back(issue["code"].get<std::string>());
        CHECK(issue.size() == 3);
    }
    CHECK(codes == std::vector<std::string>{"totalPressureAboveFreeStream", "inviscid"});
    CHECK(info["issues"][0]["severity"] == "warning");
    CHECK(info["issues"][1]["severity"] == "info");
}

TEST_CASE("[A] info of a run with a wall only uses the wall's counts") {
    const json info = results_info_json(open_results(tiny_run("info-wall-only", false, true)));
    CHECK(info["points"] == 741);
    CHECK(info["cells"] == 1478);
    CHECK(info["files"]["volume"] == false);
    CHECK(info["fields"][0]["onVolume"] == false);
    const json volumeOnly = results_info_json(open_results(tiny_run("info-volume-only", true, false)));
    CHECK(volumeOnly["surface"].is_null());
}
