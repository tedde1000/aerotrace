#include "solver/forces.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <string_view>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "solver/history.hpp"
#include "solver/run.hpp"
#include "solver/solver_log.hpp"
#include "solver/su2_config.hpp"

namespace aero {
namespace {

const char* const kBreakdownNames[] = {"CL", "CD", "CSF", "CL/CD", "CMx", "CMy", "CMz", "CFx", "CFy", "CFz"};

struct CoefficientKey {
    const char* json;       ///< key in the returned JSON
    const char* breakdown;  ///< name in forces_breakdown.dat
    const char* history;    ///< AeroCore name of the history column
};
const CoefficientKey kCoefficients[] = {
    {"cl", "CL", "cl"},    {"cd", "CD", "cd"},    {"csf", "CSF", "csf"},
    {"cmx", "CMx", "cmx"}, {"cmy", "CMy", "cmy"}, {"cmz", "CMz", "cmz"},
    {"cfx", "CFx", "cfx"}, {"cfy", "CFy", "cfy"}, {"cfz", "CFz", "cfz"},
};

bool is_breakdown_name(const std::string& name) {
    for (const char* wanted : kBreakdownNames) {
        if (name == wanted) return true;
    }
    return false;
}

/// "Total CL:" and "Total CL    (   99%):" both name CL. The segment starts with
/// "Total " (the caller checked the line), so it is at least 6 characters long.
std::string total_name(std::string_view segment) {
    std::string_view rest = trim(segment.size() > 6 ? segment.substr(6) : std::string_view());
    std::size_t end = 0;
    while (end < rest.size() && rest[end] != ':' && rest[end] != '(' && rest[end] != ' ' && rest[end] != '\t') ++end;
    return std::string(rest.substr(0, end));
}

/// The number after the last ':' of a segment such as "Pressure (   99%):    0.389545".
bool value_after_colon(std::string_view segment, double& out) {
    const std::size_t colon = segment.rfind(':');
    return colon != std::string_view::npos && parse_double(std::string(segment.substr(colon + 1)), out);
}

/// Parts of one "Total ..." line; false if the line does not have the expected form.
bool parse_parts(const std::vector<std::string>& segments, CoefficientBreakdown& parts) {
    if (segments.size() != 4 || !value_after_colon(segments[0], parts.total)) return false;
    bool pressure = false, friction = false, momentum = false;
    for (std::size_t i = 1; i < segments.size(); ++i) {
        const std::string_view segment = trim(segments[i]);
        double value = 0.0;
        if (!value_after_colon(segment, value)) return false;
        if (starts_with(segment, "Pressure")) {
            parts.pressure = value;
            pressure = true;
        } else if (starts_with(segment, "Friction")) {
            parts.friction = value;
            friction = true;
        } else if (starts_with(segment, "Momentum")) {
            parts.momentum = value;
            momentum = true;
        }
    }
    return pressure && friction && momentum;
}

json number_or_null(double value) {
    if (std::isfinite(value)) return value;
    return nullptr;
}

json parts_json(const CoefficientBreakdown& parts) {
    json result = json::object();
    result["total"] = number_or_null(parts.total);
    result["pressure"] = number_or_null(parts.pressure);
    result["friction"] = number_or_null(parts.friction);
    result["momentum"] = number_or_null(parts.momentum);
    return result;
}

json total_only_json(double total) {
    json result = json::object();
    result["total"] = number_or_null(total);
    result["pressure"] = nullptr;
    result["friction"] = nullptr;
    result["momentum"] = nullptr;
    return result;
}

double last_value(const History& history, const char* column) {
    const HistoryColumn* found = history.find(column);
    if (found == nullptr) {
        fail(AERO_ERR_FORMAT, std::string("history.csv has no ") + column +
                                  " column, so the forces cannot be read from it.");
    }
    return found->values.back();
}

json reference_json(const Case& value, const FlowState& flow) {
    json result = json::object();
    result["area"] = value.reference.area;
    result["length"] = value.reference.length;
    result["momentOrigin"] = vec3_to_json(value.reference.momentOrigin);
    result["dynamicPressure"] = flow.dynamicPressure;
    return result;
}

void add_physics_notes(const Case& value, const FlowState& flow, json& notes) {
    if (!is_viscous(value.solver.physics)) {
        notes.push_back("Inviscid (Euler) flow has no viscous stresses: friction is zero by construction and all "
                        "forces are pressure forces. Pressure drag on coarse meshes is unreliable and can even have "
                        "the wrong sign.");
    }
    const double su2Sideslip = su2_incompressible_sideslip_deg(flow);
    if (std::fabs(su2Sideslip - value.flow.betaDeg) > 1e-6) {
        notes.push_back("SU2 used a sideslip angle of " + format_fixed(su2Sideslip, 4) +
                        " deg for its drag and side-force axes, not the case's " + format_number(value.flow.betaDeg) +
                        " deg: for incompressible runs it derives the angle from the inflow velocity as atan(Vy/Vx). "
                        "CD and CSF are therefore projected on axes that differ from the case's wind axes by that "
                        "difference; lift is not affected.");
    }
}

/// The case the run was prepared with (case.snapshot.json), if prepare_run wrote one.
std::optional<Case> prepared_case(const std::string& runDir) {
    const std::string path = join_path(runDir, su2_files::kCaseSnapshot);
    if (!file_exists(path)) return std::nullopt;
    return parse_case(read_file(path).c_str());
}

bool differs(double a, double b) { return std::fabs(a - b) > 1e-9 * std::max({1.0, std::fabs(a), std::fabs(b)}); }

/// Whether two cases give the same dimensional forces from the same coefficients.
bool same_scaling(const Case& a, const Case& b) {
    const Vec3& oa = a.reference.momentOrigin;
    const Vec3& ob = b.reference.momentOrigin;
    return !differs(flow_state(a).dynamicPressure, flow_state(b).dynamicPressure) &&
           !differs(a.reference.area, b.reference.area) && !differs(a.reference.length, b.reference.length) &&
           !differs(oa.x, ob.x) && !differs(oa.y, ob.y) && !differs(oa.z, ob.z);
}

} // namespace

std::map<std::string, CoefficientBreakdown> parse_forces_breakdown(const std::string& text) {
    std::map<std::string, CoefficientBreakdown> result;
    std::size_t lineNumber = 0;
    for (const std::string& line : split(text, '\n')) {
        ++lineNumber;
        const std::string_view trimmed = trim(line);
        if (!starts_with(trimmed, "Total ")) continue;
        const std::vector<std::string> segments = split(trimmed, '|');
        const std::string name = total_name(segments[0]);
        if (!is_breakdown_name(name) || result.count(name) != 0) continue;
        CoefficientBreakdown parts;
        if (!parse_parts(segments, parts)) {
            fail(AERO_ERR_FORMAT, "forces_breakdown.dat line " + std::to_string(lineNumber) +
                                      " does not have the form \"Total " + name +
                                      ": <value> | Pressure (..%): <value> | Friction (..%): <value> | "
                                      "Momentum (..%): <value>\".");
        }
        result[name] = parts;
    }
    for (const char* name : kBreakdownNames) {
        if (result.count(name) == 0) {
            fail(AERO_ERR_FORMAT, std::string("forces_breakdown.dat has no total for ") + name +
                                      "; the file is incomplete or was not written by SU2.");
        }
    }
    return result;
}

json run_forces(const Case& caller, const std::string& runDir) {
    require_run_directory(runDir);
    json notes = json::array();
    // SU2 normalised the coefficients with the values written at preparation time.
    const std::optional<Case> prepared = prepared_case(runDir);
    const Case& value = prepared ? *prepared : caller;
    if (prepared && !same_scaling(*prepared, caller)) {
        notes.push_back("The case passed in differs from the one this run was prepared with (case.snapshot.json): "
                        "the forces use the run's own dynamic pressure and reference values.");
    }
    const FlowState flow = flow_state(value);
    json coefficients = json::object();
    double cl = 0.0, cd = 0.0, csf = 0.0, liftToDrag = 0.0;
    std::string source;

    // SU2 rewrites forces_breakdown.dat only with the volume output (every outputEvery
    // iterations) and at the end, so before "Exit Success" it may describe an older
    // iteration; history.csv has every iteration.
    const std::string breakdownPath = join_path(runDir, su2_files::kForces);
    const bool breakdownExists = file_exists(breakdownPath);
    if (breakdownExists && read_solver_log(runDir).finished) {
        const auto parts = parse_forces_breakdown(read_file(breakdownPath));
        for (const CoefficientKey& key : kCoefficients) coefficients[key.json] = parts_json(parts.at(key.breakdown));
        cl = parts.at("CL").total;
        cd = parts.at("CD").total;
        csf = parts.at("CSF").total;
        liftToDrag = parts.at("CL/CD").total;
        source = "solver";
    } else {
        const History history = read_history(runDir);
        if (history.rows == 0) {
            fail(AERO_ERR_IO, "No forces are available yet: the run directory " + runDir +
                                  " has neither forces_breakdown.dat nor any complete row in history.csv.");
        }
        for (const CoefficientKey& key : kCoefficients) {
            coefficients[key.json] = total_only_json(last_value(history, key.history));
        }
        cl = last_value(history, "cl");
        cd = last_value(history, "cd");
        csf = last_value(history, "csf");
        liftToDrag = last_value(history, "liftToDrag");
        source = "history";
        const std::string reason =
            breakdownExists ? "The run has not finished, and SU2 rewrites forces_breakdown.dat only every " +
                                  std::to_string(value.solver.outputEvery) + " iterations"
                            : "SU2 has not written forces_breakdown.dat";
        notes.push_back(reason + ", so these are the coefficients of the last row of history.csv (" +
                        std::to_string(history.rows) +
                        " iterations) and their pressure, friction and momentum parts are not available.");
    }
    add_physics_notes(value, flow, notes);

    const double scale = flow.dynamicPressure * value.reference.area;
    json forces = json::object();
    forces["lift"] = number_or_null(cl * scale);
    forces["drag"] = number_or_null(cd * scale);
    forces["side"] = number_or_null(csf * scale);

    json result = json::object();
    result["coefficients"] = std::move(coefficients);
    result["forces"] = std::move(forces);
    result["liftToDrag"] = number_or_null(liftToDrag);
    result["reference"] = reference_json(value, flow);
    result["source"] = source;
    result["notes"] = std::move(notes);
    return result;
}

} // namespace aero
