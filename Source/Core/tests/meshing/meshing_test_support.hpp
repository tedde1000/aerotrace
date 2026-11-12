#pragma once

#include <string>
#include <vector>

#include "domain/domain.hpp"
#include "model/case.hpp"

namespace meshing_test {

// The tracer wing of Validation/tracer/wing_domain.geo: chord 1 along x from 0, span 4
// centred on y = 0, NACA 0012 (0.12 thick). Areas are inputs here: planform chord x
// span, frontal 0.12 x span. Wetted area of its STL: 8.3119 m^2 (gmsh.md section 3.2).
inline const double kWing[6] = {0.0, 1.0, -2.0, 2.0, -0.06, 0.06};
constexpr double kWingPlanform = 4.0;
constexpr double kWingFrontal = 0.48;
constexpr double kWingWettedArea = 8.3119;

/// The default case with the recipe's sizes: wall 0.03, far 2.0, wake 0.12 (relative
/// to the chord, which is the auto reference length).
inline aero::Case tracer_case() {
    aero::Case value = aero::default_case();
    value.mesh.preset = aero::MeshPreset::Custom;
    value.mesh.surfaceSize = 0.03;
    value.mesh.farSize = 2.0;
    value.mesh.wake.size = 0.12;
    return value;
}

inline aero::DomainInfo wing_domain(const aero::Case& value) {
    return aero::compute_domain(kWing, kWingFrontal, kWingPlanform, value);
}

struct Failure {
    aero_status code = AERO_OK;
    std::string message;
};

template <class Body>
Failure failure_of(Body&& body) {
    try {
        body();
    } catch (const aero::Error& e) {
        return {e.code(), e.what()};
    }
    return {};
}

inline bool contains(const std::string& text, const std::string& part) {
    return text.find(part) != std::string::npos;
}

inline std::vector<std::string> lines_of(const std::string& text) {
    std::vector<std::string> lines;
    std::string::size_type start = 0;
    while (start < text.size()) {
        const std::string::size_type end = text.find('\n', start);
        if (end == std::string::npos) {
            lines.push_back(text.substr(start));
            break;
        }
        lines.push_back(text.substr(start, end - start));
        start = end + 1;
    }
    return lines;
}

/// Number of lines equal to `line`.
inline int count_line(const std::string& text, const std::string& line) {
    int count = 0;
    for (const std::string& l : lines_of(text)) count += (l == line) ? 1 : 0;
    return count;
}

/// Number of lines starting with `prefix`.
inline int count_prefix(const std::string& text, const std::string& prefix) {
    int count = 0;
    for (const std::string& l : lines_of(text)) count += (l.compare(0, prefix.size(), prefix) == 0) ? 1 : 0;
    return count;
}

} // namespace meshing_test
