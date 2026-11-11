#pragma once

#include <string>

namespace aero {

/// Whole file as bytes. Throws Error(AERO_ERR_IO) if it cannot be read.
std::string read_file(const std::string& path);

/// Writes via a temporary file in the same directory followed by a rename, so a
/// reader never sees a half-written file. Throws Error(AERO_ERR_IO).
void write_file(const std::string& path, const std::string& content);

/// Creates the directory and its parents. Throws Error(AERO_ERR_IO).
void ensure_directory(const std::string& path);

bool file_exists(const std::string& path);
bool directory_exists(const std::string& path);

/// Joins with exactly one separator.
std::string join_path(const std::string& directory, const std::string& name);

/// Absolute, lexically normalised form of a path (the file need not exist).
std::string absolute_path(const std::string& path);

/// Lower-case extension without the dot ("stl"); empty if there is none.
std::string file_extension(const std::string& path);

} // namespace aero
