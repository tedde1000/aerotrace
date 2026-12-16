#include "common/files.hpp"

#include <filesystem>
#include <fstream>
#include <sstream>
#include <system_error>

#include "common/error.hpp"
#include "common/text.hpp"

namespace aero {

namespace fs = std::filesystem;

std::string read_file(const std::string& path) {
    std::ifstream stream(fs::u8path(path), std::ios::binary);
    if (!stream) fail(AERO_ERR_IO, "cannot open file for reading: " + path);
    std::ostringstream buffer;
    buffer << stream.rdbuf();
    if (stream.bad()) fail(AERO_ERR_IO, "error while reading file: " + path);
    return buffer.str();
}

void write_file(const std::string& path, const std::string& content) {
    const fs::path target = fs::u8path(path);
    fs::path temporary = target;
    temporary += ".tmp-aero";
    {
        std::ofstream stream(temporary, std::ios::binary | std::ios::trunc);
        if (!stream) fail(AERO_ERR_IO, "cannot open file for writing: " + path);
        stream.write(content.data(), static_cast<std::streamsize>(content.size()));
        stream.flush();
        if (!stream) fail(AERO_ERR_IO, "error while writing file: " + path);
    }
    std::error_code error;
    fs::rename(temporary, target, error);
    if (error) {
        std::error_code ignored;
        fs::remove(temporary, ignored);
        fail(AERO_ERR_IO, "cannot replace file " + path + ": " + error.message());
    }
}

void ensure_directory(const std::string& path) {
    std::error_code error;
    fs::create_directories(fs::u8path(path), error);
    if (error) fail(AERO_ERR_IO, "cannot create directory " + path + ": " + error.message());
    if (!fs::is_directory(fs::u8path(path), error)) {
        fail(AERO_ERR_IO, "not a directory: " + path);
    }
}

bool file_exists(const std::string& path) {
    std::error_code error;
    return fs::is_regular_file(fs::u8path(path), error);
}

bool directory_exists(const std::string& path) {
    std::error_code error;
    return fs::is_directory(fs::u8path(path), error);
}

std::string join_path(const std::string& directory, const std::string& name) {
    return (fs::u8path(directory) / fs::u8path(name)).u8string();
}

std::string absolute_path(const std::string& path) {
    std::error_code error;
    const fs::path absolute = fs::absolute(fs::u8path(path), error);
    if (error) fail(AERO_ERR_IO, "cannot resolve path " + path + ": " + error.message());
    return absolute.lexically_normal().u8string();
}

std::string file_extension(const std::string& path) {
    std::string extension = fs::u8path(path).extension().u8string();
    if (!extension.empty() && extension.front() == '.') extension.erase(0, 1);
    return to_lower(extension);
}

} // namespace aero
