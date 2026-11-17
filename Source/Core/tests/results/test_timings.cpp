#include <doctest/doctest.h>

#include <chrono>
#include <cmath>
#include <filesystem>
#include <string>

#include "results/results_data.hpp"
#include "results/streamlines.hpp"
#include "results/volume_extracts.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

// Timings for the handover (stage B item 12). Skipped by default; run once with
//   test_results --test-case="*timings*" --no-skip
// on a Release build. Prints wall-clock seconds; asserts only that each step produced output.

namespace {

double seconds_since(std::chrono::steady_clock::time_point start) {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

void time_run(const std::string& label, const std::string& dir, const char* streamlineOptions) {
    using clock = std::chrono::steady_clock;
    auto start = clock::now();
    const ResultsData data = open_results(dir);
    const double open = seconds_since(start);
    double b[6];
    data.volume->GetBounds(b);
    const double centre[3] = {0.5 * (b[0] + b[1]), 0.5 * (b[2] + b[3]), 0.5 * (b[4] + b[5])};

    start = clock::now();
    const double normal[3] = {0.0, 1.0, 0.0};
    const RenderMesh slice = slice_render_mesh(data, centre, normal);
    const double sliceSeconds = seconds_since(start);

    const FieldInfo* cp = find_field(data.fields, "pressureCoefficient");
    REQUIRE(cp != nullptr);
    start = clock::now();
    const RenderMesh iso = isosurface_render_mesh(data, cp->id, 0.5 * (cp->minimum + cp->maximum));
    const double isoSeconds = seconds_since(start);

    start = clock::now();
    const RenderMesh lines = streamlines_render_mesh(data, streamlineOptions);
    const double lineSeconds = seconds_since(start);

    start = clock::now();
    int inside = 0;
    for (int i = 0; i < 100; ++i) {
        const double t = (i + 0.5) / 100.0;
        const double point[3] = {b[0] + t * (b[1] - b[0]), centre[1], centre[2] + 0.25 * (b[5] - b[4])};
        if (probe_json(data, point)["inside"] == true) ++inside;
    }
    const double probeSeconds = seconds_since(start);

    CHECK(slice.vertex_count() > 0);
    CHECK(iso.vertex_count() > 0);
    CHECK(lines.vertex_count() > 0);
    MESSAGE(label, ": ", data.volume->GetNumberOfPoints(), " nodes, ", data.volume->GetNumberOfCells(),
            " cells. open ", open, " s; slice ", sliceSeconds, " s (", slice.indices.size() / 3,
            " triangles); isosurface ", isoSeconds, " s (", iso.indices.size() / 3, " triangles); 40 seeds ",
            lineSeconds, " s (", lines.vertex_count(), " line vertices); 100 probes ", probeSeconds, " s (",
            inside, " inside)");
}

} // namespace

TEST_CASE("[B] timings: open, slice, isosurface, 40 seeds, 100 probes" * doctest::skip()) {
    time_run("su2-tiny", tiny_run("timing-tiny"), nullptr);

    // About a million tetrahedra (55^3 cubes of six) in the unit cube: Cp = 2x and a
    // swirling velocity, so vorticity and the tracer have work to do.
    const std::string dir = fresh_dir("timing-1m");
    {
        using clock = std::chrono::steady_clock;
        const auto start = clock::now();
        auto volume = tet_box(55, {0.0, 0.0, 0.0}, {1.0, 1.0, 1.0});
        set_su2_arrays(volume, [](const double* p) { return 2.0 * p[0]; },
                       [](const double* p, double* v) {
                           v[0] = 1.0;
                           v[1] = -0.3 * (p[2] - 0.5);
                           v[2] = 0.3 * (p[1] - 0.5);
                       });
        write_grid(volume, join_path(dir, "flow.vtu"));
        write_snapshot(dir, generated_case());
        MESSAGE("generated and wrote the 1M-tet flow.vtu in ", seconds_since(start), " s");
    }
    time_run("1M tets", dir,
             R"({"seed": {"type": "line", "from": [0.01, 0.1, 0.5], "to": [0.01, 0.9, 0.5], "count": 40}})");
    std::filesystem::remove_all(dir);
}
