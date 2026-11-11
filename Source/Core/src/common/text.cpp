#include "common/text.hpp"

#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>

#if defined(_WIN32)
#  include <locale.h>
#elif defined(__APPLE__)
#  include <xlocale.h>
#else
#  include <locale.h>
#endif

#include "common/error.hpp"

namespace aero {

namespace {

// strtod in the "C" locale regardless of what the host process did with setlocale().
double strtod_c(const char* text, char** end) {
#if defined(_WIN32)
    static const _locale_t c_locale = _create_locale(LC_ALL, "C");
    return _strtod_l(text, end, c_locale);
#elif defined(__APPLE__)
    return strtod_l(text, end, LC_C_LOCALE);
#else
    static const locale_t c_locale = newlocale(LC_ALL_MASK, "C", static_cast<locale_t>(0));
    return strtod_l(text, end, c_locale);
#endif
}

bool is_space(char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v'; }

} // namespace

std::string format_number(double value) {
    if (!std::isfinite(value)) fail(AERO_ERR_INTERNAL, "attempt to write a non-finite number");
    char buffer[64];
    const auto result = std::to_chars(buffer, buffer + sizeof(buffer), value);
    return std::string(buffer, result.ptr);
}

std::string format_fixed(double value, int decimals) {
    if (!std::isfinite(value)) fail(AERO_ERR_INTERNAL, "attempt to write a non-finite number");
    char buffer[128];
    const auto result =
        std::to_chars(buffer, buffer + sizeof(buffer), value, std::chars_format::fixed, decimals);
    return std::string(buffer, result.ptr);
}

bool parse_double(const std::string& text, double& out) {
    const char* begin = text.c_str();
    while (is_space(*begin)) ++begin;
    if (*begin == '\0') return false;
    char* end = nullptr;
    const double value = strtod_c(begin, &end);
    if (end == begin) return false;
    while (is_space(*end)) ++end;
    if (*end != '\0') return false;
    out = value;
    return true;
}

bool parse_double_advance(const char*& cursor, double& out) {
    char* end = nullptr;
    const double value = strtod_c(cursor, &end);
    if (end == cursor) return false;
    cursor = end;
    out = value;
    return true;
}

std::string_view trim(std::string_view text) {
    std::size_t begin = 0;
    std::size_t end = text.size();
    while (begin < end && is_space(text[begin])) ++begin;
    while (end > begin && is_space(text[end - 1])) --end;
    return text.substr(begin, end - begin);
}

std::vector<std::string> split(std::string_view text, char separator) {
    std::vector<std::string> parts;
    std::size_t start = 0;
    while (true) {
        const std::size_t position = text.find(separator, start);
        if (position == std::string_view::npos) {
            parts.emplace_back(text.substr(start));
            break;
        }
        parts.emplace_back(text.substr(start, position - start));
        start = position + 1;
    }
    return parts;
}

bool starts_with(std::string_view text, std::string_view prefix) {
    return text.size() >= prefix.size() && text.compare(0, prefix.size(), prefix) == 0;
}

bool ends_with(std::string_view text, std::string_view suffix) {
    return text.size() >= suffix.size() &&
           text.compare(text.size() - suffix.size(), suffix.size(), suffix) == 0;
}

std::string to_lower(std::string_view text) {
    std::string result(text);
    for (char& c : result) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return result;
}

} // namespace aero
