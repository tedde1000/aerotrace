#include <doctest/doctest.h>

#include <string>

#include <vtkCellType.h>
#include <vtkNew.h>
#include <vtkPoints.h>

#include "common/files.hpp"
#include "results/results_data.hpp"
#include "results_test_support.hpp"

using namespace aero;
using namespace results_test;

TEST_CASE("[A] open reads tiny's volume and wall with the counts and bounds of the files") {
    const ResultsData data = open_results(tiny_run("open-tiny"));
    REQUIRE(data.volume);
    REQUIRE(data.surface);
    // NumberOfPoints / NumberOfCells in the files' headers.
    CHECK(data.volume->GetNumberOfPoints() == 1242);
    CHECK(data.volume->GetNumberOfCells() == 4267);
    CHECK(data.surface->GetNumberOfPoints() == 741);
    CHECK(data.surface->GetNumberOfCells() == 1478);
    double volume[6];
    data.volume->GetBounds(volume);
    CHECK(volume[0] == doctest::Approx(-10.0));
    CHECK(volume[1] == doctest::Approx(21.0));
    CHECK(volume[2] == doctest::Approx(-12.0));
    CHECK(volume[3] == doctest::Approx(12.0));
    CHECK(volume[4] == doctest::Approx(-10.0));
    CHECK(volume[5] == doctest::Approx(10.0));
    double wall[6];
    data.surface->GetBounds(wall);
    CHECK(wall[0] == doctest::Approx(0.0).epsilon(1e-3));
    CHECK(wall[1] == doctest::Approx(1.0).epsilon(1e-3));
    CHECK(wall[2] == doctest::Approx(-2.0));
    CHECK(wall[3] == doctest::Approx(2.0));
    CHECK(wall[4] == doctest::Approx(-0.06).epsilon(0.01));
    CHECK(wall[5] == doctest::Approx(0.06).epsilon(0.01));
    CHECK(data.flow.speed == doctest::Approx(30.0));
    CHECK(data.openSeconds > 0.0);
    MESSAGE("open tiny (both files, fields and wall topology): " << data.openSeconds << " s");
}

TEST_CASE("[A] one solution file alone opens; what needs the other one names it") {
    SUBCASE("wall only") {
        const ResultsData data = open_results(tiny_run("open-wall-only", false, true));
        CHECK(!data.volume);
        REQUIRE(data.surface);
        const auto error = error_of([&] { require_volume(data); });
        CHECK(error.first == AERO_ERR_NOT_FOUND);
        CHECK(contains(error.second, "flow.vtu"));
        CHECK_NOTHROW(require_surface(data));
    }
    SUBCASE("volume only") {
        const ResultsData data = open_results(tiny_run("open-volume-only", true, false));
        REQUIRE(data.volume);
        CHECK(!data.surface);
        const auto error = error_of([&] { require_surface(data); });
        CHECK(error.first == AERO_ERR_NOT_FOUND);
        CHECK(contains(error.second, "surface_flow.vtu"));
    }
}

TEST_CASE("[A] open: missing directory, snapshot or solution files") {
    SUBCASE("no such directory") {
        const auto error = error_of([&] { open_results(join_path(test_tmp_dir(), "results-no-such-run")); });
        CHECK(error.first == AERO_ERR_IO);
        CHECK(contains(error.second, "does not exist"));
    }
    SUBCASE("snapshot but no solution file yet") {
        Case value = tiny_case();
        value.solver.outputEvery = 125;
        const std::string dir = tiny_run("open-no-vtu", false, false, value);
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_NOT_FOUND);
        CHECK(contains(error.second, "no solution files yet"));
        CHECK(contains(error.second, "every 125 iterations"));
    }
    SUBCASE("solution files but no snapshot") {
        const std::string dir = fresh_dir("open-no-snapshot");
        copy_data("results/tiny/flow.vtu", dir, "flow.vtu");
        copy_data("results/tiny/surface_flow.vtu", dir, "surface_flow.vtu");
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_NOT_FOUND);
        CHECK(contains(error.second, "case.snapshot.json"));
    }
    SUBCASE("malformed snapshot") {
        const std::string dir = tiny_run("open-bad-snapshot");
        write_file(join_path(dir, "case.snapshot.json"), "{ not json");
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_INVALID_JSON);
        CHECK(contains(error.second, "case.snapshot.json cannot be used"));
    }
}

TEST_CASE("[A] open: a file VTK cannot read is a format error carrying VTK's message") {
    SUBCASE("text that is not XML") {
        const std::string dir = tiny_run("open-garbage", false, true);
        write_file(join_path(dir, "flow.vtu"), "this is not a VTK file\n");
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_FORMAT);
        CHECK(contains(error.second, "flow.vtu cannot be read: "));
        CHECK(contains(error.second, "If SU2 is still running, the file may be being rewritten: open it again."));
        // VTK's own words come between the two parts; the executive's request dump does not.
        CHECK(contains(error.second, "Error parsing XML"));
        CHECK(!contains(error.second, "returned failure for request"));
        MESSAGE(error.second);
    }
    SUBCASE("a real file cut off inside its binary data") {
        const std::string dir = tiny_run("open-truncated", false, false);
        const std::string whole = read_file(data_path("results/tiny/surface_flow.vtu"));
        write_file(join_path(dir, "surface_flow.vtu"), whole.substr(0, whole.size() * 6 / 10));
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_FORMAT);
        CHECK(contains(error.second, "surface_flow.vtu cannot be read: "));
        CHECK(contains(error.second, "may be too short"));
        CHECK(contains(error.second, "If SU2 is still running"));
        MESSAGE(error.second);
    }
}

TEST_CASE("[A] open: cell types of two-dimensional runs are unsupported") {
    vtkNew<vtkPoints> points;
    points->InsertNextPoint(0.0, 0.0, 0.0);
    points->InsertNextPoint(1.0, 0.0, 0.0);
    points->InsertNextPoint(0.0, 1.0, 0.0);
    SUBCASE("lines on the wall") {
        const std::string dir = tiny_run("open-lines", false, false);
        vtkNew<vtkUnstructuredGrid> grid;
        grid->SetPoints(points);
        const vtkIdType line[2] = {0, 1};
        grid->InsertNextCell(VTK_LINE, 2, line);
        write_grid(grid, join_path(dir, "surface_flow.vtu"));
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_UNSUPPORTED);
        CHECK(contains(error.second, "surface_flow.vtu contains lines"));
    }
    SUBCASE("triangles in the volume") {
        const std::string dir = tiny_run("open-flat-volume", false, false);
        vtkNew<vtkUnstructuredGrid> grid;
        grid->SetPoints(points);
        const vtkIdType triangle[3] = {0, 1, 2};
        grid->InsertNextCell(VTK_TRIANGLE, 3, triangle);
        write_grid(grid, join_path(dir, "flow.vtu"));
        const auto error = error_of([&] { open_results(dir); });
        CHECK(error.first == AERO_ERR_UNSUPPORTED);
        CHECK(contains(error.second, "flow.vtu contains triangles"));
    }
}
