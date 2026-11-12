#include "meshing/gmsh_output.hpp"

#include <charconv>
#include <cstdint>
#include <limits>
#include <string>
#include <string_view>
#include <system_error>

#include "common/text.hpp"

namespace aero {
namespace {

constexpr std::size_t kMessageLimit = 2000;

/// Outside text made safe for JSON (as in the volmesh report): invalid UTF-8 bytes and
/// control characters other than tab become '?'. Longer text is cut at a character
/// boundary and ends in "...".
std::string clean_message(std::string_view text) {
    std::string out;
    out.reserve(text.size() < kMessageLimit ? text.size() : kMessageLimit + 3);
    std::size_t i = 0;
    while (i < text.size()) {
        const auto lead = static_cast<unsigned char>(text[i]);
        const std::size_t length = lead < 0x80             ? 1
                                   : (lead >> 5) == 0x6    ? 2
                                   : (lead >> 4) == 0xe    ? 3
                                   : (lead >> 3) == 0x1e   ? 4
                                                           : 0;
        bool valid = length > 0 && i + length <= text.size();
        for (std::size_t k = 1; valid && k < length; ++k) {
            valid = (static_cast<unsigned char>(text[i + k]) >> 6) == 0x2;
        }
        if (valid && length > 1) {
            const auto second = static_cast<unsigned char>(text[i + 1]);
            // Overlong forms, UTF-16 surrogates and code points above U+10FFFF.
            if ((length == 2 && lead < 0xc2) || (lead == 0xe0 && second < 0xa0) || (lead == 0xed && second >= 0xa0) ||
                (lead == 0xf0 && second < 0x90) || (lead == 0xf4 && second >= 0x90) || lead > 0xf4) {
                valid = false;
            }
        }
        if (valid && length == 1 && ((lead < 0x20 && lead != '\t') || lead == 0x7f)) valid = false;
        const std::size_t step = valid ? length : 1;
        if (out.size() + step > kMessageLimit) {
            out += "...";
            break;
        }
        if (valid) {
            out.append(text.substr(i, length));
        } else {
            out += '?';
        }
        i += step;
    }
    return out;
}

bool take_prefix(std::string_view& text, std::string_view prefix) {
    if (!starts_with(text, prefix)) return false;
    text.remove_prefix(prefix.size());
    return true;
}

bool take_whole_number(std::string_view& text, std::uint64_t& value) {
    std::size_t digits = 0;
    while (digits < text.size() && text[digits] >= '0' && text[digits] <= '9') ++digits;
    if (digits == 0) return false;
    const auto result = std::from_chars(text.data(), text.data() + digits, value);
    if (result.ec != std::errc()) value = std::numeric_limits<std::uint64_t>::max();
    text.remove_prefix(digits);
    return true;
}

/// Gmsh's surface classification line, matched as the volmesh report matches it:
/// "Model has <N> non manifold mesh edges and <M> boundary mesh edges".
bool parse_model_edges(std::string_view line, std::uint64_t& nonManifold, std::uint64_t& open) {
    const std::size_t at = line.find("Model has ");
    if (at == std::string_view::npos) return false;
    std::string_view rest = line.substr(at + 10);
    return take_whole_number(rest, nonManifold) && take_prefix(rest, " non manifold mesh edges and ") &&
           take_whole_number(rest, open) && take_prefix(rest, " boundary mesh edges");
}

/// The text after a level word ("Info", "Warning", "Error"), the spaces Gmsh pads it
/// with and the colon; the whole line when there is no such colon.
std::string_view after_level(std::string_view line, std::string_view word) {
    std::string_view rest = line.substr(word.size());
    std::size_t i = 0;
    while (i < rest.size() && rest[i] == ' ') ++i;
    if (i < rest.size() && rest[i] == ':') return trim(rest.substr(i + 1));
    return line;
}

json event(const char* kind, std::string_view message, double fraction) {
    json item = json::object();
    item["kind"] = kind;
    item["message"] = clean_message(message);
    item["fraction"] = fraction >= 0.0 ? json(fraction) : json(nullptr);
    return item;
}

struct Stage {
    std::string_view text;
    bool wholeLine;  ///< the content must be exactly `text`; otherwise it must start with it
    double fraction;
};

constexpr Stage kStages[] = {
    {"Meshing 1D...", true, 0.1},  {"Done meshing 1D", false, 0.3}, {"Meshing 2D...", true, 0.3},
    {"Done meshing 2D", false, 0.6}, {"Meshing 3D...", true, 0.6},  {"Done meshing 3D", false, 0.9},
};

} // namespace

json parse_gmsh_output(const std::string& text) {
    json events = json::array();
    std::string_view rest(text);
    while (!rest.empty()) {
        const std::size_t newline = rest.find('\n');
        const std::string_view line = trim(rest.substr(0, newline));
        rest = newline == std::string_view::npos ? std::string_view() : rest.substr(newline + 1);
        if (line.empty()) continue;

        if (starts_with(line, "Error")) {
            events.push_back(event("error", after_level(line, "Error"), -1.0));
            continue;
        }
        if (starts_with(line, "Warning")) {
            events.push_back(event("warning", after_level(line, "Warning"), -1.0));
            continue;
        }
        const bool info = starts_with(line, "Info");
        const std::string_view content = info ? after_level(line, "Info") : line;
        std::uint64_t nonManifold = 0;
        std::uint64_t open = 0;
        if (parse_model_edges(line, nonManifold, open)) {
            if (nonManifold > 0 || open > 0) {
                events.push_back(event("error",
                                       std::string(content) +
                                           ": the surface is not closed and manifold, so the volume mesh would be wrong.",
                                       -1.0));
            } else {
                events.push_back(event("info", content, -1.0));
            }
            continue;
        }
        if (!info) continue;
        for (const Stage& stage : kStages) {
            if (stage.wholeLine ? content == stage.text : starts_with(content, stage.text)) {
                events.push_back(event("progress", content, stage.fraction));
                break;
            }
        }
    }
    json out = json::object();
    out["events"] = std::move(events);
    return out;
}

} // namespace aero
