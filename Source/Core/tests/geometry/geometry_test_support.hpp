#pragma once

// Shapes generated in code and writers for every supported file format, so the
// geometry tests need no input files.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

#include "../test_support.hpp"
#include "common/error.hpp"
#include "common/files.hpp"
#include "common/math.hpp"
#include "common/text.hpp"
#include "geometry/trimesh.hpp"

namespace geometry_test {

using aero::TriMesh;
using aero::Vec3;

inline std::string tmp_path(const std::string& name) {
    const std::string dir = aero::join_path(test_tmp_dir(), "geometry");
    aero::ensure_directory(dir);
    return aero::join_path(dir, name);
}

/// The error code `body` throws (AERO_OK if it does not throw).
template <typename Body>
aero_status error_code(Body&& body, std::string* message = nullptr) {
    try {
        body();
    } catch (const aero::Error& e) {
        if (message != nullptr) *message = e.what();
        return e.code();
    }
    return AERO_OK;
}

// ------------------------------------------------------------------- shapes

/// [0,1]^3 scaled by `size` and shifted by `origin`: 8 vertices, 12 outward triangles.
inline TriMesh cube(double size = 1.0, Vec3 origin = {}) {
    static const double corners[8][3] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0},
                                         {0, 0, 1}, {1, 0, 1}, {1, 1, 1}, {0, 1, 1}};
    TriMesh m;
    for (const auto& c : corners) {
        m.points.push_back(origin.x + size * c[0]);
        m.points.push_back(origin.y + size * c[1]);
        m.points.push_back(origin.z + size * c[2]);
    }
    m.triangles = {0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
                   3, 7, 6, 3, 6, 2, 0, 4, 7, 0, 7, 3, 1, 2, 6, 1, 6, 5};
    m.format = "test";
    return m;
}

inline TriMesh reversed(TriMesh m) {
    for (std::size_t t = 0; t < m.triangle_count(); ++t) std::swap(m.triangles[3 * t + 1], m.triangles[3 * t + 2]);
    return m;
}

inline TriMesh combined(const TriMesh& a, const TriMesh& b) {
    TriMesh m = a;
    const auto offset = static_cast<std::uint32_t>(a.vertex_count());
    m.points.insert(m.points.end(), b.points.begin(), b.points.end());
    for (const std::uint32_t index : b.triangles) m.triangles.push_back(index + offset);
    return m;
}

/// Closed UV sphere with poles on z, outward triangles.
inline TriMesh uv_sphere(double radius, int slices, int stacks) {
    TriMesh m;
    m.points = {0.0, 0.0, radius};
    for (int i = 1; i < stacks; ++i) {
        const double theta = aero::kPi * i / stacks;
        for (int j = 0; j < slices; ++j) {
            const double phi = 2.0 * aero::kPi * j / slices;
            m.points.push_back(radius * std::sin(theta) * std::cos(phi));
            m.points.push_back(radius * std::sin(theta) * std::sin(phi));
            m.points.push_back(radius * std::cos(theta));
        }
    }
    m.points.insert(m.points.end(), {0.0, 0.0, -radius});
    const auto ring = [&](int i, int j) {
        return static_cast<std::uint32_t>(1 + (i - 1) * slices + (j % slices));
    };
    const auto south = static_cast<std::uint32_t>(m.vertex_count() - 1);
    for (int j = 0; j < slices; ++j) m.triangles.insert(m.triangles.end(), {0u, ring(1, j), ring(1, j + 1)});
    for (int i = 1; i + 1 < stacks; ++i) {
        for (int j = 0; j < slices; ++j) {
            m.triangles.insert(m.triangles.end(), {ring(i, j), ring(i + 1, j), ring(i + 1, j + 1)});
            m.triangles.insert(m.triangles.end(), {ring(i, j), ring(i + 1, j + 1), ring(i, j + 1)});
        }
    }
    for (int j = 0; j < slices; ++j) {
        m.triangles.insert(m.triangles.end(), {south, ring(stacks - 1, j + 1), ring(stacks - 1, j)});
    }
    m.format = "test";
    return m;
}

struct Wing {
    TriMesh mesh;
    std::vector<std::string> tags;  ///< upper | lower | tip_ymin | tip_ymax, per triangle
    double thickness = 0.0;         ///< largest thickness of the discrete section
};

/// Port of Validation/tools/make_wing_stl.py for NACA 0012: chord 1 along x, span 4
/// along y (centred), closed sharp trailing edge, cosine spacing with `intervals`
/// chordwise intervals per surface, flat tip caps.
inline Wing naca0012_wing(int intervals, int stations) {
    const auto half_thickness = [](double x) {
        return 5.0 * 0.12 *
               (0.2969 * std::sqrt(x) - 0.1260 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x);
    };
    std::vector<std::pair<double, double>> upper, lower;
    for (int i = 1; i < intervals; ++i) {
        const double x = 0.5 * (1.0 - std::cos(aero::kPi * i / intervals));
        upper.emplace_back(x, half_thickness(x));
        lower.emplace_back(x, -half_thickness(x));
    }
    std::vector<std::pair<double, double>> loop = {{1.0, 0.0}};
    loop.insert(loop.end(), upper.rbegin(), upper.rend());
    loop.emplace_back(0.0, 0.0);
    loop.insert(loop.end(), lower.begin(), lower.end());
    const int nu = intervals - 1;
    const int count = static_cast<int>(loop.size());

    Wing wing;
    TriMesh& m = wing.mesh;
    for (int j = 0; j <= stations; ++j) {
        const double y = j == stations ? 2.0 : -2.0 + 4.0 * j / stations;
        for (const auto& [x, z] : loop) {
            m.points.insert(m.points.end(), {x, y, z});
            wing.thickness = std::max(wing.thickness, 2.0 * std::fabs(z));
        }
    }
    const auto vid = [&](int j, int k) { return static_cast<std::uint32_t>(j * count + (k % count)); };
    for (int j = 0; j < stations; ++j) {
        for (int k = 0; k < count; ++k) {
            const std::uint32_t a = vid(j, k), b = vid(j, k + 1), c = vid(j + 1, k + 1), d = vid(j + 1, k);
            m.triangles.insert(m.triangles.end(), {a, d, c, a, c, b});
            const char* tag = k <= nu ? "upper" : "lower";
            wing.tags.insert(wing.tags.end(), {tag, tag});
        }
    }
    const int le = nu + 1;
    std::vector<std::array<int, 3>> cap = {{le, le - 1, le + 1}};
    for (int i = 1; i < nu; ++i) {
        cap.push_back({le - i, le - i - 1, le + i + 1});
        cap.push_back({le - i, le + i + 1, le + i});
    }
    cap.push_back({le - nu, 0, le + nu});
    for (const auto& [j, ny, tag] : {std::tuple<int, double, const char*>{0, -1.0, "tip_ymin"},
                                     std::tuple<int, double, const char*>{stations, 1.0, "tip_ymax"}}) {
        for (const auto& local : cap) {
            std::uint32_t t[3] = {vid(j, local[0]), vid(j, local[1]), vid(j, local[2])};
            const auto at = [&](std::uint32_t v) {
                return Vec3{m.points[3 * v], m.points[3 * v + 1], m.points[3 * v + 2]};
            };
            if (aero::cross(at(t[1]) - at(t[0]), at(t[2]) - at(t[0])).y * ny < 0.0) std::swap(t[1], t[2]);
            m.triangles.insert(m.triangles.end(), {t[0], t[1], t[2]});
            wing.tags.emplace_back(tag);
        }
    }
    m.format = "test";
    return wing;
}

// -------------------------------------------------------------------- files

inline void append_le32(std::string& out, std::uint32_t value) {
    for (int k = 0; k < 4; ++k) out.push_back(static_cast<char>((value >> (8 * k)) & 0xFFu));
}

inline void append_float(std::string& out, double value) {
    const auto f = static_cast<float>(value);
    std::uint32_t bits = 0;
    std::memcpy(&bits, &f, sizeof bits);
    append_le32(out, bits);
}

inline void write_ascii_stl(const std::string& path, const TriMesh& m) {
    std::string text = "solid test\n";
    for (std::size_t t = 0; t < m.triangle_count(); ++t) {
        text += " facet normal 0 0 0\n  outer loop\n";
        for (int c = 0; c < 3; ++c) {
            const std::size_t v = m.triangles[3 * t + static_cast<std::size_t>(c)];
            text += "   vertex " + aero::format_number(m.points[3 * v]) + " " +
                    aero::format_number(m.points[3 * v + 1]) + " " + aero::format_number(m.points[3 * v + 2]) + "\n";
        }
        text += "  endloop\n endfacet\n";
    }
    text += "endsolid test\n";
    aero::write_file(path, text);
}

inline void write_binary_stl(const std::string& path, const TriMesh& m) {
    std::string bytes = "aerotrace geometry test";
    bytes.resize(80, ' ');
    append_le32(bytes, static_cast<std::uint32_t>(m.triangle_count()));
    for (std::size_t t = 0; t < m.triangle_count(); ++t) {
        for (int k = 0; k < 3; ++k) append_float(bytes, 0.0);
        for (int c = 0; c < 3; ++c) {
            const std::size_t v = m.triangles[3 * t + static_cast<std::size_t>(c)];
            for (std::size_t k = 0; k < 3; ++k) append_float(bytes, m.points[3 * v + k]);
        }
        bytes.append(2, '\0');
    }
    aero::write_file(path, bytes);
}

/// The unit cube's six faces as outward quads (0-based corner indices of cube()).
inline const std::vector<std::array<int, 4>>& cube_quads() {
    static const std::vector<std::array<int, 4>> quads = {{0, 3, 2, 1}, {4, 5, 6, 7}, {0, 1, 5, 4},
                                                          {3, 7, 6, 2}, {0, 4, 7, 3}, {1, 2, 6, 5}};
    return quads;
}

inline void write_quad_cube_obj(const std::string& path) {
    const TriMesh c = cube();
    std::string text = "# unit cube with quads\n";
    for (std::size_t v = 0; v < 8; ++v) {
        text += "v " + aero::format_number(c.points[3 * v]) + " " + aero::format_number(c.points[3 * v + 1]) + " " +
                aero::format_number(c.points[3 * v + 2]) + "\n";
    }
    for (const auto& q : cube_quads()) {
        text += "f " + std::to_string(q[0] + 1) + " " + std::to_string(q[1] + 1) + " " + std::to_string(q[2] + 1) +
                " " + std::to_string(q[3] + 1) + "\n";
    }
    aero::write_file(path, text);
}

inline void write_quad_cube_ply(const std::string& path) {
    const TriMesh c = cube();
    std::string text =
        "ply\nformat ascii 1.0\nelement vertex 8\nproperty float x\nproperty float y\nproperty float z\n"
        "element face 6\nproperty list uchar int vertex_indices\nend_header\n";
    for (std::size_t v = 0; v < 8; ++v) {
        text += aero::format_number(c.points[3 * v]) + " " + aero::format_number(c.points[3 * v + 1]) + " " +
                aero::format_number(c.points[3 * v + 2]) + "\n";
    }
    for (const auto& q : cube_quads()) {
        text += "4 " + std::to_string(q[0]) + " " + std::to_string(q[1]) + " " + std::to_string(q[2]) + " " +
                std::to_string(q[3]) + "\n";
    }
    aero::write_file(path, text);
}

/// glTF buffer of the unit cube: 8 float positions (96 bytes), then 36 uint16 indices.
inline std::string cube_buffer() {
    const TriMesh c = cube();
    std::string bytes;
    for (const double coordinate : c.points) append_float(bytes, coordinate);
    for (const std::uint32_t index : c.triangles) {
        bytes.push_back(static_cast<char>(index & 0xFFu));
        bytes.push_back(static_cast<char>(index >> 8));
    }
    return bytes;
}

inline std::string base64(const std::string& bytes) {
    static const char* alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    for (std::size_t i = 0; i < bytes.size(); i += 3) {
        std::uint32_t chunk = static_cast<std::uint32_t>(static_cast<unsigned char>(bytes[i])) << 16;
        if (i + 1 < bytes.size()) chunk |= static_cast<std::uint32_t>(static_cast<unsigned char>(bytes[i + 1])) << 8;
        if (i + 2 < bytes.size()) chunk |= static_cast<unsigned char>(bytes[i + 2]);
        out += alphabet[(chunk >> 18) & 63u];
        out += alphabet[(chunk >> 12) & 63u];
        out += i + 1 < bytes.size() ? alphabet[(chunk >> 6) & 63u] : '=';
        out += i + 2 < bytes.size() ? alphabet[chunk & 63u] : '=';
    }
    return out;
}

inline std::string cube_gltf_json(const std::string& bufferEntry, Vec3 translation) {
    return R"({"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],)"
           R"("nodes":[{"mesh":0,"translation":[)" +
           aero::format_number(translation.x) + "," + aero::format_number(translation.y) + "," +
           aero::format_number(translation.z) +
           R"(]}],"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1,"mode":4}]}],)"
           R"("buffers":[)" + bufferEntry +
           R"(],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":96,"target":34962},)"
           R"({"buffer":0,"byteOffset":96,"byteLength":72,"target":34963}],)"
           R"("accessors":[{"bufferView":0,"componentType":5126,"count":8,"type":"VEC3",)"
           R"("min":[0,0,0],"max":[1,1,1]},{"bufferView":1,"componentType":5123,"count":36,"type":"SCALAR"}]})";
}

inline void write_cube_gltf(const std::string& path, Vec3 translation) {
    const std::string buffer = cube_buffer();
    const std::string entry = R"({"byteLength":)" + std::to_string(buffer.size()) +
                              R"(,"uri":"data:application/octet-stream;base64,)" + base64(buffer) + R"("})";
    aero::write_file(path, cube_gltf_json(entry, translation));
}

inline void write_cube_glb(const std::string& path, Vec3 translation) {
    const std::string buffer = cube_buffer();
    std::string json = cube_gltf_json(R"({"byteLength":)" + std::to_string(buffer.size()) + "}", translation);
    while (json.size() % 4 != 0) json.push_back(' ');
    std::string bin = buffer;
    while (bin.size() % 4 != 0) bin.push_back('\0');
    std::string bytes = "glTF";
    append_le32(bytes, 2);
    append_le32(bytes, static_cast<std::uint32_t>(12 + 8 + json.size() + 8 + bin.size()));
    append_le32(bytes, static_cast<std::uint32_t>(json.size()));
    append_le32(bytes, 0x4E4F534Au);  // "JSON"
    bytes += json;
    append_le32(bytes, static_cast<std::uint32_t>(bin.size()));
    append_le32(bytes, 0x004E4942u);  // "BIN\0"
    bytes += bin;
    aero::write_file(path, bytes);
}

} // namespace geometry_test
