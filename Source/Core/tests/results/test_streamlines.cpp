#include <doctest/doctest.h>

#include <cmath>
#include <set>
#include <string>
#include <vector>

#include "results/results_data.hpp"
#include "results/streamlines.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

namespace {

/// Generated tetrahedra in [0,1]^3 with uniform file Velocity (1, 0, 0): 3 m/s along x
/// (generated_case: speed 3), Cp = 0.
std::string uniform_run(const std::string& name, int cells) {
    const std::string dir = fresh_dir(name);
    auto volume = tet_box(cells, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0});
    set_su2_arrays(volume, [](const double*) { return 0.0; },
                   [](const double*, double* v) { v[0] = 1.0; v[1] = v[2] = 0.0; });
    write_grid(volume, join_path(dir, "flow.vtu"));
    write_snapshot(dir, generated_case());
    return dir;
}

/// One polyline of a line mesh: its vertex indices in order.
std::vector<std::vector<std::uint32_t>> polylines(const RenderMesh& mesh) {
    std::vector<std::vector<std::uint32_t>> lines;
    for (std::size_t i = 0; i < mesh.indices.size(); i += 2) {
        const std::uint32_t a = mesh.indices[i];
        const std::uint32_t b = mesh.indices[i + 1];
        if (lines.empty() || lines.back().back() != a) lines.push_back({a});
        lines.back().push_back(b);
    }
    return lines;
}

float coordinate(const RenderMesh& mesh, std::uint32_t vertex, int axis) { return mesh.positions[vertex * 3 + axis]; }

float value(const RenderMesh& mesh, const char* field, std::uint32_t vertex) {
    const RenderField* f = mesh.find_field(field);
    REQUIRE(f != nullptr);
    return f->values[vertex];
}

} // namespace

/// A line traced in uniform_run's flow (3 m/s along x) from `seed`: straight, with
/// 3 |integrationTime| equal to the distance travelled at every vertex, |time| growing.
/// Returns x at its end.
double check_straight(const RenderMesh& mesh, const std::vector<std::uint32_t>& line, const double seed[3]) {
    REQUIRE(line.size() >= 2);
    CHECK(coordinate(mesh, line.front(), 0) == doctest::Approx(seed[0]));
    CHECK(value(mesh, "integrationTime", line.front()) == 0.0f);
    for (std::size_t k = 0; k < line.size(); ++k) {
        const std::uint32_t v = line[k];
        REQUIRE(std::fabs(coordinate(mesh, v, 1) - seed[1]) < 1e-4);
        REQUIRE(std::fabs(coordinate(mesh, v, 2) - seed[2]) < 1e-4);
        const double time = value(mesh, "integrationTime", v);
        const double travelled = std::fabs(coordinate(mesh, v, 0) - seed[0]);
        REQUIRE(std::fabs(3.0 * std::fabs(time) - travelled) <= 1e-5);
        if (k > 0) REQUIRE(std::fabs(time) > std::fabs(value(mesh, "integrationTime", line[k - 1])));
    }
    return coordinate(mesh, line.back(), 0);
}

/// VTK's largest step here: half the cell length (the bounding-box diagonal of a cube of side 1/n).
double max_step(int cells) { return 0.5 * std::sqrt(3.0) / cells; }

TEST_CASE("[B] streamlines: uniform flow, lines run straight at 3 m/s and stop within one step of the face") {
    for (int cells : {10, 20}) {
        CAPTURE(cells);
        const ResultsData data = open_results(uniform_run("stream-uniform-" + std::to_string(cells), cells));
        const double bound = max_step(cells) + 1e-6;

        const double forwardSeed[3] = {0.2, 0.5, 0.5};
        const RenderMesh forward = streamlines_render_mesh(
            data, R"({"seed": {"type": "points", "points": [[0.2, 0.5, 0.5]]}, "direction": "forward"})");
        CHECK(forward.primitive == AERO_PRIMITIVE_LINES);
        CHECK(forward.normals.empty());
        const auto lines = polylines(forward);
        REQUIRE(lines.size() == 1);
        for (std::uint32_t v : lines[0]) REQUIRE(value(forward, "seedIndex", v) == 0.0f);
        CHECK(value(forward, "integrationTime", lines[0].back()) > 0.0f);
        const double forwardGap = 1.0 - check_straight(forward, lines[0], forwardSeed);
        CHECK(forwardGap >= 0.0);
        CHECK(forwardGap <= bound);
        REQUIRE(forward.find_field("velocityX") != nullptr);
        CHECK(value(forward, "velocityX", lines[0].back()) == doctest::Approx(3.0));

        const double backwardSeed[3] = {0.6, 0.5, 0.5};
        const RenderMesh backward = streamlines_render_mesh(
            data, R"({"seed": {"type": "points", "points": [[0.6, 0.5, 0.5]]}, "direction": "backward"})");
        const auto back = polylines(backward);
        REQUIRE(back.size() == 1);
        CHECK(value(backward, "integrationTime", back[0].back()) < 0.0f);
        const double backwardGap = check_straight(backward, back[0], backwardSeed);
        CHECK(backwardGap >= 0.0);
        CHECK(backwardGap <= bound);
        MESSAGE(cells, " cells a side: forward ends ", forwardGap, " m short of x = 1, backward ", backwardGap,
                " m short of x = 0 (largest step ", max_step(cells), " m)");
    }
}

TEST_CASE("[B] streamlines: both directions give two lines a seed, in seed order") {
    const ResultsData data = open_results(uniform_run("stream-directions", 10));
    const RenderMesh both = streamlines_render_mesh(
        data, R"({"seed": {"type": "points", "points": [[0.5, 0.3, 0.4], [0.5, 0.7, 0.6]]}})");
    const auto all = polylines(both);
    REQUIRE(all.size() == 4);
    int forward[2] = {0, 0};
    int back[2] = {0, 0};
    for (const auto& line : all) {
        const float seed = value(both, "seedIndex", line.front());
        REQUIRE((seed == 0.0f || seed == 1.0f));
        const int s = static_cast<int>(seed);
        for (std::uint32_t v : line) REQUIRE(value(both, "seedIndex", v) == seed);
        const double origin[3] = {0.5, s == 0 ? 0.3 : 0.7, s == 0 ? 0.4 : 0.6};
        check_straight(both, line, origin);
        if (value(both, "integrationTime", line.back()) > 0.0f) {
            ++forward[s];
        } else {
            ++back[s];
        }
    }
    CHECK(forward[0] == 1);
    CHECK(forward[1] == 1);
    CHECK(back[0] == 1);
    CHECK(back[1] == 1);
}

TEST_CASE("[B] streamlines: maxLength limits each direction") {
    const ResultsData data = open_results(uniform_run("stream-length", 10));
    const RenderMesh mesh = streamlines_render_mesh(
        data, R"({"seed": {"type": "points", "points": [[0.2, 0.5, 0.5]]}, "maxLength": 0.3})");
    const auto lines = polylines(mesh);
    REQUIRE(lines.size() == 2);
    const double seed[3] = {0.2, 0.5, 0.5};
    for (const auto& line : lines) {
        const double travelled = std::fabs(check_straight(mesh, line, seed) - 0.2);
        if (value(mesh, "integrationTime", line.back()) > 0.0f) {
            CHECK(std::fabs(travelled - 0.3) <= 1e-6); // stops at maxLength
        } else {
            CHECK(travelled <= 0.2); // reaches the inflow face first
            CHECK(travelled >= 0.2 - max_step(10) - 1e-6);
        }
    }
}

TEST_CASE("[B] streamlines: line and grid seeds give the seeds in order") {
    const ResultsData data = open_results(uniform_run("stream-seeds", 6));
    const RenderMesh line = streamlines_render_mesh(
        data, R"({"seed": {"type": "line", "from": [0.1, 0.2, 0.5], "to": [0.1, 0.8, 0.5], "count": 4},
                  "direction": "forward"})");
    const auto lines = polylines(line);
    REQUIRE(lines.size() == 4);
    for (const auto& l : lines) {
        const float seed = value(line, "seedIndex", l.front());
        CHECK(coordinate(line, l.front(), 1) == doctest::Approx(0.2 + 0.2 * seed));
    }
    const RenderMesh one = streamlines_render_mesh(
        data, R"({"seed": {"type": "line", "from": [0.1, 0.2, 0.5], "to": [0.1, 0.8, 0.5], "count": 1},
                  "direction": "forward"})");
    REQUIRE(polylines(one).size() == 1);
    CHECK(coordinate(one, 0, 1) == doctest::Approx(0.2));

    const RenderMesh grid = streamlines_render_mesh(
        data, R"({"seed": {"type": "grid", "origin": [0.1, 0.2, 0.2], "u": [0, 0.6, 0], "v": [0, 0, 0.6],
                  "countU": 3, "countV": 2}, "direction": "forward"})");
    const auto cells = polylines(grid);
    REQUIRE(cells.size() == 6);
    for (const auto& l : cells) {
        const int seed = static_cast<int>(value(grid, "seedIndex", l.front()));
        CHECK(coordinate(grid, l.front(), 1) == doctest::Approx(0.2 + 0.3 * (seed % 3)));
        CHECK(coordinate(grid, l.front(), 2) == doctest::Approx(0.2 + 0.6 * (seed / 3)));
    }
}

TEST_CASE("[B] streamlines: tiny, default seed, segments inside the volume, every field carried") {
    const ResultsData data = open_results(tiny_run("stream-tiny"));
    const RenderMesh mesh = streamlines_render_mesh(data, nullptr);
    REQUIRE(mesh.vertex_count() > 0);
    CHECK(mesh.primitive == AERO_PRIMITIVE_LINES);
    CHECK(mesh.indices.size() % 2 == 0);
    double b[6];
    data.volume->GetBounds(b);
    const double slack = 1e-6 * std::sqrt((b[1] - b[0]) * (b[1] - b[0]) + (b[3] - b[2]) * (b[3] - b[2]));
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        for (int axis = 0; axis < 3; ++axis) {
            REQUIRE(mesh.positions[v * 3 + axis] >= b[2 * axis] - slack);
            REQUIRE(mesh.positions[v * 3 + axis] <= b[2 * axis + 1] + slack);
        }
    }
    std::size_t volumeFields = 0;
    for (const FieldInfo& field : data.fields) {
        if (!field.onVolume) continue;
        ++volumeFields;
        CHECK_MESSAGE(mesh.find_field(field.id) != nullptr, field.id);
    }
    CHECK(mesh.fields.size() == volumeFields + 2);
    const RenderField* seed = mesh.find_field("seedIndex");
    REQUIRE(seed != nullptr);
    CHECK(seed->minimum >= 0.0);
    CHECK(seed->maximum <= 39.0);
    std::set<float> seeds(seed->values.begin(), seed->values.end());
    MESSAGE("tiny default seed: ", polylines(mesh).size(), " lines from ", seeds.size(), " seeds, ",
            mesh.vertex_count(), " vertices");
    CHECK(seeds.size() > 1);
}

TEST_CASE("[B] streamlines: seeds outside the flow volume") {
    const ResultsData data = open_results(tiny_run("stream-outside"));
    // (0.5, 0, 0) lies inside the wing, (100, 0, 0) outside the domain.
    const auto error = error_of([&] {
        streamlines_render_mesh(data, R"({"seed": {"type": "points", "points": [[0.5, 0, 0], [100, 0, 0]]}})");
    });
    CHECK(error.first == AERO_ERR_INVALID_ARGUMENT);
    CHECK_MESSAGE(contains(error.second, "None of the 2 seeds lies inside the flow volume"), error.second);
    // Every seed inside the body (the specification's case).
    const auto inBody = error_of([&] {
        streamlines_render_mesh(data, R"({"seed": {"type": "points", "points": [[0.5, 0, 0], [0.3013, 0.0127, 0]]}})");
    });
    CHECK(inBody.first == AERO_ERR_INVALID_ARGUMENT);
    // One seed inside is enough; the other gives no line.
    const RenderMesh mesh =
        streamlines_render_mesh(data, R"({"seed": {"type": "points", "points": [[0.5, 0, 0], [0.5, 0, 1]]}})");
    REQUIRE(mesh.vertex_count() > 0);
    CHECK(mesh.find_field("seedIndex")->minimum == 1.0);
}

TEST_CASE("[B] streamlines: no volume; no wall for the default seed") {
    const ResultsData data = open_results(tiny_run("stream-novolume", false, true));
    CHECK(error_of([&] { streamlines_render_mesh(data, nullptr); }).first == AERO_ERR_NOT_FOUND);
    // Without a wall the default seed is placed upstream of the whole volume, so outside it.
    const ResultsData volumeOnly = open_results(uniform_run("stream-nowall", 2));
    const auto error = error_of([&] { streamlines_render_mesh(volumeOnly, nullptr); });
    CHECK(error.first == AERO_ERR_INVALID_ARGUMENT);
    CHECK_MESSAGE(contains(error.second, "None of the 40 seeds"), error.second);
    CHECK_MESSAGE(contains(error.second, "give a \"seed\""), error.second);
}

TEST_CASE("[B] streamlines: option errors name the key") {
    const ResultsData data = open_results(uniform_run("stream-errors", 2));
    struct Case {
        const char* options;
        aero_status status;
        const char* part;
    };
    const Case cases[] = {
        {"{", AERO_ERR_INVALID_JSON, "streamline options"},
        {"[1]", AERO_ERR_INVALID_ARGUMENT, "JSON object"},
        {R"({"direction": "up"})", AERO_ERR_INVALID_ARGUMENT, "options.direction"},
        {R"({"direction": 1})", AERO_ERR_INVALID_ARGUMENT, "options.direction"},
        {R"({"maxLength": -1})", AERO_ERR_INVALID_ARGUMENT, "options.maxLength"},
        {R"({"maxLength": "far"})", AERO_ERR_INVALID_ARGUMENT, "options.maxLength"},
        {R"({"seed": 3})", AERO_ERR_INVALID_ARGUMENT, "options.seed"},
        {R"({"seed": {}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.type"},
        {R"({"seed": {"type": "circle"}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.type"},
        {R"({"seed": {"type": "line", "to": [1, 0, 0]}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.from"},
        {R"({"seed": {"type": "line", "from": [0, 0], "to": [1, 0, 0]}})", AERO_ERR_INVALID_ARGUMENT,
         "options.seed.from"},
        {R"({"seed": {"type": "line", "from": [0, 0, 0], "to": [1, 0, 0], "count": 0}})", AERO_ERR_INVALID_ARGUMENT,
         "options.seed.count"},
        {R"({"seed": {"type": "line", "from": [0, 0, 0], "to": [1, 0, 0], "count": 10001}})",
         AERO_ERR_INVALID_ARGUMENT, "options.seed.count"},
        {R"({"seed": {"type": "line", "from": [0, 0, 0], "to": [1, 0, 0], "count": 2.5}})",
         AERO_ERR_INVALID_ARGUMENT, "options.seed.count"},
        {R"({"seed": {"type": "line", "from": [0, 0, 0], "to": [1e999, 0, 0]}})", AERO_ERR_INVALID_JSON,
         "streamline options"}, // JSON text cannot carry a non-finite number
        {R"({"seed": {"type": "grid", "origin": [0, 0, 0], "u": [1, 0, 0], "v": [0, 1, 0], "countU": 101,
             "countV": 100}})",
         AERO_ERR_INVALID_ARGUMENT, "options.seed.countU"},
        {R"({"seed": {"type": "grid", "origin": [0, 0, 0], "u": [1, 0, 0]}})", AERO_ERR_INVALID_ARGUMENT,
         "options.seed.v"},
        {R"({"seed": {"type": "points"}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.points"},
        {R"({"seed": {"type": "points", "points": []}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.points"},
        {R"({"seed": {"type": "points", "points": [[0, 0]]}})", AERO_ERR_INVALID_ARGUMENT, "options.seed.points"},
        {R"({"seed": {"type": "points", "points": [[0, 0, "a"]]}})", AERO_ERR_INVALID_ARGUMENT,
         "options.seed.points"},
    };
    for (const Case& c : cases) {
        const auto error = error_of([&] { streamlines_render_mesh(data, c.options); });
        CHECK_MESSAGE(error.first == c.status, c.options, " -> ", error.second);
        CHECK_MESSAGE(contains(error.second, c.part), c.options, " -> ", error.second);
    }
}
