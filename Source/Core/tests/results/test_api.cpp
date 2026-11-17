// The C glue of the results module, compiled into this test (glue files are otherwise
// linked only into libAeroCore). Only this translation unit includes it.
#include <doctest/doctest.h>

#include <cstdlib>
#include <string>

#include "api/api_results.cpp"
#include "results_test_support.hpp"

using namespace results_test;

namespace {

std::string take(char* text) {
    std::string result = text != nullptr ? text : "";
    std::free(text); // aero_string_free: malloc'ed by duplicate_string
    return result;
}

} // namespace

TEST_CASE("[A] C API: open, info, surface and integration on tiny") {
    const std::string dir = tiny_run("api-tiny");
    aero_results* results = nullptr;
    REQUIRE(aero_results_open(dir.c_str(), &results) == AERO_OK);
    REQUIRE(results != nullptr);
    char* text = nullptr;
    REQUIRE(aero_results_info_json(results, &text) == AERO_OK);
    const aero::json info = aero::parse_json(take(text).c_str(), "info");
    CHECK(info["points"] == 1242);
    aero_render_mesh* mesh = nullptr;
    REQUIRE(aero_results_surface(results, &mesh) == AERO_OK);
    REQUIRE(mesh != nullptr);
    CHECK(mesh->mesh.vertex_count() == 741);
    delete mesh; // aero_render_mesh_release
    const std::string caseJson = aero::dump_json(aero::case_to_json(tiny_case()));
    REQUIRE(aero_results_integrate_forces_json(results, caseJson.c_str(), &text) == AERO_OK);
    const aero::json forces = aero::parse_json(take(text).c_str(), "forces");
    CHECK(forces["coefficients"]["cl"]["total"].get<double>() == doctest::Approx(0.389545).epsilon(1e-5));
    CHECK(aero_results_integrate_forces_json(results, "{ bad", &text) == AERO_ERR_INVALID_JSON);
    CHECK(text == nullptr);
    aero_results_release(results);
    aero_results_release(nullptr);
}

TEST_CASE("[A] C API: errors of open reach the caller with a message") {
    aero_results* results = reinterpret_cast<aero_results*>(0x1);
    CHECK(aero_results_open(aero::join_path(test_tmp_dir(), "results-api-none").c_str(), &results) == AERO_ERR_IO);
    CHECK(results == nullptr);
    CHECK(contains(aero::api::last_error(), "does not exist"));
    const std::string noVtu = tiny_run("api-no-vtu", false, false);
    CHECK(aero_results_open(noVtu.c_str(), &results) == AERO_ERR_NOT_FOUND);
    // A run without a wall file: the surface is not found and the output stays null.
    const std::string volumeOnly = tiny_run("api-volume-only", true, false);
    REQUIRE(aero_results_open(volumeOnly.c_str(), &results) == AERO_OK);
    aero_render_mesh* mesh = reinterpret_cast<aero_render_mesh*>(0x1);
    CHECK(aero_results_surface(results, &mesh) == AERO_ERR_NOT_FOUND);
    CHECK(mesh == nullptr);
    CHECK(contains(aero::api::last_error(), "surface_flow.vtu"));
    aero_results_release(results);
}

TEST_CASE("[A] C API: null pointers are invalid arguments") {
    const std::string dir = tiny_run("api-null", false, true);
    aero_results* results = nullptr;
    REQUIRE(aero_results_open(dir.c_str(), &results) == AERO_OK);
    char* text = nullptr;
    aero_render_mesh* mesh = nullptr;
    const double xyz[3] = {0.0, 0.0, 1.0};
    const char* caseJson = "{}";
    CHECK(aero_results_open(nullptr, &results) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_open(dir.c_str(), nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_info_json(nullptr, &text) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_info_json(results, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_surface(nullptr, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_surface(results, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_slice(nullptr, xyz, xyz, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_slice(results, nullptr, xyz, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_slice(results, xyz, nullptr, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_slice(results, xyz, xyz, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_streamlines(nullptr, nullptr, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_streamlines(results, nullptr, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_isosurface(nullptr, "pressure", 0.0, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_isosurface(results, nullptr, 0.0, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_isosurface(results, "pressure", 0.0, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_probe_json(nullptr, xyz, &text) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_probe_json(results, nullptr, &text) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_probe_json(results, xyz, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_integrate_forces_json(nullptr, caseJson, &text) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_integrate_forces_json(results, nullptr, &text) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(aero_results_integrate_forces_json(results, caseJson, nullptr) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(contains(aero::api::last_error(), "invalid argument"));
    aero_results_release(results);
}

TEST_CASE("[B] C API: slice, isosurface, probe and streamlines") {
    const std::string dir = tiny_run("api-stage-b");
    aero_results* results = nullptr;
    REQUIRE(aero_results_open(dir.c_str(), &results) == AERO_OK);
    aero_render_mesh* mesh = reinterpret_cast<aero_render_mesh*>(0x1);
    char* text = reinterpret_cast<char*>(0x1);
    const double origin[3] = {0.5, 0.0, 0.0};
    const double normal[3] = {1.0, 0.0, 0.0};
    REQUIRE(aero_results_slice(results, origin, normal, &mesh) == AERO_OK);
    CHECK(mesh->mesh.vertex_count() > 0);
    delete mesh;
    REQUIRE(aero_results_isosurface(results, "pressureCoefficient", 0.0, &mesh) == AERO_OK);
    CHECK(mesh->mesh.vertex_count() > 0);
    delete mesh;
    mesh = reinterpret_cast<aero_render_mesh*>(0x1);
    CHECK(aero_results_isosurface(results, "noSuchField", 0.0, &mesh) == AERO_ERR_NOT_FOUND);
    CHECK(mesh == nullptr);
    const double above[3] = {0.5, 0.0, 1.0}; // (0.5, 0, 0) lies inside the wing
    REQUIRE(aero_results_probe_json(results, above, &text) == AERO_OK);
    CHECK(aero::parse_json(take(text).c_str(), "probe")["inside"] == true);
    const double zero[3] = {0.0, 0.0, 0.0};
    CHECK(aero_results_slice(results, origin, zero, &mesh) == AERO_ERR_INVALID_ARGUMENT);
    REQUIRE(aero_results_streamlines(results, nullptr, &mesh) == AERO_OK); // the default seed
    CHECK(mesh->mesh.primitive == AERO_PRIMITIVE_LINES);
    CHECK(mesh->mesh.vertex_count() > 0);
    delete mesh;
    mesh = reinterpret_cast<aero_render_mesh*>(0x1);
    CHECK(aero_results_streamlines(results, "{", &mesh) == AERO_ERR_INVALID_JSON);
    CHECK(mesh == nullptr);
    mesh = reinterpret_cast<aero_render_mesh*>(0x1);
    CHECK(aero_results_streamlines(results, R"({"direction": "sideways"})", &mesh) == AERO_ERR_INVALID_ARGUMENT);
    CHECK(mesh == nullptr);
    aero_results_release(results);
}
