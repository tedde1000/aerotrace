#include <doctest/doctest.h>

#include <cmath>
#include <string>

#include "common/json_util.hpp"
#include "volmesh/mesh_report.hpp"
#include "volmesh_test_support.hpp"

using namespace aero;
using namespace volmesh_test;

namespace {

/// The issue with this code, or null.
const json* find_issue(const json& report, const std::string& code) {
    for (const json& issue : report["issues"]) {
        if (issue["code"] == code) return &issue;
    }
    return nullptr;
}

bool has_issue(const json& report, const std::string& code) { return find_issue(report, code) != nullptr; }

std::size_t issue_count(const json& report, const std::string& severity) {
    std::size_t count = 0;
    for (const json& issue : report["issues"]) {
        if (issue["severity"] == severity) ++count;
    }
    return count;
}

} // namespace

TEST_CASE("mesh report: the real Gmsh mesh with its log, against an independent computation") {
    const json report = mesh_report(work_dir_with_tiny_mesh("report-tiny", true));
    CHECK(report["ok"] == true);
    CHECK(report["dimension"] == 3);
    CHECK(report["nodes"] == kTinyNodes);
    CHECK(report["cells"] == kTinyCells);
    CHECK(report["cellTypes"] == json::parse(R"({"tetrahedron":4267})"));
    CHECK(report["markers"] == json::parse(R"([{"name":"wall","faces":1478},{"name":"farfield","faces":312}])"));

    const json& quality = report["quality"];
    CHECK(quality["measure"] == "radiusRatio");
    CHECK(quality["minimum"].get<double>() == doctest::Approx(kTinyQualityMinimum).epsilon(1e-12));
    CHECK(quality["mean"].get<double>() == doctest::Approx(kTinyQualityMean).epsilon(1e-12));
    CHECK(quality["maximum"].get<double>() == doctest::Approx(kTinyQualityMaximum).epsilon(1e-12));
    CHECK(quality["percentile1"].get<double>() == doctest::Approx(kTinyQualityPercentile1).epsilon(1e-12));
    CHECK(quality["poorCells"] == kTinyPoorCells);
    CHECK(quality["poorThreshold"] == 0.1);
    CHECK(quality["invertedCells"] == 0);
    const json& edges = quality["histogram"]["edges"];
    const json& counts = quality["histogram"]["counts"];
    REQUIRE(edges.size() == 21);
    REQUIRE(counts.size() == 20);
    CHECK(edges[0] == 0.0);
    CHECK(edges[2] == 0.1);
    CHECK(edges[20] == 1.0);
    std::size_t total = 0;
    for (std::size_t bin = 0; bin < 20; ++bin) {
        CHECK_MESSAGE(counts[bin] == kTinyHistogram[bin], "bin " << bin);
        total += counts[bin].get<std::size_t>();
    }
    CHECK(total == kTinyCells);

    CHECK(report["boundary"] ==
          json::parse(R"({"faces":1790,"unmarkedFaces":0,"markerFacesNotOnBoundary":0,"duplicateMarkerFaces":0,"nonManifoldFaces":0})"));
    const double wallVolume = report["wall"]["enclosedVolume"].get<double>();
    CHECK(wallVolume == doctest::Approx(kTinyWallVolume).epsilon(1e-12));
    CHECK(std::abs(wallVolume / 0.326 - 1.0) < 0.05);  // the wing's volume; coarse mesh
    CHECK(report["wall"]["expectedVolume"].is_null());
    CHECK(report["wall"]["relativeDifference"].is_null());

    // 14 of 4267 cells (0.33 %) below 0.1, the worst 0.062: acceptable, not poor.
    CHECK(report["verdict"] == "acceptable");
    const json* poor = find_issue(report, "some_poor_cells");
    REQUIRE(poor != nullptr);
    CHECK((*poor)["severity"] == "info");
    CHECK((*poor)["path"] == "mesh.su2");
    CHECK((*poor)["message"] == "14 cells have quality below 0.1 (0.328 % of the mesh).");
    CHECK(has_issue(report, "mesh_inputs_missing"));
    CHECK_FALSE(has_issue(report, "mesher_log_missing"));
    CHECK(issue_count(report, "error") == 0);
    CHECK(issue_count(report, "warning") == 0);
}

TEST_CASE("mesh report: wall volume against the volume of the surface given to the mesher") {
    SUBCASE("expected volume wrong by 10 % (the wall 11.2 % short): beyond the 10 % limit, a leak") {
        const std::string dir = work_dir_with_tiny_mesh("report-leak", true);
        write_mesh_inputs(dir, 0.326 * 1.1);
        const json report = mesh_report(dir);
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        CHECK(report["wall"]["expectedVolume"].get<double>() == doctest::Approx(0.3586).epsilon(1e-12));
        CHECK(report["wall"]["relativeDifference"].get<double>() ==
              doctest::Approx(kTinyWallVolume / 0.3586 - 1.0).epsilon(1e-9));
        const json* leak = find_issue(report, "leaky_wall");
        REQUIRE(leak != nullptr);
        CHECK((*leak)["severity"] == "error");
        const std::string message = (*leak)["message"].get<std::string>();
        INFO(message);
        CHECK(contains(message, "The wall encloses a volume of 0.3186, but the surface given to the mesher "
                                "encloses 0.3586 (-11.2 %; more than 10 % makes the mesh unusable). The surface "
                                "probably leaks, and the mesher has filled the inside of the body with cells, or "
                                "part of the body is missing from the mesh, or the wall size is far too coarse for "
                                "the body's curves."));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));
        CHECK_FALSE(has_issue(report, "mesh_inputs_missing"));
    }
    SUBCASE("within 2 % passes, 2 to 10 % is poor with a warning, beyond 10 % fails (D-037)") {
        const std::string dir = work_dir_with_tiny_mesh("report-tolerance", false);
        write_mesh_inputs(dir, kTinyWallVolume / 0.981);
        json report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(-0.019).epsilon(1e-9));
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "acceptable");  // the tiny mesh's 14 cells below 0.1

        write_mesh_inputs(dir, kTinyWallVolume / 0.979);
        report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(-0.021).epsilon(1e-9));
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "poor");
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        const json* differs = find_issue(report, "wall_volume_differs");
        REQUIRE(differs != nullptr);
        CHECK((*differs)["severity"] == "warning");
        CHECK((*differs)["path"] == "mesh.su2");
        {
            const std::string message = (*differs)["message"].get<std::string>();
            INFO(message);  // scoped: it must not label the checks below
            CHECK(contains(message, "(-2.1 %, more than 2 %). A coarse wall size changes the enclosed volume"));
            CHECK(contains(message, "a part of the body missing from the mesh would look the same"));
            CHECK(contains(message, "treat results on this mesh as indicative"));
        }

        write_mesh_inputs(dir, kTinyWallVolume / 0.901);
        report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(-0.099).epsilon(1e-9));
        CHECK(report["verdict"] == "poor");
        CHECK(has_issue(report, "wall_volume_differs"));
        CHECK_FALSE(has_issue(report, "leaky_wall"));

        write_mesh_inputs(dir, kTinyWallVolume / 0.899);
        report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(-0.101).epsilon(1e-9));
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        CHECK(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));
    }
    SUBCASE("the coarse tiny mesh is 2.49 % below its own surface volume: poor with a warning, not a leak") {
        // A wall size of 0.12 chords, coarser than every preset (the draft preset's meshes differ
        // by 0.2 to 0.4 %). The 2 % rule called this correct mesh leaky (core-volmesh report);
        // D-037 shows it instead.
        const std::string dir = work_dir_with_tiny_mesh("report-coarse", true);
        write_mesh_inputs(dir, kWingStlVolume);
        const json report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() ==
              doctest::Approx(kTinyWallVolume / kWingStlVolume - 1.0).epsilon(1e-9));
        CHECK(report["wall"]["relativeDifference"].get<double>() < -0.024);
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "poor");
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        const json* differs = find_issue(report, "wall_volume_differs");
        REQUIRE(differs != nullptr);
        const std::string message = (*differs)["message"].get<std::string>();
        CHECK_MESSAGE(contains(message, "encloses 0.3267 (-2.49 %, more than 2 %)"), message);
    }
    SUBCASE("a wall larger than the surface: poor up to 10 %, then not taken for a leak; a zero volume is refused") {
        const std::string dir = work_dir_with_tiny_mesh("report-larger", true);
        write_mesh_inputs(dir, kTinyWallVolume / 1.03);
        json report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(0.03).epsilon(1e-9));
        CHECK(report["verdict"] == "poor");
        const json* differs = find_issue(report, "wall_volume_differs");
        REQUIRE(differs != nullptr);
        const std::string differsMessage = (*differs)["message"].get<std::string>();
        CHECK_MESSAGE(contains(differsMessage, "(3 %, more than 2 %)"), differsMessage);
        // A missing part makes the wall smaller, never larger: that clause is left out.
        CHECK_MESSAGE(!contains(differsMessage, "missing"), differsMessage);
        CHECK_FALSE(has_issue(report, "leaky_wall"));

        // A filled body or a missing part leaves fewer wall faces on the boundary, so a wall
        // 11 % too large is no leak: it has its own code and says what it can be instead.
        write_mesh_inputs(dir, kTinyWallVolume / 1.11);
        report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(0.11).epsilon(1e-9));
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        const json* larger = find_issue(report, "wall_larger_than_surface");
        REQUIRE(larger != nullptr);
        CHECK((*larger)["severity"] == "error");
        CHECK((*larger)["path"] == "mesh.su2");
        const std::string message = (*larger)["message"].get<std::string>();
        CHECK_MESSAGE(contains(message, "(11 %; more than 10 % makes the mesh unusable). A leak or a missing part "
                                        "would make the wall smaller, not larger: mesh-inputs.json probably describes "
                                        "another surface than the one meshed, or the wall size is far too coarse for "
                                        "the body's concave parts."),
                      message);
        CHECK_MESSAGE(!contains(message, "leaks,"), message);
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));

        write_mesh_inputs(dir, 0.0);
        report = mesh_report(dir);
        CHECK(has_issue(report, "mesh_inputs_invalid_volume"));
        CHECK(report["wall"]["expectedVolume"].is_null());
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_larger_than_surface"));
    }
    SUBCASE("kept triangles (plan.remeshSurface false) are the wall itself: 2 % is the limit (D-037)") {
        // No coarse wall size can explain a difference here: the one Gmsh run with the triangles
        // kept matched to 0.000002 % (core-meshing.md).
        const std::string dir = work_dir_with_tiny_mesh("report-kept", true);
        const auto write_inputs = [&](double volume, const std::string& remesh) {
            write_text(join_path(dir, "mesh-inputs.json"),
                       "{\"surface\":{\"enclosedVolume\":" + format_number(volume) +
                           "},\"plan\":{\"preset\":\"draft\",\"remeshSurface\":" + remesh + "}}");
        };
        write_inputs(kTinyWallVolume / 0.981, "false");
        json report = mesh_report(dir);
        CHECK(report["wall"]["relativeDifference"].get<double>() == doctest::Approx(-0.019).epsilon(1e-9));
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "acceptable");
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));

        write_inputs(kTinyWallVolume / 0.979, "false");
        report = mesh_report(dir);
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        const json* leak = find_issue(report, "leaky_wall");
        REQUIRE(leak != nullptr);
        std::string message = (*leak)["message"].get<std::string>();
        CHECK_MESSAGE(contains(message, "(-2.1 %; the mesher kept the given triangles as the wall (surface remeshing "
                                        "off), so more than 2 % makes the mesh unusable). The surface probably leaks"),
                      message);
        CHECK_MESSAGE(contains(message, "or part of the body is missing from the mesh."), message);
        CHECK_MESSAGE(!contains(message, "coarse"), message);  // kept triangles have no wall size
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));

        write_inputs(kTinyWallVolume / 1.03, "false");
        report = mesh_report(dir);
        CHECK(report["verdict"] == "unusable");
        const json* larger = find_issue(report, "wall_larger_than_surface");
        REQUIRE(larger != nullptr);
        message = (*larger)["message"].get<std::string>();
        CHECK_MESSAGE(contains(message, "(3 %; the mesher kept the given triangles as the wall (surface remeshing "
                                        "off), so more than 2 % makes the mesh unusable). A leak or a missing part "
                                        "would make the wall smaller, not larger: mesh-inputs.json probably describes "
                                        "another surface than the one meshed."),
                      message);
        CHECK_MESSAGE(!contains(message, "coarse"), message);
        CHECK_FALSE(has_issue(report, "leaky_wall"));
        CHECK_FALSE(has_issue(report, "wall_volume_differs"));

        // Only an explicit false tightens the limit: true, or a value that is no boolean, is
        // the remeshed wall of the default plan.
        for (const char* remesh : {"true", "\"no\"", "null"}) {
            write_inputs(kTinyWallVolume / 0.979, remesh);
            report = mesh_report(dir);
            CHECK_MESSAGE(report["verdict"] == "poor", remesh);
            CHECK_MESSAGE(has_issue(report, "wall_volume_differs"), remesh);
            CHECK_MESSAGE(!has_issue(report, "leaky_wall"), remesh);
        }
    }
    SUBCASE("a difference next to a limit is printed with the digits that tell it from the limit") {
        const std::string dir = work_dir_with_tiny_mesh("report-digits", true);
        const auto message_for = [&](double difference, const char* code) {
            write_mesh_inputs(dir, kTinyWallVolume / (1.0 + difference));
            const json report = mesh_report(dir);
            const json* issue = find_issue(report, code);
            REQUIRE_MESSAGE(issue != nullptr, code);
            return (*issue)["message"].get<std::string>();
        };
        // With 3 digits these would read "-2 %, more than 2 %" and "-10 %; more than 10 %".
        std::string message = message_for(-0.020004, "wall_volume_differs");
        CHECK_MESSAGE(contains(message, "(-2.0004 %, more than 2 %)"), message);
        message = message_for(-0.099996, "wall_volume_differs");
        CHECK_MESSAGE(contains(message, "(-9.9996 %, more than 2 %)"), message);
        message = message_for(-0.100004, "leaky_wall");
        CHECK_MESSAGE(contains(message, "(-10.0004 %; more than 10 % makes the mesh unusable)"), message);
        // Away from the limits, 3 digits.
        message = message_for(-0.0612345, "wall_volume_differs");
        CHECK_MESSAGE(contains(message, "(-6.12 %, more than 2 %)"), message);
    }
    SUBCASE("unusable mesh-inputs.json is reported and leaves the verdict alone") {
        const std::string dir = work_dir_with_tiny_mesh("report-inputs", true);
        write_text(join_path(dir, "mesh-inputs.json"), "{\"surface\": ");
        json report = mesh_report(dir);
        CHECK(report["verdict"] == "acceptable");
        const json* unreadable = find_issue(report, "mesh_inputs_unreadable");
        REQUIRE(unreadable != nullptr);
        CHECK((*unreadable)["severity"] == "warning");
        CHECK(contains((*unreadable)["message"].get<std::string>(), "is not valid JSON"));
        CHECK(report["wall"]["expectedVolume"].is_null());

        write_text(join_path(dir, "mesh-inputs.json"), R"({"surface":{"area":2.1}})");
        report = mesh_report(dir);
        CHECK(has_issue(report, "mesh_inputs_incomplete"));

        write_text(join_path(dir, "mesh-inputs.json"), R"({"surface":{"enclosedVolume":-0.3}})");
        report = mesh_report(dir);
        CHECK(has_issue(report, "mesh_inputs_invalid_volume"));
        CHECK(report["wall"]["expectedVolume"].is_null());
        CHECK(report["verdict"] == "acceptable");
    }
}

TEST_CASE("mesh report: the mesher's log") {
    const std::string dir = work_dir_with_tiny_mesh("report-log", false);
    const std::string log = join_path(dir, "gmsh.log");
    SUBCASE("no log") {
        const json report = mesh_report(dir);
        const json* missing = find_issue(report, "mesher_log_missing");
        REQUIRE(missing != nullptr);
        CHECK((*missing)["severity"] == "info");
        CHECK((*missing)["path"] == "gmsh.log");
        CHECK(report["verdict"] == "acceptable");
    }
    SUBCASE("an Error line") {
        write_text(log, "Info    : Meshing 3D...\nError   : HXT 3D mesh failed\nError   : again\nInfo    : Done\n");
        const json report = mesh_report(dir);
        CHECK(report["verdict"] == "unusable");
        const json* error = find_issue(report, "mesher_error");
        REQUIRE(error != nullptr);
        CHECK((*error)["message"] ==
              "The mesher log has 2 error lines; the first is \"Error   : HXT 3D mesh failed\".");
    }
    SUBCASE("open edges in the surface the mesher classified") {
        write_text(log, "Info    : Model has 0 non manifold mesh edges and 5 boundary mesh edges\r\n");
        const json report = mesh_report(dir);
        CHECK(report["verdict"] == "unusable");
        const json* open = find_issue(report, "mesher_open_surface");
        REQUIRE(open != nullptr);
        CHECK(contains((*open)["message"].get<std::string>(), "0 non-manifold and 5 open edges"));
    }
    SUBCASE("bytes that are not UTF-8 never break the JSON") {
        write_text(log, "Error   : cannot read 'fl\xe4kt.stl'\n");
        const json report = mesh_report(dir);
        const json* error = find_issue(report, "mesher_error");
        REQUIRE(error != nullptr);
        CHECK(contains((*error)["message"].get<std::string>(), "cannot read 'fl?kt.stl'"));
        CHECK_NOTHROW(dump_json(report));
        // Valid UTF-8 is kept.
        write_text(log, "Error   : cannot read 'fl\xc3\xa4kt.stl'\n");
        CHECK(contains((*find_issue(mesh_report(dir), "mesher_error"))["message"].get<std::string>(),
                       "fl\xc3\xa4kt.stl"));
    }
    SUBCASE("non-manifold edges in the surface the mesher classified") {
        write_text(log, "Info    : Model has 3 non manifold mesh edges and 0 boundary mesh edges\n");
        const json report = mesh_report(dir);
        CHECK(report["verdict"] == "unusable");
        const json* open = find_issue(report, "mesher_open_surface");
        REQUIRE(open != nullptr);
        CHECK(contains((*open)["message"].get<std::string>(), "3 non-manifold and 0 open edges"));
    }
    SUBCASE("a closed surface and the word Error inside a line are fine") {
        write_text(log, "Info    : Model has 0 non manifold mesh edges and 0 boundary mesh edges\n"
                        "Info    : Error estimate below tolerance\n");
        const json report = mesh_report(dir);
        CHECK(report["verdict"] == "acceptable");
        CHECK_FALSE(has_issue(report, "mesher_error"));
        CHECK_FALSE(has_issue(report, "mesher_open_surface"));
    }
}

TEST_CASE("mesh report: hand-written meshes") {
    SUBCASE("five tetrahedra in a cube are good") {
        const json report = mesh_report(work_dir_with_mesh("report-cube", kCubeOfFive));
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "good");
        CHECK(report["quality"]["minimum"].get<double>() == doctest::Approx(std::sqrt(3.0) - 1.0).epsilon(1e-12));
        CHECK(report["quality"]["maximum"].get<double>() == doctest::Approx(1.0).epsilon(1e-12));
        CHECK(report["quality"]["mean"].get<double>() ==
              doctest::Approx((4.0 * (std::sqrt(3.0) - 1.0) + 1.0) / 5.0).epsilon(1e-12));
        CHECK(report["quality"]["histogram"]["counts"][14] == 4);
        CHECK(report["quality"]["histogram"]["counts"][19] == 1);
        CHECK(report["boundary"]["faces"] == 12);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        // Only the two skipped checks remain, as notes.
        CHECK(issue_count(report, "error") == 0);
        CHECK(issue_count(report, "warning") == 0);
        CHECK(issue_count(report, "info") == 2);
    }
    SUBCASE("a wall around the fluid encloses a negative volume, whatever its node order") {
        const json report = mesh_report(work_dir_with_mesh("report-wall-around", kCubeWallAround));
        CHECK(report["wall"]["enclosedVolume"].get<double>() == doctest::Approx(-1.0).epsilon(1e-12));
    }
    SUBCASE("hexahedron and prism") {
        const json report = mesh_report(work_dir_with_mesh("report-hex-prism", kHexWithPrism));
        CHECK(report["cellTypes"] == json::parse(R"({"hexahedron":1,"prism":1})"));
        CHECK(report["quality"]["measure"] == "mixed: radiusRatio for simplices, scaledJacobian for others");
        CHECK(report["quality"]["minimum"].get<double>() == doctest::Approx(std::sqrt(2.0 / 3.0)).epsilon(1e-12));
        CHECK(report["boundary"]["faces"] == 9);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        CHECK(report["boundary"]["markerFacesNotOnBoundary"] == 0);
        CHECK(report["verdict"] == "good");
    }
    SUBCASE("2D: no wall volume") {
        const json report = mesh_report(work_dir_with_mesh("report-2d", kPlanarMixed));
        CHECK(report["dimension"] == 2);
        CHECK(report["cellTypes"] == json::parse(R"({"triangle":2,"quadrilateral":1})"));
        CHECK(report["boundary"]["faces"] == 6);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        CHECK(report["wall"]["enclosedVolume"].is_null());
        CHECK(report["verdict"] == "good");
    }
    SUBCASE("an inverted cell makes the mesh unusable") {
        const json report = mesh_report(work_dir_with_mesh("report-inverted", kInvertedTetrahedron));
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        CHECK(report["quality"]["invertedCells"] == 1);
        CHECK(report["quality"]["minimum"] == 0.0);
        const json* inverted = find_issue(report, "inverted_cells");
        REQUIRE(inverted != nullptr);
        CHECK(contains((*inverted)["message"].get<std::string>(), "1 cell is inverted (zero or negative volume)"));
        // Errors come before warnings and notes.
        CHECK(report["issues"][0]["severity"] == "error");
    }
    SUBCASE("a boundary face in no marker") {
        const json report = mesh_report(work_dir_with_mesh("report-unmarked", kUnmarkedFace));
        CHECK(report["boundary"]["unmarkedFaces"] == 1);
        CHECK(has_issue(report, "unmarked_boundary_faces"));
        CHECK(report["verdict"] == "unusable");
    }
    SUBCASE("marker faces that are not on the boundary") {
        // An interior face of the cube (between the middle and a corner tetrahedron) and
        // a triangle that is no face of any cell.
        std::string text = kCubeOfFive;
        const std::string from = "MARKER_ELEMS= 2\n5 0 1 2\n5 0 2 3\n";
        text.replace(text.find(from), from.size(), "MARKER_ELEMS= 4\n5 0 1 2\n5 0 2 3\n5 0 2 5\n5 0 1 6\n");
        const json report = mesh_report(work_dir_with_mesh("report-not-boundary", text));
        CHECK(report["boundary"]["markerFacesNotOnBoundary"] == 2);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        CHECK(has_issue(report, "marker_faces_not_on_boundary"));
        CHECK(report["verdict"] == "unusable");
    }
    SUBCASE("the leak signature: the wall lies inside the mesh") {
        // As in Validation/runs/gmsh-dev/neg_leaky.su2, where all 24187 wall faces lie
        // between two cells: the wall then encloses nothing.
        std::string text = kCubeOfFive;
        const std::string wall = "MARKER_ELEMS= 2\n5 0 1 2\n5 0 2 3\n";
        text.replace(text.find(wall), wall.size(), "MARKER_ELEMS= 1\n5 0 2 5\n");
        const std::string farfield = "MARKER_ELEMS= 10\n";
        text.replace(text.find(farfield), farfield.size(), "MARKER_ELEMS= 12\n5 0 1 2\n5 0 2 3\n");
        const std::string dir = work_dir_with_mesh("report-filled-body", text);
        write_mesh_inputs(dir, 0.2);
        const json report = mesh_report(dir);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        CHECK(report["boundary"]["markerFacesNotOnBoundary"] == 1);
        const double enclosed = report["wall"]["enclosedVolume"].get<double>();
        CHECK(enclosed == 0.0);
        CHECK_FALSE(std::signbit(enclosed));
        CHECK(report["wall"]["relativeDifference"] == -1.0);
        CHECK(has_issue(report, "leaky_wall"));
        CHECK(has_issue(report, "marker_faces_not_on_boundary"));
        CHECK(report["verdict"] == "unusable");
    }
    SUBCASE("a marker face listed twice") {
        std::string text = kCubeOfFive;
        const std::string wall = "MARKER_ELEMS= 2\n5 0 1 2\n5 0 2 3\n";
        text.replace(text.find(wall), wall.size(), "MARKER_ELEMS= 3\n5 0 1 2\n5 2 1 0\n5 0 2 3\n");
        const json report = mesh_report(work_dir_with_mesh("report-duplicate", text));
        CHECK(report["boundary"]["duplicateMarkerFaces"] == 1);
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
        CHECK(has_issue(report, "duplicate_marker_faces"));
        CHECK(report["verdict"] == "unusable");
        // The wall volume counts the face once: around the cube, -1 as without the copy.
        std::string around = kCubeWallAround;
        const std::string elems = "MARKER_ELEMS= 12\n";
        around.replace(around.find(elems), elems.size(), "MARKER_ELEMS= 13\n5 2 1 0\n");
        const json aroundReport = mesh_report(work_dir_with_mesh("report-duplicate-around", around));
        CHECK(aroundReport["wall"]["enclosedVolume"].get<double>() == doctest::Approx(-1.0).epsilon(1e-12));
    }
    SUBCASE("a hexahedron enclosed by its wall: quadrilateral faces in the wall volume") {
        const char* text = "NDIME= 3\nNELEM= 1\n12 0 1 2 3 4 5 6 7\nNPOIN= 8\n0 0 0\n1 0 0\n1 1 0\n0 1 0\n0 0 1\n"
                           "1 0 1\n1 1 1\n0 1 1\nNMARK= 2\nMARKER_TAG= wall\nMARKER_ELEMS= 6\n9 0 3 2 1\n9 4 5 6 7\n"
                           "9 0 1 5 4\n9 1 2 6 5\n9 2 3 7 6\n9 3 0 4 7\nMARKER_TAG= farfield\nMARKER_ELEMS= 0\n";
        const json report = mesh_report(work_dir_with_mesh("report-hex-around", text));
        CHECK(report["wall"]["enclosedVolume"].get<double>() == doctest::Approx(-1.0).epsilon(1e-12));
        CHECK(report["boundary"]["unmarkedFaces"] == 0);
    }
    SUBCASE("a file SU2 would misread is unusable, though AeroCore reads it") {
        std::string text = kCubeOfFive;
        text.replace(text.find("NELEM= 5"), 8, "NELEM = 5");
        const json report = mesh_report(work_dir_with_mesh("report-misread", text));
        CHECK(report["cells"] == 5);
        CHECK(report["verdict"] == "unusable");
        const json* misread = find_issue(report, "su2_would_misread");
        REQUIRE(misread != nullptr);
        CHECK(contains((*misread)["message"].get<std::string>(), "Line 2: SU2 expects 'NELEM='"));
    }
    SUBCASE("a face shared by three cells") {
        const char* text = "NDIME= 3\nNELEM= 3\n10 0 1 2 3\n10 0 2 1 4\n10 0 1 2 5\nNPOIN= 6\n0 0 0\n1 0 0\n0 1 0\n"
                           "0 0 1\n0 0 -1\n0.2 0.2 0.5\nNMARK= 0\n";
        const json report = mesh_report(work_dir_with_mesh("report-non-manifold", text));
        CHECK(report["boundary"]["nonManifoldFaces"] == 1);
        CHECK(has_issue(report, "non_manifold_faces"));
        CHECK(has_issue(report, "missing_wall_marker"));
        CHECK(report["wall"]["enclosedVolume"].is_null());
        CHECK(has_issue(report, "missing_farfield_marker"));
    }
    SUBCASE("a flat cell makes the mesh poor") {
        const json report = mesh_report(work_dir_with_mesh("report-flat", kFlatTetrahedron));
        CHECK(report["ok"] == true);
        CHECK(report["verdict"] == "poor");
        CHECK(report["quality"]["minimum"].get<double>() < 0.02);
        CHECK(has_issue(report, "very_low_quality"));
        CHECK(has_issue(report, "many_poor_cells"));
        CHECK_FALSE(has_issue(report, "some_poor_cells"));
    }
    SUBCASE("the empty mesh Gmsh writes after a failure") {
        const json report = mesh_report(work_dir_with_mesh("report-empty", kEmptyMesh));
        CHECK(report["ok"] == false);
        CHECK(report["verdict"] == "unusable");
        CHECK(report["cells"] == 0);
        CHECK(report["quality"]["minimum"].is_null());
        CHECK(report["quality"]["percentile1"].is_null());
        CHECK(report["quality"]["histogram"]["counts"] == json(std::vector<int>(20, 0)));
        CHECK(has_issue(report, "no_cells"));
        const json* wall = find_issue(report, "missing_wall_marker");
        REQUIRE(wall != nullptr);
        CHECK((*wall)["message"] == "The mesh has no marker named 'wall' (the body surface); its markers are: none.");
    }
}

TEST_CASE("mesh report: the verdict limits at 0.1, 0.02 and 0.5 %") {
    // 384 good tetrahedra of a cube plus separate cells of quality 0.044 (above 0.02).
    SUBCASE("one poor cell of 385 (0.26 %): acceptable") {
        const json report = mesh_report(work_dir_with_mesh("report-one-poor", generated_cube_mesh(4, {poor_tetrahedron(10)})));
        CHECK(report["cells"] == 385);
        CHECK(report["quality"]["poorCells"] == 1);
        CHECK(report["quality"]["minimum"].get<double>() == doctest::Approx(0.0439706999616386).epsilon(1e-9));
        CHECK(report["verdict"] == "acceptable");
        const json* poor = find_issue(report, "some_poor_cells");
        REQUIRE(poor != nullptr);
        CHECK(contains((*poor)["message"].get<std::string>(), "1 cell has quality below 0.1"));
        CHECK_FALSE(has_issue(report, "very_low_quality"));
    }
    SUBCASE("two poor cells of 386 (0.52 %): poor") {
        const json report = mesh_report(
            work_dir_with_mesh("report-two-poor", generated_cube_mesh(4, {poor_tetrahedron(10), poor_tetrahedron(20)})));
        CHECK(report["quality"]["poorCells"] == 2);
        CHECK(report["verdict"] == "poor");
        CHECK(has_issue(report, "many_poor_cells"));
        CHECK_FALSE(has_issue(report, "very_low_quality"));
    }
    SUBCASE("no poor cell: good") {
        const json report = mesh_report(work_dir_with_mesh("report-no-poor", generated_cube_mesh(4)));
        CHECK(report["quality"]["poorCells"] == 0);
        CHECK(report["verdict"] == "good");
    }
}

TEST_CASE("mesh report: no mesh, or a malformed one") {
    const std::string dir = fresh_dir("report-none");
    const auto [code, message] = error_of([&] { mesh_report(dir); });
    CHECK(code == AERO_ERR_IO);
    CHECK(contains(message, "The mesher produced no mesh"));

    write_text(join_path(dir, "mesh.su2"), "NDIME= 3\nNELEM= 1\n10 0 1 2\n");
    const auto [formatCode, formatMessage] = error_of([&] { mesh_report(dir); });
    CHECK(formatCode == AERO_ERR_FORMAT);
    CHECK(contains(formatMessage, "mesh.su2, line 3: a tetrahedron needs 4 node indices"));
}
