#pragma once

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <initializer_list>
#include <map>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "../test_support.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "model/case.hpp"

// Helpers shared by the solver tests. Inputs come from tests/data/solver/ (the real
// tiny SU2 8.6.0 run in tiny/ and the tracer configurations); outputs go under
// test_tmp_dir().
namespace solver_test {

namespace fs = std::filesystem;

/// The tracer-bullet case of Validation/tracer/wing_inc_euler.cfg: 30 m/s, alpha 5 deg,
/// sea level, reference length 1 m, area 4 m^2, moment origin at the quarter chord.
inline aero::Case tracer_case() {
    aero::Case value = aero::default_case();
    value.name = "Tracer wing";
    value.flow.speed = 30.0;
    value.flow.alphaDeg = 5.0;
    value.flow.betaDeg = 0.0;
    value.reference.mode = aero::ReferenceMode::Manual;
    value.reference.length = 1.0;
    value.reference.area = 4.0;
    value.reference.momentOrigin = {0.25, 0.0, 0.0};
    return value;
}

inline std::string data_path(const std::string& relative) { return aero::join_path(test_data_dir(), relative); }

/// A new, empty directory under test_tmp_dir().
inline std::string fresh_dir(const std::string& name) {
    const fs::path path = fs::u8path(aero::join_path(test_tmp_dir(), name));
    fs::remove_all(path);
    fs::create_directories(path);
    return path.u8string();
}

/// Copies files of the real tiny run (tests/data/solver/tiny) into `runDir`.
inline void copy_tiny_run(const std::string& runDir, std::initializer_list<const char*> names) {
    for (const char* name : names) {
        fs::copy_file(fs::u8path(data_path(std::string("solver/tiny/") + name)),
                      fs::u8path(aero::join_path(runDir, name)), fs::copy_options::overwrite_existing);
    }
}

/// "NAME= value" lines of an SU2 configuration in file order; comments skipped.
inline std::vector<std::pair<std::string, std::string>> option_lines(const std::string& text) {
    std::vector<std::pair<std::string, std::string>> options;
    for (const std::string& raw : aero::split(text, '\n')) {
        const std::string_view line = aero::trim(raw);
        if (line.empty() || line.front() == '%') continue;
        const std::size_t equals = line.find('=');
        if (equals == std::string_view::npos) throw std::runtime_error("not an option line: " + raw);
        options.emplace_back(std::string(aero::trim(line.substr(0, equals))),
                             std::string(aero::trim(line.substr(equals + 1))));
    }
    return options;
}

inline std::map<std::string, std::string> options_of(const std::string& text) {
    std::map<std::string, std::string> options;
    for (auto& [name, value] : option_lines(text)) options[name] = value;
    return options;
}

/// "( 0.5, 1.2, 5, 200 )" -> {"0.5", "1.2", "5", "200"}; "INC_EULER" -> {"INC_EULER"}.
inline std::vector<std::string> value_tokens(const std::string& value) {
    std::string_view inner = aero::trim(value);
    if (!inner.empty() && inner.front() == '(') inner.remove_prefix(1);
    if (!inner.empty() && inner.back() == ')') inner.remove_suffix(1);
    std::vector<std::string> tokens;
    for (const std::string& token : aero::split(inner, ',')) {
        const std::string_view trimmed = aero::trim(token);
        if (!trimmed.empty()) tokens.emplace_back(trimmed);
    }
    return tokens;
}

/// Same option value: numbers equal to a relative 1e-6, words exactly.
inline bool same_value(const std::string& a, const std::string& b) {
    const std::vector<std::string> left = value_tokens(a);
    const std::vector<std::string> right = value_tokens(b);
    if (left.size() != right.size()) return false;
    for (std::size_t i = 0; i < left.size(); ++i) {
        double x = 0.0, y = 0.0;
        if (aero::parse_double(left[i], x) && aero::parse_double(right[i], y)) {
            if (std::fabs(x - y) > 1e-6 * std::max(std::fabs(x), std::fabs(y))) return false;
        } else if (left[i] != right[i]) {
            return false;
        }
    }
    return true;
}

inline double number(const std::string& text) {
    double value = 0.0;
    if (!aero::parse_double(text, value)) throw std::runtime_error("not a number: " + text);
    return value;
}

} // namespace solver_test
