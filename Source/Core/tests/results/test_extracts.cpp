#include <doctest/doctest.h>

#include <cmath>
#include <limits>
#include <string>

#include "results/results_data.hpp"
#include "results/volume_extracts.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

namespace {

/// Generated tetrahedra in [0,1]^3 with file Pressure = x (Cp = 2x) and Velocity (1, 0, 0).
std::string linear_run(const std::string& name) {
    const std::string dir = fresh_dir(name);
    auto volume = tet_box(4, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0});
    set_su2_arrays(volume, [](const double* p) { return 2.0 * p[0]; },
                   [](const double*, double* v) { v[0] = 1.0; v[1] = v[2] = 0.0; });
    write_grid(volume, join_path(dir, "flow.vtu"));
    write_snapshot(dir, generated_case());
    return dir;
}

} // namespace

TEST_CASE("[B] slice: a plane through tiny, every vertex on it, every volume field carried") {
    const ResultsData data = open_results(tiny_run("slice-tiny"));
    const double origin[3] = {0.5, 0.0, 0.0};
    const double normal[3] = {2.0, 0.0, 0.0};
    const RenderMesh mesh = slice_render_mesh(data, origin, normal);
    REQUIRE(mesh.vertex_count() > 0);
    CHECK(mesh.indices.size() % 3 == 0);
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        REQUIRE(std::fabs(mesh.positions[v * 3] - 0.5) < 1e-5);
        REQUIRE(mesh.normals[v * 3] == 1.0f);
        REQUIRE(mesh.normals[v * 3 + 1] == 0.0f);
    }
    std::size_t volumeFields = 0;
    for (const FieldInfo& field : data.fields) {
        if (!field.onVolume) continue;
        ++volumeFields;
        CHECK_MESSAGE(mesh.find_field(field.id) != nullptr, field.id);
    }
    CHECK(mesh.fields.size() == volumeFields);
    const double outside[3] = {100.0, 0.0, 0.0};
    const RenderMesh empty = slice_render_mesh(data, outside, normal);
    CHECK(empty.vertex_count() == 0);
    CHECK(empty.indices.empty());
}

TEST_CASE("[B] slice: fields are interpolated linearly") {
    const ResultsData data = open_results(linear_run("slice-linear"));
    const double origin[3] = {0.0, 0.0, 0.3};
    const double normal[3] = {0.0, 0.0, 1.0};
    const RenderMesh mesh = slice_render_mesh(data, origin, normal);
    const RenderField* pressure = mesh.find_field("pressure");
    REQUIRE(pressure != nullptr);
    REQUIRE(mesh.vertex_count() > 0);
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        REQUIRE(std::fabs(pressure->values[v] - 18.0 * mesh.positions[v * 3]) < 1e-4);
        REQUIRE(std::fabs(mesh.positions[v * 3 + 2] - 0.3) < 1e-6);
    }
}

TEST_CASE("[B] slice: argument errors and a run without a volume") {
    const ResultsData data = open_results(tiny_run("slice-errors"));
    const double origin[3] = {0.5, 0.0, 0.0};
    const double zero[3] = {0.0, 0.0, 0.0};
    const double nan[3] = {std::numeric_limits<double>::quiet_NaN(), 0.0, 0.0};
    CHECK(error_of([&] { slice_render_mesh(data, origin, zero); }).first == AERO_ERR_INVALID_ARGUMENT);
    CHECK(error_of([&] { slice_render_mesh(data, origin, nan); }).first == AERO_ERR_INVALID_ARGUMENT);
    CHECK(error_of([&] { slice_render_mesh(data, nan, origin); }).first == AERO_ERR_INVALID_ARGUMENT);
    const ResultsData wall = open_results(tiny_run("slice-wall-only", false, true));
    const auto error = error_of([&] { slice_render_mesh(wall, origin, origin); });
    CHECK(error.first == AERO_ERR_NOT_FOUND);
    CHECK(contains(error.second, "flow.vtu"));
}

TEST_CASE("[B] isosurface: Cp = 0 on tiny, merged vertices, every volume field") {
    const ResultsData data = open_results(tiny_run("iso-tiny"));
    const RenderMesh mesh = isosurface_render_mesh(data, "pressureCoefficient", 0.0);
    REQUIRE(mesh.vertex_count() > 0);
    const RenderField* cp = mesh.find_field("pressureCoefficient");
    REQUIRE(cp != nullptr);
    for (float value : cp->values) REQUIRE(std::fabs(value) < 1e-4);
    CHECK(mesh.vertex_count() < mesh.indices.size()); // shared vertices, not three per triangle
    CHECK(mesh.find_field("velocityMagnitude") != nullptr);
    CHECK(mesh.find_field("qCriterion") != nullptr);
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        const double length = std::sqrt(mesh.normals[v * 3] * mesh.normals[v * 3] +
                                        mesh.normals[v * 3 + 1] * mesh.normals[v * 3 + 1] +
                                        mesh.normals[v * 3 + 2] * mesh.normals[v * 3 + 2]);
        REQUIRE(length == doctest::Approx(1.0).epsilon(1e-4));
    }
    MESSAGE("isosurface Cp = 0 on tiny: " << mesh.vertex_count() << " vertices, " << mesh.indices.size() / 3
                                          << " triangles");
}

TEST_CASE("[B] isosurface: values outside the range, unknown fields, bad values") {
    const ResultsData data = open_results(tiny_run("iso-errors"));
    const FieldInfo* cp = find_field(data.fields, "pressureCoefficient");
    REQUIRE(cp != nullptr);
    CHECK(isosurface_render_mesh(data, "pressureCoefficient", cp->maximum + 1.0).vertex_count() == 0);
    const auto unknown = error_of([&] { isosurface_render_mesh(data, "noSuchField", 0.0); });
    CHECK(unknown.first == AERO_ERR_NOT_FOUND);
    CHECK(contains(unknown.second, "pressure, pressureCoefficient, totalPressureCoefficient"));
    CHECK(error_of([&] { isosurface_render_mesh(data, "pressure", std::numeric_limits<double>::infinity()); }).first ==
          AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("[B] probe: at a node, inside a cell, inside the body") {
    const ResultsData data = open_results(tiny_run("probe-tiny"));
    double node[3];
    data.volume->GetPoint(100, node);
    const json atNode = probe_json(data, node);
    CHECK(atNode["inside"] == true);
    CHECK(atNode["interpolated"] == true);
    CHECK(atNode["nearestNode"]["index"] == 100);
    CHECK(atNode["nearestNode"]["distance"].get<double>() == 0.0);
    const double expected = data.volume->GetPointData()->GetArray("pressure")->GetComponent(100, 0);
    CHECK(atNode["values"]["pressure"].get<double>() == doctest::Approx(expected).epsilon(1e-6));
    CHECK(atNode["nearestNode"]["values"]["pressure"].get<double>() == expected);
    CHECK(atNode["nearestNode"]["position"][0].get<double>() == node[0]);

    const double inBody[3] = {0.3013, 0.0127, 0.0};
    const json body = probe_json(data, inBody);
    CHECK(body["inside"] == false);
    CHECK(body["interpolated"] == false);
    CHECK(body["values"].empty());
    CHECK(body["nearestNode"]["distance"].get<double>() > 0.0);

    const double nan[3] = {0.0, std::numeric_limits<double>::quiet_NaN(), 0.0};
    CHECK(error_of([&] { probe_json(data, nan); }).first == AERO_ERR_INVALID_ARGUMENT);
    const ResultsData wall = open_results(tiny_run("probe-wall-only", false, true));
    CHECK(error_of([&] { probe_json(wall, node); }).first == AERO_ERR_NOT_FOUND);
}

TEST_CASE("[B] probe: linear interpolation strictly inside a cell") {
    const ResultsData data = open_results(linear_run("probe-linear"));
    const double point[3] = {0.37, 0.61, 0.13};
    const json probe = probe_json(data, point);
    REQUIRE(probe["inside"] == true);
    CHECK(probe["values"]["pressure"].get<double>() == doctest::Approx(18.0 * 0.37).epsilon(1e-5));
    CHECK(probe["values"]["velocityX"].get<double>() == doctest::Approx(3.0));
    CHECK(probe["nearestNode"]["distance"].get<double>() > 0.0);
}
