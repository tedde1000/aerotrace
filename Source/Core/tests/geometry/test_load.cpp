// Loading every supported format, welding, and the load errors.

#include <cmath>
#include <cstdio>
#include <iostream>
#include <string>

#include <fcntl.h>
#include <unistd.h>

#include <vtkNew.h>
#include <vtkPolyData.h>
#include <vtkSTLReader.h>

#include "doctest/doctest.h"
#include "geometry/trimesh.hpp"
#include "geometry/weld.hpp"
#include "geometry_test_support.hpp"

using namespace aero;
using namespace geometry_test;

namespace {

void check_unit_cube(const TriMesh& mesh) {
    CHECK(mesh.vertex_count() == 8);
    CHECK(mesh.triangle_count() == 12);
    const GeometryReport report = validate_trimesh(mesh);
    CHECK(report.enclosedVolume == doctest::Approx(1.0).epsilon(1e-12));
    CHECK(report.surfaceArea == doctest::Approx(6.0).epsilon(1e-12));
    CHECK(report.orientation == "outward");
    CHECK(report.meshable);
    CHECK(report.components == 1);
}

} // namespace

TEST_CASE("binary and ASCII STL of the unit cube load to 8 welded vertices") {
    const std::string binary = tmp_path("cube-binary.stl");
    const std::string ascii = tmp_path("cube-ascii.STL");
    write_binary_stl(binary, cube());
    write_ascii_stl(ascii, cube());

    const TriMesh fromBinary = load_trimesh(binary);
    check_unit_cube(fromBinary);
    CHECK(fromBinary.format == "stl");
    CHECK(fromBinary.path == binary);
    CHECK(fromBinary.weldTolerance == doctest::Approx(1e-9 * std::sqrt(3.0)));
    CHECK(fromBinary.mergedWithinTolerance == 0);

    const TriMesh fromAscii = load_trimesh(ascii);  // upper-case extension
    check_unit_cube(fromAscii);
    CHECK(fromAscii.format == "stl");
}

TEST_CASE("degenerate and duplicate triangles in an STL file reach validation") {
    TriMesh m = cube();
    m.triangles.insert(m.triangles.end(), {0, 0, 1, 0, 2, 1});  // repeated vertex; copy of triangle 0
    const std::string path = tmp_path("cube-defects.stl");
    write_ascii_stl(path, m);
    const TriMesh loaded = load_trimesh(path);
    CHECK(loaded.triangle_count() == 14);
    const GeometryReport r = validate_trimesh(loaded);
    CHECK(r.degenerateTriangles == 1);
    CHECK(r.duplicateTriangles == 1);

    // Why the loader turns VTK's merging off: with its default merging, vtkSTLReader
    // drops the triangle whose merged corners coincide.
    vtkNew<vtkSTLReader> reader;
    reader->SetFileName(path.c_str());
    reader->Update();
    CHECK(reader->GetOutput()->GetNumberOfPolys() == 13);
}

TEST_CASE("OBJ and ASCII PLY quads are triangulated") {
    const std::string obj = tmp_path("cube-quads.obj");
    const std::string ply = tmp_path("cube-quads.ply");
    write_quad_cube_obj(obj);
    write_quad_cube_ply(ply);
    const TriMesh fromObj = load_trimesh(obj);
    check_unit_cube(fromObj);
    CHECK(fromObj.format == "obj");
    const TriMesh fromPly = load_trimesh(ply);
    check_unit_cube(fromPly);
    CHECK(fromPly.format == "ply");
}

TEST_CASE("glTF and GLB apply the node translation") {
    const Vec3 shift{10.0, 20.0, -30.0};
    for (const char* name : {"cube.gltf", "cube.glb"}) {
        CAPTURE(name);
        const std::string path = tmp_path(name);
        if (std::string(name) == "cube.gltf") write_cube_gltf(path, shift);
        else write_cube_glb(path, shift);
        const TriMesh mesh = load_trimesh(path);
        check_unit_cube(mesh);
        const json info = geometry_info_to_json(mesh);
        CHECK(info["bounds"]["min"] == json::parse("[10,20,-30]"));
        CHECK(info["bounds"]["max"] == json::parse("[11,21,-29]"));
    }
}

TEST_CASE("glTF with a missing texture image loads, with an info note") {
    const std::string buffer = cube_buffer();
    const std::string entry = R"({"byteLength":)" + std::to_string(buffer.size()) +
                              R"(,"uri":"data:application/octet-stream;base64,)" + base64(buffer) + R"("})";
    std::string text = cube_gltf_json(entry, {0.0, 0.0, 0.0});
    text.insert(1, R"("images":[{"uri":"missing.png"}],"textures":[{"source":0}],)"
                   R"("materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],)");
    text.insert(text.find(R"("indices":1,)"), R"("material":0,)");
    const std::string path = tmp_path("missing-texture.gltf");
    write_file(path, text);
    const TriMesh mesh = load_trimesh(path);
    check_unit_cube(mesh);
    REQUIRE(mesh.readerWarnings.size() == 1);
    CHECK(mesh.readerWarnings[0] == "1 texture image was not read; the core uses the geometry only.");
}

TEST_CASE("the info JSON follows the documented layout") {
    const std::string path = tmp_path("cube-info.stl");
    write_binary_stl(path, cube(2.0, {1.0, 0.0, 0.0}));
    const json info = geometry_info_to_json(load_trimesh(path));
    std::string keys;
    for (const auto& item : info.items()) keys += item.key() + ",";
    CHECK(keys == "format,path,vertices,triangles,bounds,size,surfaceArea,components,weld,readerWarnings,");
    CHECK(info["readerWarnings"] == json::array());
    CHECK(info["vertices"] == 8);
    CHECK(info["triangles"] == 12);
    CHECK(info["bounds"]["min"] == json::parse("[1,0,0]"));
    CHECK(info["size"] == json::parse("[2,2,2]"));
    CHECK(info["surfaceArea"].get<double>() == doctest::Approx(24.0));
    CHECK(info["components"] == 1);
    CHECK(info["weld"]["tolerance"].get<double>() == doctest::Approx(1e-9 * std::sqrt(12.0)));
    CHECK(info["weld"]["mergedWithinTolerance"] == 0);
}

TEST_CASE("the weldTolerance option merges vertices that the automatic tolerance keeps apart") {
    // Two triangles sharing an edge; the second triangle's copy of (1,0,0) is 1e-5 off.
    TriMesh pair;
    pair.points = {0, 0, 0, 1, 0, 0, 0, 1, 0, 1.00001, 0, 0, 1, 1, 0};
    pair.triangles = {0, 1, 2, 2, 3, 4};
    const std::string path = tmp_path("near-coincident.stl");
    write_ascii_stl(path, pair);

    const TriMesh automatic = load_trimesh(path);
    CHECK(automatic.vertex_count() == 5);
    CHECK(automatic.mergedWithinTolerance == 0);

    LoadOptions options;
    options.weldTolerance = 1e-4;
    const TriMesh welded = load_trimesh(path, options);
    CHECK(welded.vertex_count() == 4);
    CHECK(welded.weldTolerance == 1e-4);
    CHECK(welded.mergedWithinTolerance == 1);
    CHECK(validate_trimesh(welded).openEdges == 4);  // the shared edge is now one edge
}

TEST_CASE("weld rule: identical positions always merge, others merge with the nearest within the tolerance") {
    using geometry_detail::weld_vertices;
    // Raw points: 0 and 3 identical (with -0), 1 and 4 at 0.4 apart, 2 and 5 at 2e-9.
    const std::vector<double> points = {0, 0, 0,  1, 0, 0,  0, 1, 0,
                                        -0.0, 0, 0,  1.4, 0, 0,  2e-9, 1, 0,  5, 5, 5};
    const std::vector<std::size_t> triangles = {0, 1, 2, 3, 4, 5};  // point 6 is unused

    const auto exactOnly = weld_vertices(points, triangles, 1e-12);
    CHECK(exactOnly.points.size() == 5 * 3);  // 0/3 merged; 2/5 too far apart; 6 dropped
    CHECK(exactOnly.triangles == std::vector<std::uint32_t>{0, 1, 2, 0, 3, 4});
    CHECK(exactOnly.mergedWithinTolerance == 0);

    const auto loose = weld_vertices(points, triangles, 1e-8);
    CHECK(loose.points.size() == 4 * 3);
    CHECK(loose.triangles == std::vector<std::uint32_t>{0, 1, 2, 0, 3, 2});
    CHECK(loose.mergedWithinTolerance == 1);
    CHECK(loose.points[2 * 3] == 0.0);  // kept vertices never move

    const auto automatic = weld_vertices(points, triangles, 0.0);
    CHECK(automatic.tolerance == doctest::Approx(1e-9 * std::sqrt(1.4 * 1.4 + 1.0)));

    CHECK(error_code([&] { weld_vertices(points, triangles, -1.0); }) == AERO_ERR_INVALID_ARGUMENT);
    const std::vector<double> bad = {0, 0, 0, 1, 0, 0, std::nan(""), 1, 0};
    CHECK(error_code([&] { weld_vertices(bad, {0, 1, 2}, 0.0); }) == AERO_ERR_FORMAT);
}

TEST_CASE("load errors: unknown extension, missing file, folder, no triangles, bad tolerance") {
    std::string message;
    CHECK(error_code([] { load_trimesh(tmp_path("model.xyz")); }, &message) == AERO_ERR_UNSUPPORTED);
    CHECK(message.find("'.xyz'") != std::string::npos);
    CHECK(message.find("STL (.stl), OBJ (.obj), PLY (.ply) and glTF (.gltf, .glb)") != std::string::npos);
    CHECK(error_code([] { load_trimesh(tmp_path("noextension")); }) == AERO_ERR_UNSUPPORTED);

    CHECK(error_code([] { load_trimesh(tmp_path("missing.stl")); }, &message) == AERO_ERR_IO);
    CHECK(message.find("does not exist") != std::string::npos);
    const std::string folder = tmp_path("folder.stl");
    ensure_directory(folder);
    CHECK(error_code([&] { load_trimesh(folder); }) == AERO_ERR_IO);

    const std::string empty = tmp_path("empty.stl");
    write_file(empty, "solid empty\nendsolid empty\n");
    CHECK(error_code([&] { load_trimesh(empty); }, &message) == AERO_ERR_FORMAT);
    CHECK(message.find("contains no triangles") != std::string::npos);

    const std::string garbage = tmp_path("garbage.obj");
    write_file(garbage, "this is not an OBJ file\n");
    CHECK(error_code([&] { load_trimesh(garbage); }) == AERO_ERR_FORMAT);

    LoadOptions options;
    options.weldTolerance = -1.0;
    const std::string cubePath = tmp_path("cube-options.stl");
    write_binary_stl(cubePath, cube());
    CHECK(error_code([&] { load_trimesh(cubePath, options); }) == AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("reader warnings become info notes and never block meshing") {
    TriMesh m = cube();
    m.readerWarnings = {"Unsupported extension KHR_example.", "Material 0 ignored."};
    const GeometryReport r = validate_trimesh(m);
    CHECK(r.meshable);
    std::size_t notes = 0;
    for (const Issue& issue : r.issues) {
        if (issue.code != "reader_warning") continue;
        ++notes;
        CHECK(issue.severity == Severity::Info);
        CHECK(issue.message.rfind("The file reader reported: ", 0) == 0);
    }
    CHECK(notes == 2);
    CHECK(geometry_info_to_json(m)["readerWarnings"].size() == 2);

    m.readerWarnings.clear();
    for (int i = 0; i < 13; ++i) m.readerWarnings.push_back("warning " + std::to_string(i));
    notes = 0;
    std::string last;
    for (const Issue& issue : validate_trimesh(m).issues) {
        if (issue.code == "reader_warning") {
            ++notes;
            last = issue.message;
        }
    }
    CHECK(notes == 11);  // ten listed, one summary
    CHECK(last.find("3 further warnings") != std::string::npos);
}

namespace {
/// Redirects file descriptor 2 to a file while it lives; text() is what reached stderr.
class StderrCapture {
public:
    explicit StderrCapture(std::string path) : path_(std::move(path)) {
        std::fflush(stderr);
        std::cerr.flush();
        saved_ = dup(2);
        const int fd = open(path_.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
        dup2(fd, 2);
        close(fd);
    }
    ~StderrCapture() { restore(); }
    std::string text() {
        restore();
        return read_file(path_);
    }

private:
    void restore() {
        if (saved_ < 0) return;
        std::fflush(stderr);
        std::cerr.flush();
        dup2(saved_, 2);
        close(saved_);
        saved_ = -1;
    }
    std::string path_;
    int saved_ = -1;
};
} // namespace

// glTF and GLB are left out: their JSON parse error goes through vtkLogger (loguru) straight to stderr, which no
// observer catches (m4-closeout.md, section 7; NEXT_SESSION.md section 4, item 13).
TEST_CASE("a junk STL, OBJ or PLY file fails with a format error and nothing on stderr (item 13)") {
    for (const std::string name : {"junk.stl", "junk.obj", "junk.ply"}) {
        CAPTURE(name);
        const std::string path = tmp_path(name);
        write_file(path, "this is not a model file\nat all\n");
        StderrCapture capture(tmp_path(name + ".stderr"));
        std::string message;
        const int code = error_code([&] { load_trimesh(path); }, &message);
        const std::string leaked = capture.text();
        CHECK(code == AERO_ERR_FORMAT);
        CHECK_MESSAGE(leaked.empty(), leaked);
        CHECK_MESSAGE(message.find("returned failure for request") == std::string::npos, message);
    }
}
