#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <system_error>

#include "internal.hpp"

namespace aerotrace {
namespace fs = std::filesystem;

const char* status_name(aero_status status) {
    switch (status) {
    case AERO_OK: return "OK";
    case AERO_ERR_INVALID_ARGUMENT: return "INVALID_ARGUMENT";
    case AERO_ERR_INVALID_JSON: return "INVALID_JSON";
    case AERO_ERR_INVALID_CASE: return "INVALID_CASE";
    case AERO_ERR_IO: return "IO";
    case AERO_ERR_FORMAT: return "FORMAT";
    case AERO_ERR_UNSUPPORTED: return "UNSUPPORTED";
    case AERO_ERR_GEOMETRY: return "GEOMETRY";
    case AERO_ERR_NOT_FOUND: return "NOT_FOUND";
    case AERO_ERR_OUT_OF_MEMORY: return "OUT_OF_MEMORY";
    case AERO_ERR_INTERNAL: return "INTERNAL";
    }
    return "UNKNOWN";
}

void core_error(const std::string& function, aero_status status) {
    throw CliError(kExitFailed, "aerotrace: " + function + ": " + status_name(status) + ": " + aero_last_error());
}

void io_error(const std::string& path, const std::string& message, bool notPermitted) {
    std::string text = "aerotrace: " + path + ": IO: " + message;
    if (notPermitted) {
        text += "\naerotrace: access refused, probably by F-Secure DeepGuard (D-023): it blocks this program on the "
                "external drive and from changing files in the home folder. Use files under $TMPDIR.";
    }
    throw CliError(kExitFailed, text);
}

// ------------------------------------------------------------------ the core

json core_json(const char* function, const std::function<aero_status(char**)>& call) {
    char* text = nullptr;
    const aero_status status = call(&text);
    const std::unique_ptr<char, void (*)(char*)> owner(text, aero_string_free);
    if (status != AERO_OK) core_error(function, status); // reads aero_last_error before anything else
    if (text == nullptr) throw CliError(kExitFailed, std::string("aerotrace: ") + function + ": INTERNAL: no output.");
    return json::parse(text);
}

GeometryHandle load_geometry(const std::string& path, const std::string& optionsJson) {
    check_input(path);
    aero_geometry* geometry = nullptr;
    const aero_status status =
        aero_geometry_load(path.c_str(), optionsJson.empty() ? nullptr : optionsJson.c_str(), &geometry);
    GeometryHandle handle(geometry, aero_geometry_release);
    if (status != AERO_OK) core_error("aero_geometry_load", status);
    return handle;
}

ResultsHandle open_results(const std::string& runDir) {
    check_input(runDir);
    aero_results* results = nullptr;
    const aero_status status = aero_results_open(runDir.c_str(), &results);
    ResultsHandle handle(results, aero_results_release);
    if (status != AERO_OK) core_error("aero_results_open", status);
    return handle;
}

MeshHandle core_mesh(const char* function, const std::function<aero_status(aero_render_mesh**)>& call) {
    aero_render_mesh* mesh = nullptr;
    const aero_status status = call(&mesh);
    MeshHandle handle(mesh, aero_render_mesh_release);
    if (status != AERO_OK) core_error(function, status);
    return handle;
}

namespace {

aero_mesh_view view_of(const aero_render_mesh& mesh) {
    aero_mesh_view view{};
    const aero_status status = aero_render_mesh_get_view(&mesh, &view);
    if (status != AERO_OK) core_error("aero_render_mesh_get_view", status);
    return view;
}

aero_field_view field_of(const aero_render_mesh& mesh, int32_t index) {
    aero_field_view field{};
    const aero_status status = aero_render_mesh_get_field(&mesh, index, &field);
    if (status != AERO_OK) core_error("aero_render_mesh_get_field", status);
    return field;
}

} // namespace

json mesh_summary(const aero_render_mesh& mesh) {
    const aero_mesh_view view = view_of(mesh);
    const bool lines = view.primitive == AERO_PRIMITIVE_LINES;
    json summary = json::object();
    summary["primitive"] = lines ? "lines" : "triangles";
    summary["vertices"] = view.vertex_count;
    summary["elements"] = view.index_count / (lines ? 2u : 3u);
    json bounds = json::object();
    bounds["min"] = json::array({view.bounds[0], view.bounds[2], view.bounds[4]});
    bounds["max"] = json::array({view.bounds[1], view.bounds[3], view.bounds[5]});
    summary["bounds"] = std::move(bounds);
    json fields = json::array();
    const int32_t count = aero_render_mesh_field_count(&mesh);
    for (int32_t i = 0; i < count; ++i) {
        const aero_field_view field = field_of(mesh, i);
        json entry = json::object();
        entry["name"] = field.name;
        entry["minimum"] = field.minimum; // NaN (no finite value) is written as null
        entry["maximum"] = field.maximum;
        fields.push_back(std::move(entry));
    }
    summary["fields"] = std::move(fields);
    return summary;
}

void write_vtk(const aero_render_mesh& mesh, const std::string& path) {
    check_output(path);
    const aero_mesh_view view = view_of(mesh);
    errno = 0;
    std::ofstream file(path, std::ios::binary);
    if (!file) io_error(path, std::strerror(errno != 0 ? errno : EIO), errno == EPERM);
    file << std::setprecision(9); // enough for float
    file << "# vtk DataFile Version 3.0\nAEROTRACE render mesh\nASCII\nDATASET POLYDATA\n";
    file << "POINTS " << view.vertex_count << " float\n";
    for (uint64_t v = 0; v < view.vertex_count; ++v) {
        file << view.positions[3 * v] << ' ' << view.positions[3 * v + 1] << ' ' << view.positions[3 * v + 2] << '\n';
    }
    const bool lines = view.primitive == AERO_PRIMITIVE_LINES;
    const uint64_t corners = lines ? 2 : 3;
    const uint64_t elements = view.index_count / corners;
    file << (lines ? "LINES " : "POLYGONS ") << elements << ' ' << elements * (corners + 1) << '\n';
    for (uint64_t e = 0; e < elements; ++e) {
        file << corners;
        for (uint64_t k = 0; k < corners; ++k) file << ' ' << view.indices[e * corners + k];
        file << '\n';
    }
    const int32_t count = aero_render_mesh_field_count(&mesh);
    if (count > 0 && view.vertex_count > 0) file << "POINT_DATA " << view.vertex_count << '\n';
    for (int32_t i = 0; i < count && view.vertex_count > 0; ++i) {
        const aero_field_view field = field_of(mesh, i);
        file << "SCALARS " << field.name << " float 1\nLOOKUP_TABLE default\n";
        for (uint64_t v = 0; v < field.count; ++v) {
            if (std::isfinite(field.values[v])) {
                file << field.values[v] << '\n';
            } else {
                file << "nan\n";
            }
        }
    }
    file.flush();
    if (!file) io_error(path, "writing the file failed", false);
}

// ------------------------------------------------------------------ files and output

namespace {

bool refused(const std::error_code& error) { return error == std::errc::operation_not_permitted; }

void check_directory(const fs::path& directory) {
    std::error_code error;
    const fs::directory_iterator first(directory, error);
    if (refused(error)) io_error(directory.string(), "Operation not permitted", true);
}

} // namespace

void check_input(const std::string& path) {
    std::error_code error;
    const fs::file_status status = fs::status(path, error);
    if (refused(error)) io_error(path, "Operation not permitted", true);
    if (error || !fs::exists(status)) return; // the core names what is missing
    if (fs::is_directory(status)) {
        check_directory(path);
        return;
    }
    errno = 0;
    std::FILE* file = std::fopen(path.c_str(), "rb");
    if (file == nullptr) {
        if (errno == EPERM) io_error(path, "Operation not permitted", true);
        return;
    }
    std::fclose(file);
}

void check_output(const std::string& path) {
    fs::path directory(path);
    std::error_code error;
    while (!directory.empty() && !fs::is_directory(directory, error)) {
        const fs::path parent = directory.parent_path();
        if (parent == directory) break;
        directory = parent;
    }
    check_directory(directory.empty() ? fs::path(".") : directory);
}

std::string read_text(const std::string& path) {
    check_input(path);
    std::error_code error;
    if (fs::is_directory(path, error)) io_error(path, "is a directory, not a file", false);
    errno = 0;
    std::ifstream file(path, std::ios::binary);
    if (!file) io_error(path, std::strerror(errno != 0 ? errno : ENOENT), errno == EPERM);
    std::ostringstream text;
    text << file.rdbuf();
    if (file.bad()) io_error(path, "reading the file failed", false);
    return text.str();
}

std::string join_path(const std::string& directory, const std::string& name) {
    return (fs::path(directory) / name).string();
}

std::string absolute_path(const std::string& path) {
    std::error_code error;
    const fs::path absolute = fs::absolute(path, error);
    return error ? path : absolute.lexically_normal().string();
}

void print_json(std::ostream& out, const json& value) {
    out << value.dump(2, ' ', false, json::error_handler_t::replace) << '\n';
}

} // namespace aerotrace
