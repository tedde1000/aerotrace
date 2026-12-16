#include <doctest/doctest.h>

#include <string>
#include <vector>

#include "../test_support.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "meshing/gmsh_output.hpp"

using namespace aero;

namespace {

struct Expected {
    const char* kind;
    std::string message;
    double fraction;  // < 0: null
};

void check_events(const json& result, const std::vector<Expected>& expected) {
    REQUIRE(result.is_object());
    REQUIRE(result.size() == 1);
    const json& events = result.at("events");
    REQUIRE(events.is_array());
    CHECK(events.size() == expected.size());
    for (std::size_t i = 0; i < events.size() && i < expected.size(); ++i) {
        CAPTURE(i);
        const json& e = events[i];
        std::string keys;
        for (const auto& item : e.items()) keys += item.key() + ",";
        CHECK(keys == "kind,message,fraction,");
        CHECK(e["kind"] == expected[i].kind);
        CHECK(e["message"] == expected[i].message);
        if (expected[i].fraction < 0.0) {
            CHECK(e["fraction"].is_null());
        } else {
            CHECK(e["fraction"].get<double>() == expected[i].fraction);
        }
    }
    CHECK_NOTHROW((void)dump_json(result));
}

std::string data(const std::string& name) { return read_file(join_path(test_data_dir(), name)); }

const char* kOpen =
    "Model has 0 non manifold mesh edges and 5 boundary mesh edges: the surface is not closed and manifold, so "
    "the volume mesh would be wrong.";

} // namespace

// Expected events: the lines awk selects from the real logs (trimmed lines starting with
// "Error" or "Warning", "Model has" anywhere, Info lines "Meshing nD..." / "Done meshing nD").

TEST_CASE("real log of a successful run: six progress events, nothing else") {
    // Its second line is "Info    : Running 'gmsh -setnumber General.AbortOnError 3 ...'",
    // followed by "[  0%] Meshing curve" lines and quality tables: all dropped.
    check_events(parse_gmsh_output(data("su2-tiny/gmsh.log")),
                 {{"progress", "Meshing 1D...", 0.1},
                  {"progress", "Done meshing 1D (Wall 0.00858829s, CPU 0.049915s)", 0.3},
                  {"progress", "Meshing 2D...", 0.3},
                  {"progress", "Done meshing 2D (Wall 0.0245946s, CPU 0.155832s)", 0.6},
                  {"progress", "Meshing 3D...", 0.6},
                  {"progress", "Done meshing 3D (Wall 0.931379s, CPU 5.60819s)", 0.9}});
}

TEST_CASE("real log of a leaky surface: the open-edge line is an error") {
    // Gmsh itself reported no error and wrote a wrong mesh (gmsh.md section 5).
    check_events(parse_gmsh_output(data("meshing/gmsh-leaky-surface.log")),
                 {{"error", kOpen, -1.0},
                  {"progress", "Meshing 1D...", 0.1},
                  {"progress", "Done meshing 1D (Wall 0.136676s, CPU 0.165235s)", 0.3},
                  {"progress", "Meshing 2D...", 0.3},
                  {"warning", "58 elements remain invalid in surface 12", -1.0},
                  {"progress", "Done meshing 2D (Wall 6.55871s, CPU 8.11896s)", 0.6},
                  {"progress", "Meshing 3D...", 0.6},
                  {"progress", "Done meshing 3D (Wall 2.58715s, CPU 7.27374s)", 0.9}});
}

TEST_CASE("real log of a self-intersecting surface in keep-going mode") {
    check_events(parse_gmsh_output(data("meshing/gmsh-self-intersecting.log")),
                 {{"progress", "Meshing 1D...", 0.1},
                  {"progress", "Done meshing 1D (Wall 0.375688s, CPU 0.580568s)", 0.3},
                  {"progress", "Meshing 2D...", 0.3},
                  {"progress", "Done meshing 2D (Wall 0.528071s, CPU 2.53626s)", 0.6},
                  {"progress", "Meshing 3D...", 0.6},
                  {"error", "HXT 3D mesh failed", -1.0},
                  {"warning", "No elements in volume 1", -1.0},
                  {"progress", "Done meshing 3D (Wall 0.103232s, CPU 0.279357s)", 0.9}});
}

TEST_CASE("failure lines as quoted in gmsh.md section 5") {
    // The research notes collapse Gmsh's padding to "Info :".
    const std::string text =
        "Info : Model has 0 non manifold mesh edges and 5 boundary mesh edges\n"
        "Warning : 58 elements remain invalid in surface 12\n"
        "Error   : HXT 3D mesh failed\n"
        "Warning : No elements in volume 1\n"
        "Info : Recovering 25 missing facet(s)\n"
        "Info : failed to recover constrained lines/triangles\n"
        "Error : HXT 3D mesh failed\n";
    check_events(parse_gmsh_output(text), {{"error", kOpen, -1.0},
                                           {"warning", "58 elements remain invalid in surface 12", -1.0},
                                           {"error", "HXT 3D mesh failed", -1.0},
                                           {"warning", "No elements in volume 1", -1.0},
                                           {"error", "HXT 3D mesh failed", -1.0}});
}

TEST_CASE("a closed surface's classification line is information") {
    check_events(parse_gmsh_output("Info    : Model has 0 non manifold mesh edges and 0 boundary mesh edges\n"),
                 {{"info", "Model has 0 non manifold mesh edges and 0 boundary mesh edges", -1.0}});
    check_events(parse_gmsh_output("Info    : Model has 3 non manifold mesh edges and 0 boundary mesh edges\n"),
                 {{"error",
                   "Model has 3 non manifold mesh edges and 0 boundary mesh edges: the surface is not closed and "
                   "manifold, so the volume mesh would be wrong.",
                   -1.0}});
    // Malformed variants are not classification lines.
    check_events(parse_gmsh_output("Info    : Model has x non manifold mesh edges and 0 boundary mesh edges\n"
                                   "Info    : Model has 1 non manifold mesh edges\n"),
                 {});
}

TEST_CASE("what is dropped and what is not") {
    check_events(parse_gmsh_output("Info    : Running 'gmsh -setnumber General.AbortOnError 3 domain.geo'\n"
                                   "Info    : [  0%] Meshing curve 11 (Line)\n"
                                   "Info    : Meshing 3D in parallel\n"
                                   "Info    : Done optimizing mesh (Wall 0.1s, CPU 0.2s)\n"
                                   "Info    : 38025 nodes 220387 elements\n"
                                   "gmsh-run: Gmsh raised: HXT 3D mesh failed\n"
                                   "Infos   : Meshing 1D...\n"
                                   "Info: Meshing 1D...\n"),
                 {{"progress", "Meshing 1D...", 0.1}});
    // Leading spaces are trimmed (as the volmesh report does); an Error line without the
    // usual colon keeps its whole text.
    check_events(parse_gmsh_output("   Error   : indented\nError\nWarning: tight\n"),
                 {{"error", "indented", -1.0}, {"error", "Error", -1.0}, {"warning", "tight", -1.0}});
}

TEST_CASE("line endings, empty text and an unterminated last line") {
    check_events(parse_gmsh_output(""), {});
    check_events(parse_gmsh_output("\n\r\n  \n"), {});
    check_events(parse_gmsh_output("Info    : Meshing 1D...\r\nError   : first\r\nError   : last"),
                 {{"progress", "Meshing 1D...", 0.1}, {"error", "first", -1.0}, {"error", "last", -1.0}});
}

TEST_CASE("messages are valid UTF-8 and bounded") {
    // An invalid byte, a control character, a valid two-byte character, and a three-byte
    // character cut off at the end of the text (live output read mid-write).
    check_events(parse_gmsh_output("Error   : bad \xff byte\x01 and \xc3\xa9 ok\nError   : cut \xe2\x82"),
                 {{"error", "bad ? byte? and \xc3\xa9 ok", -1.0}, {"error", "cut ??", -1.0}});

    const json longAscii = parse_gmsh_output("Error   : " + std::string(5000, 'a'));
    const std::string a = longAscii["events"][0]["message"].get<std::string>();
    CHECK(a.size() == 2003);
    CHECK(a.compare(2000, 3, "...") == 0);

    // A two-byte character straddling the limit is not split.
    std::string accents = "a";
    for (int i = 0; i < 1500; ++i) accents += "\xc3\xa9";
    const json longAccents = parse_gmsh_output("Warning : " + accents);
    const std::string b = longAccents["events"][0]["message"].get<std::string>();
    CHECK(b.size() == 1999 + 3);
    CHECK(b.compare(1999, 3, "...") == 0);
    CHECK_NOTHROW((void)dump_json(longAccents));
}
