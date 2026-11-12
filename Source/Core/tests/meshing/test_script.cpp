#include <doctest/doctest.h>

#include <clocale>
#include <cstring>
#include <locale>
#include <stdexcept>
#include <string>
#include <vector>

#include "common/text.hpp"
#include "meshing/gmsh_script.hpp"
#include "meshing/mesh_plan.hpp"
#include "meshing_test_support.hpp"

using namespace aero;
using namespace meshing_test;

namespace {

MeshPlan tracer_plan(const Case& value) { return plan_mesh(wing_domain(value), value, 8); }

std::string tracer_script() { return gmsh_script(tracer_plan(tracer_case())); }

/// The first line that is neither empty nor a comment.
std::string first_statement(const std::string& script) {
    for (const std::string& line : lines_of(script)) {
        if (!line.empty() && line.compare(0, 2, "//") != 0) return line;
    }
    return std::string();
}

int line_index(const std::vector<std::string>& lines, const std::string& prefix) {
    for (std::size_t i = 0; i < lines.size(); ++i) {
        if (lines[i].compare(0, prefix.size(), prefix) == 0) return static_cast<int>(i);
    }
    return -1;
}

} // namespace

TEST_CASE("script options are the tested recipe's") {
    const std::string s = tracer_script();
    CHECK(first_statement(s).compare(0, 25, "General.AbortOnError = 3;") == 0);
    CHECK(count_line(s, "General.NumThreads = 8;") == 1);
    CHECK(count_line(s, "Geometry.Tolerance = 1e-9;") == 1);
    CHECK(count_prefix(s, "Mesh.MeshSizeFromPoints = 0;") == 1);
    CHECK(count_line(s, "Mesh.MeshSizeFromCurvature = 0;") == 1);
    CHECK(count_line(s, "Mesh.MeshSizeExtendFromBoundary = 0;") == 1);
    CHECK(count_line(s, "Mesh.MeshSizeMax = 2;") == 1);
    CHECK(count_prefix(s, "Mesh.Algorithm = 6;") == 1);
    CHECK(count_prefix(s, "Mesh.Algorithm3D = 10;") == 1);
    CHECK(count_line(s, "Mesh.Optimize = 1;") == 1);
    CHECK(count_line(s, "Mesh.OptimizeThreshold = 0.3;") == 1);
    CHECK(count_line(s, "Mesh.MshFileVersion = 4.1;") == 1);
    CHECK(count_line(s, "Mesh.Binary = 0;") == 1);
    CHECK(count_prefix(s, "Mesh.SaveAll = 0;") == 1);
    // The body: the exported patches, topology and geometry rebuilt for remeshing.
    CHECK(count_line(s, "Merge \"surface.stl\";") == 1);
    CHECK(count_line(s, "CreateTopology;") == 1);
    CHECK(count_line(s, "CreateGeometry;") == 1);
    CHECK(count_line(s, "body[] = Surface{:};") == 1);
    CHECK(count_prefix(s, "ClassifySurfaces") == 0);
}

TEST_CASE("script box corners for the default and the recipe's distances") {
    const std::string s = tracer_script();
    CHECK(count_line(s, "Point(p+0) = {-20, -22, -20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+1) = {41, -22, -20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+2) = {41, 22, -20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+3) = {-20, 22, -20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+4) = {-20, -22, 20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+5) = {41, -22, 20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+6) = {41, 22, 20.06, 2};") == 1);
    CHECK(count_line(s, "Point(p+7) = {-20, 22, 20.06, 2};") == 1);
    CHECK(count_prefix(s, "Point(") == 8);

    Case value = tracer_case();
    value.domain.upstream = 2.5;
    value.domain.downstream = 5.0;
    value.domain.lateral = 2.5;
    value.domain.vertical = 2.5;
    const std::string r = gmsh_script(tracer_plan(value));
    CHECK(count_line(r, "Point(p+0) = {-10, -12, -10.06, 2};") == 1);
    CHECK(count_line(r, "Point(p+6) = {21, 12, 10.06, 2};") == 1);
}

TEST_CASE("script box topology, volume and physical groups are the recipe's") {
    const std::string s = tracer_script();
    for (const char* line : {
             "Line(l+0) = {p+0, p+1}; Line(l+1) = {p+1, p+2}; Line(l+2) = {p+2, p+3};",
             "Line(l+3) = {p+3, p+0}; Line(l+4) = {p+4, p+5}; Line(l+5) = {p+5, p+6};",
             "Line(l+6) = {p+6, p+7}; Line(l+7) = {p+7, p+4}; Line(l+8) = {p+0, p+4};",
             "Line(l+9) = {p+1, p+5}; Line(l+10) = {p+2, p+6}; Line(l+11) = {p+3, p+7};",
             "For i In {0:5}",
             "  Plane Surface(s+i) = {c+i};",
             "EndFor",
             "box[] = {s:s+5};",
             "Surface Loop(sl) = {box[]};",
             "Surface Loop(sl+1) = {body[]};",
             "Physical Surface(\"wall\", 1) = {body[]};",
             "Physical Surface(\"farfield\", 2) = {box[]};",
             "Physical Volume(\"fluid\", 3) = {1};",
         }) {
        CAPTURE(line);
        CHECK(count_line(s, line) == 1);
    }
    for (const char* prefix : {
             "Curve Loop(c+0) = {l+0, l+1, l+2, l+3};",
             "Curve Loop(c+1) = {l+4, l+5, l+6, l+7};",
             "Curve Loop(c+2) = {l+0, l+9, -(l+4), -(l+8)};",
             "Curve Loop(c+3) = {l+2, l+11, -(l+6), -(l+10)};",
             "Curve Loop(c+4) = {l+3, l+8, -(l+7), -(l+11)};",
             "Curve Loop(c+5) = {l+1, l+10, -(l+5), -(l+9)};",
             "Volume(1) = {sl, sl+1};",
         }) {
        CAPTURE(prefix);
        CHECK(count_prefix(s, prefix) == 1);
    }
    CHECK(count_prefix(s, "Physical") == 3);
}

TEST_CASE("script size fields") {
    const MeshPlan plan = tracer_plan(tracer_case());
    const std::string s = gmsh_script(plan);
    for (const std::string& line : std::vector<std::string>{
             "Field[1] = Distance;",
             "Field[1].SurfacesList = {body[]};",
             "Field[1].Sampling = 100;",
             "Field[2] = Threshold;",
             "Field[2].InField = 1;",
             "Field[2].SizeMin = 0.03;",
             "Field[2].SizeMax = 2;",
             "Field[2].DistMin = 0.02;",
             "Field[2].DistMax = " + format_number(plan.distMax) + ";",
             "Field[2].Sigmoid = 0;",
             "Field[3] = Box;",
             "Field[3].VIn = 0.12;",
             "Field[3].VOut = 2;",
             "Field[3].XMin = 0.8; Field[3].XMax = 3;",
             "Field[3].YMin = -2.3; Field[3].YMax = 2.3;",
             "Field[3].ZMin = -0.56; Field[3].ZMax = 0.56;",
             "Field[3].Thickness = 1.5;",
             "Field[4] = Min;",
             "Field[4].FieldsList = {2, 3};",
             "Background Field = 4;",
         }) {
        CAPTURE(line);
        CHECK(count_line(s, line) == 1);
    }
    CHECK(plan.distMax == doctest::Approx(6.586667).epsilon(1e-6));
}

TEST_CASE("script meshes once and saves the SU2 mesh once, at the end") {
    const std::string s = tracer_script();
    const std::vector<std::string> lines = lines_of(s);
    CHECK(count_line(s, "Mesh 3;") == 1);
    CHECK(count_line(s, "Save \"mesh.su2\";") == 1);
    CHECK(count_prefix(s, "Save") == 1);
    CHECK(count_prefix(s, "Mesh 3") == 1);
    const int mesh = line_index(lines, "Mesh 3;");
    const int save = line_index(lines, "Save ");
    CHECK(line_index(lines, "Background Field") < mesh);
    CHECK(mesh < save);
    CHECK(save == static_cast<int>(lines.size()) - 1);
    CHECK(s.back() == '\n');
}

TEST_CASE("script without remeshing keeps the exported triangles") {
    Case value = tracer_case();
    value.mesh.remeshSurface = false;
    const std::string s = gmsh_script(tracer_plan(value));
    CHECK(count_line(s, "Merge \"surface.stl\";") == 1);
    CHECK(count_line(s, "CreateTopology;") == 0);
    CHECK(count_line(s, "CreateGeometry;") == 0);
    CHECK(count_line(s, "body[] = Surface{:};") == 1);
    CHECK(contains(s, "not yet validated with Gmsh"));
    // Everything else is unchanged.
    std::string withRemesh = tracer_script();
    for (const char* removed : {"CreateTopology;\n", "CreateGeometry;\n"}) {
        withRemesh.erase(withRemesh.find(removed), std::strlen(removed));
    }
    const auto statements = [](const std::string& text) {
        std::string out;
        for (const std::string& line : lines_of(text)) {
            if (!line.empty() && line.compare(0, 2, "//") != 0) out += line + "\n";
        }
        return out;
    };
    CHECK(statements(s) == statements(withRemesh));
}

TEST_CASE("script without the wake has no box field") {
    Case value = tracer_case();
    value.mesh.wake.enabled = false;
    const std::string s = gmsh_script(tracer_plan(value));
    CHECK(count_prefix(s, "Field[3]") == 0);
    CHECK(count_prefix(s, "Field[4]") == 0);
    CHECK(count_line(s, "Background Field = 2;") == 1);
    CHECK(count_prefix(s, "Background Field") == 1);
    CHECK(count_line(s, "Field[2] = Threshold;") == 1);
    CHECK(count_line(s, "Mesh 3;") == 1);
}

TEST_CASE("script follows the optimisation switch and the thread count") {
    Case value = tracer_case();
    value.mesh.optimize = false;
    value.mesh.threads = 3;
    const std::string s = gmsh_script(tracer_plan(value));
    CHECK(count_line(s, "Mesh.Optimize = 0;") == 1);
    CHECK(count_line(s, "General.NumThreads = 3;") == 1);
}

TEST_CASE("script numbers are written with a dot regardless of the locale") {
    const std::string reference = tracer_script();
    std::string chosen;
    for (const char* name : {"de_DE.UTF-8", "fr_FR.UTF-8", "sv_SE.UTF-8", "de_DE", "fr_FR"}) {
        if (std::setlocale(LC_ALL, name) != nullptr) {
            chosen = name;
            break;
        }
    }
    if (chosen.empty()) {
        MESSAGE("no locale with a decimal comma is installed; the locale part of this test did not run");
        return;
    }
    REQUIRE(std::string(std::localeconv()->decimal_point) == ",");
    try {
        std::locale::global(std::locale(chosen.c_str()));
    } catch (const std::runtime_error&) {
        // The C locale alone already changes printf-style formatting.
    }
    const std::string localized = tracer_script();
    std::locale::global(std::locale::classic());
    std::setlocale(LC_ALL, "C");
    CHECK(localized == reference);
    CHECK(count_line(localized, "Field[2].SizeMin = 0.03;") == 1);
    CHECK_FALSE(contains(localized, "0,03"));
}

TEST_CASE("every script statement is complete") {
    // A light syntax check: statements end with ';' (apart from the For loop), brackets
    // and quotes are balanced on every line.
    for (const bool remesh : {true, false}) {
        for (const bool wake : {true, false}) {
            Case value = tracer_case();
            value.mesh.remeshSurface = remesh;
            value.mesh.wake.enabled = wake;
            for (const std::string& raw : lines_of(gmsh_script(tracer_plan(value)))) {
                std::string line = raw;
                const std::string::size_type comment = line.find("//");
                if (comment != std::string::npos) line = line.substr(0, comment);
                while (!line.empty() && line.back() == ' ') line.pop_back();
                if (line.empty()) continue;
                CAPTURE(raw);
                if (line != "For i In {0:5}" && line != "EndFor") CHECK(line.back() == ';');
                int round = 0, curly = 0, square = 0, quotes = 0;
                for (const char c : line) {
                    round += c == '(' ? 1 : c == ')' ? -1 : 0;
                    curly += c == '{' ? 1 : c == '}' ? -1 : 0;
                    square += c == '[' ? 1 : c == ']' ? -1 : 0;
                    quotes += c == '"' ? 1 : 0;
                }
                CHECK(round == 0);
                CHECK(curly == 0);
                CHECK(square == 0);
                CHECK(quotes % 2 == 0);
            }
        }
    }
}

TEST_CASE("negative zero is written as 0") {
    // A body whose y range ends at 0 with lateral distance 0: not a valid case, so build the
    // plan directly.
    MeshPlan plan = tracer_plan(tracer_case());
    plan.boxMin.y = -0.0;
    plan.wake.min.z = -0.0;
    const std::string s = gmsh_script(plan);
    CHECK(count_line(s, "Point(p+0) = {-20, 0, -20.06, 2};") == 1);
    CHECK(count_line(s, "Field[3].ZMin = 0; Field[3].ZMax = 0.56;") == 1);
    CHECK_FALSE(contains(s, "-0,"));
    CHECK_FALSE(contains(s, "-0;"));
}
