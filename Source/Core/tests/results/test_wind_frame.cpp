#include <doctest/doctest.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <map>
#include <string>
#include <vector>

#include <vtkDataArray.h>
#include <vtkPointData.h>

#include "common/files.hpp"
#include "common/json_util.hpp"
#include "results/force_integration.hpp"
#include "results/results_data.hpp"
#include "results/volume_extracts.hpp"
#include "results_test_support.hpp"

// D-032, tilt-as-flow-angle.md section 8 and test 6: a run whose mesh holds the body
// unrotated is opened in wind axes. The rotation is written out by hand: the cyclic
// quarter turn R(x, y, z) = (z, x, y) (Rz(90)·Rx(90)) about t = (0.3, -0.2, 0.1), so
// W's translation column is t - R t = (0.2, -0.5, 0.3).

using namespace aero;
using namespace results_test;

namespace {

const std::vector<double> kW = {0, 1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0.2, -0.5, 0.3, 1};

std::array<double, 3> turned(const double v[3]) { return {v[2], v[0], v[1]}; }

std::array<double, 3> mapped(const double p[3]) {
    const double t[3] = {0.3, -0.2, 0.1};
    return {p[2] - t[2] + t[0], p[0] - t[0] + t[1], p[1] - t[1] + t[2]};
}

/// tiny's files with Vorticity and Skin_Friction_Coefficient added as a 3-D viscous SU2 run
/// writes them, optionally an unknown vector, and a meshToWind record when asked.
std::string frame_run(const std::string& name, bool record, bool unknownVector = false) {
    const std::string dir = tiny_run(name);
    for (const char* file : {"flow.vtu", "surface_flow.vtu"}) {
        const std::string path = join_path(dir, file);
        auto grid = read_grid(path);
        set_point_array(grid, "Vorticity", 3, [](const double* p, double* v) {
            v[0] = 1.0 + p[0];
            v[1] = 2.0 - p[1];
            v[2] = 3.0 * p[2] + 0.5;
        });
        set_point_array(grid, "Skin_Friction_Coefficient", 3, [](const double* p, double* v) {
            v[0] = 0.001 * p[1];
            v[1] = 0.002;
            v[2] = -0.001 * p[0];
        });
        if (unknownVector) {
            set_point_array(grid, "Foo", 3, [](const double*, double* v) { v[0] = v[1] = v[2] = 1.0; });
        }
        write_grid(grid, path);
    }
    if (record) {
        json meshToWind = json::object();
        meshToWind["rotationDeg"] = json::array({90.0, 0.0, 90.0});
        meshToWind["about"] = json::array({0.3, -0.2, 0.1});
        meshToWind["matrix"] = kW;
        json inputs = json::object();
        inputs["engine"] = "su2";
        inputs["meshToWind"] = meshToWind;
        write_file(join_path(dir, "run-inputs.json"), inputs.dump());
    }
    return dir;
}

bool close(double a, double b, double scale) { return std::fabs(a - b) <= 1e-6 * (1.0 + scale); }

/// The baseline field whose value a turned field's equals: component x <- z, y <- x,
/// z <- y for the core's own ids (velocityX, ...) and SU2's (su2:Vorticity:x, ...).
std::string source_id(const std::string& id) {
    static const std::map<char, char> from = {{'X', 'Z'}, {'Y', 'X'}, {'Z', 'Y'}, {'x', 'z'}, {'y', 'x'}, {'z', 'y'}};
    for (const char* prefix : {"velocity", "vorticity", "skinFriction", "su2:Vorticity:", "su2:Skin_Friction_Coefficient:"}) {
        const std::string p = prefix;
        if (id.size() == p.size() + 1 && id.compare(0, p.size(), p) == 0 && from.count(id.back()) != 0) {
            return p + from.at(id.back());
        }
    }
    return id;
}

/// Fields computed from velocity gradients on Float32 coordinates: compared to their range.
bool from_gradient(const std::string& id) { return id.rfind("vorticity", 0) == 0 || id == "qCriterion"; }

} // namespace

TEST_CASE("D-032 test 6: points, Velocity, Vorticity and Skin_Friction_Coefficient are turned at open; scalars stay") {
    const ResultsData base = open_results(frame_run("frame-base", false));
    const ResultsData wind = open_results(frame_run("frame-turned", true));
    CHECK_FALSE(base.frame.recorded);
    REQUIRE(wind.frame.recorded);
    for (const auto& [a, b] : {std::make_pair(base.volume, wind.volume), std::make_pair(base.surface, wind.surface)}) {
        REQUIRE(a->GetNumberOfPoints() == b->GetNumberOfPoints());
        for (vtkIdType i = 0; i < a->GetNumberOfPoints(); ++i) {
            double p[3], q[3];
            a->GetPoint(i, p);
            b->GetPoint(i, q);
            const std::array<double, 3> expected = mapped(p);
            for (int c = 0; c < 3; ++c) REQUIRE(close(q[c], expected[c], std::fabs(expected[c])));
        }
        // Open replaces SU2's arrays by the field table's (velocityX, su2:Vorticity:x, ...): every one of them equals
        // the baseline's, components permuted.
        vtkPointData* pa = a->GetPointData();
        vtkPointData* pb = b->GetPointData();
        std::size_t vectors = 0;
        for (int index = 0; index < pb->GetNumberOfArrays(); ++index) {
            vtkDataArray* fb = pb->GetArray(index);
            const std::string id = fb->GetName();
            vtkDataArray* fa = pa->GetArray(source_id(id).c_str());
            REQUIRE_MESSAGE(fa != nullptr, id);
            if (source_id(id) != id) ++vectors;
            double range[2];
            fa->GetRange(range, -1);  // the largest magnitude over all components
            const double scale = from_gradient(id) ? 1e2 * std::max(std::fabs(range[0]), std::fabs(range[1])) : 0.0;
            for (vtkIdType i = 0; i < fb->GetNumberOfTuples(); ++i) {
                if (fb->GetNumberOfComponents() == 3) {  // the core's own vectors (aero:velocity)
                    double v[3], w[3];
                    fa->GetTuple(i, v);
                    fb->GetTuple(i, w);
                    const std::array<double, 3> expected = turned(v);
                    for (int c = 0; c < 3; ++c) REQUIRE_MESSAGE(close(w[c], expected[c], std::fabs(expected[c])), id);
                    continue;
                }
                const double want = fa->GetComponent(i, 0);
                REQUIRE_MESSAGE(close(fb->GetComponent(i, 0), want, std::max(scale, std::fabs(want))), id);
            }
        }
        CHECK(vectors >= 6);
    }
}

TEST_CASE("D-032 test 6: a probe and a slice equal the baseline's turned by R") {
    const ResultsData base = open_results(frame_run("frame-probe-base", false));
    const ResultsData wind = open_results(frame_run("frame-probe-turned", true));
    // The centroid of a cell: inside the volume for both.
    double centroid[3] = {0.0, 0.0, 0.0};
    vtkIdList* ids = base.volume->GetCell(7)->GetPointIds();
    for (vtkIdType k = 0; k < ids->GetNumberOfIds(); ++k) {
        double p[3];
        base.volume->GetPoint(ids->GetId(k), p);
        for (int c = 0; c < 3; ++c) centroid[c] += p[c] / static_cast<double>(ids->GetNumberOfIds());
    }
    const std::array<double, 3> moved = mapped(centroid);
    const json a = probe_json(base, centroid);
    const json b = probe_json(wind, moved.data());
    REQUIRE(a.at("inside").get<bool>());
    REQUIRE(b.at("inside").get<bool>());
    std::size_t compared = 0;
    for (const auto& item : a.at("values").items()) {
        const std::string id = item.key();
        const json& expected = a.at("values").at(source_id(id));
        if (expected.is_null()) continue;
        const double want = expected.get<double>();
        // Gradient fields carry Float32 coordinates' rounding (7e-6 relative seen): judged on 1e-4 of the value.
        const double scale = from_gradient(id) ? 1e2 * std::fabs(want) : std::fabs(want);
        CHECK_MESSAGE(close(b.at("values").at(id).get<double>(), want, scale),
                      (id + " turned " + std::to_string(b.at("values").at(id).get<double>()) + " expected " +
                       std::to_string(want) + " (from " + source_id(id) + ")"));
        ++compared;
    }
    CHECK(compared >= 10);
    CHECK(b.at("values").contains("vorticityX"));  // derived after the transform, from turned velocities

    const double normal[3] = {1.0, 2.0, 3.0};
    const std::array<double, 3> turnedNormal = turned(normal);
    const RenderMesh sa = slice_render_mesh(base, centroid, normal);
    const RenderMesh sb = slice_render_mesh(wind, moved.data(), turnedNormal.data());
    REQUIRE(sa.vertex_count() > 0);
    REQUIRE(sa.vertex_count() == sb.vertex_count());
    const RenderField* cpa = sa.find_field("pressureCoefficient");
    const RenderField* cpb = sb.find_field("pressureCoefficient");
    REQUIRE(cpa != nullptr);
    REQUIRE(cpb != nullptr);
    for (std::size_t i = 0; i < sa.vertex_count(); ++i) {
        const double p[3] = {sa.positions[3 * i], sa.positions[3 * i + 1], sa.positions[3 * i + 2]};
        const std::array<double, 3> expected = mapped(p);
        for (int c = 0; c < 3; ++c) REQUIRE(close(sb.positions[3 * i + static_cast<std::size_t>(c)], expected[c], 2.0));
        REQUIRE(close(cpb->values[i], cpa->values[i], 1.0));
    }
}

TEST_CASE("D-032 test 6: the integrated forces turn with the run; SU2's own files are named in a note") {
    const ResultsData base = open_results(frame_run("frame-forces-base", false));
    const ResultsData wind = open_results(frame_run("frame-forces-turned", true));
    const json a = integrate_forces_json(base, base.snapshot);
    const json b = integrate_forces_json(wind, wind.snapshot);
    const auto total = [](const json& forces, const char* name) {
        return forces.at("coefficients").at(name).at("total").get<double>();
    };
    // F = R F_m: x <- z, y <- x, z <- y.
    CHECK(total(b, "cfx") == doctest::Approx(total(a, "cfz")).epsilon(1e-5));
    CHECK(total(b, "cfy") == doctest::Approx(total(a, "cfx")).epsilon(1e-5));
    CHECK(total(b, "cfz") == doctest::Approx(total(a, "cfy")).epsilon(1e-5));
    const auto has_note = [](const json& forces, const std::string& fragment) {
        for (const json& note : forces.at("notes")) {
            if (note.get<std::string>().find(fragment) != std::string::npos) return true;
        }
        return false;
    };
    CHECK(has_note(b, "SU2's own forces_breakdown.dat and history.csv hold them on its axes from the inflow velocity in "
                      "the mesh frame"));
    CHECK_FALSE(has_note(a, "SU2's own forces_breakdown.dat"));  // tiny: alpha 5, beta 0, no record
}

TEST_CASE("D-032 test 6: with a record any other vector array is refused; without one it opens") {
    const std::string dir = frame_run("frame-unknown", true, true);
    const auto [code, message] = error_of([&] { open_results(dir); });
    CHECK(code == AERO_ERR_UNSUPPORTED);
    CHECK(contains(message, "the point array Foo has 3 components"));
    std::filesystem::remove(std::filesystem::u8path(join_path(dir, "run-inputs.json")));
    CHECK_NOTHROW(open_results(dir));
}

TEST_CASE("D-032: the turned arrays, pinned from G4's ransSA files") {
    CHECK(turned_vector_arrays() == std::vector<std::string>{"Velocity", "Vorticity", "Skin_Friction_Coefficient", "Normal"});
    // tests/data/results/g4-ransSA-point-arrays.json holds the point arrays of G4's real 3-D viscous output, extracted
    // from the files' headers. Every array with more than one component must be one the core turns...
    const json g4 = parse_json(read_file(data_path("results/g4-ransSA-point-arrays.json")).c_str(), "fixture");
    std::size_t vectors = 0;
    for (const char* file : {"flow.vtu", "surface_flow.vtu"}) {
        for (const json& array : g4.at(file)) {
            if (array.at(1).get<int>() == 1) continue;
            ++vectors;
            const std::string name = array.at(0).get<std::string>();
            CHECK_MESSAGE(std::find(turned_vector_arrays().begin(), turned_vector_arrays().end(), name) !=
                              turned_vector_arrays().end(),
                          name);
        }
    }
    CHECK(vectors == 6);
    // ...and a run carrying exactly those arrays opens with a meshToWind record, its vectors turned.
    const std::string dir = frame_run("frame-g4-arrays", true);
    for (const char* file : {"flow.vtu", "surface_flow.vtu"}) {
        const std::string path = join_path(dir, file);
        auto grid = read_grid(path);
        for (const json& array : g4.at(file)) {
            const std::string name = array.at(0).get<std::string>();
            if (grid->GetPointData()->GetArray(name.c_str()) != nullptr) continue;
            const int components = array.at(1).get<int>();
            set_point_array(grid, name.c_str(), components, [&](const double* p, double* v) {
                for (int c = 0; c < components; ++c) v[c] = 0.5 + 0.1 * c + 0.01 * p[0];
            });
        }
        REQUIRE(grid->GetPointData()->GetNumberOfArrays() == static_cast<int>(g4.at(file).size()));
        write_grid(grid, path);
    }
    const ResultsData data = open_results(dir);
    CHECK(data.frame.recorded);
}
