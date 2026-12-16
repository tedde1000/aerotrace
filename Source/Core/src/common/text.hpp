#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace aero {

/// Shortest text that round-trips the value, independent of the process locale
/// (always '.' as decimal separator). Throws for NaN / infinity: engine input
/// files must never contain them.
std::string format_number(double value);

/// Fixed number of decimals, locale independent.
std::string format_fixed(double value, int decimals);

/// Locale-independent parse of a complete numeric token (leading/trailing
/// whitespace allowed). Returns false if the text is not a number.
bool parse_double(const std::string& text, double& out);

/// Fast locale-independent parse advancing a cursor; for bulk numeric files.
/// Returns false (cursor unchanged) when no number starts at `cursor`.
bool parse_double_advance(const char*& cursor, double& out);

std::string_view trim(std::string_view text);
std::vector<std::string> split(std::string_view text, char separator);
bool starts_with(std::string_view text, std::string_view prefix);
bool ends_with(std::string_view text, std::string_view suffix);
std::string to_lower(std::string_view text);

} // namespace aero
