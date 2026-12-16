#include "volmesh/mesh_report.hpp"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <limits>
#include <string_view>
#include <vector>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "model/case.hpp"
#include "volmesh/quality.hpp"

namespace aero {

namespace {

// Verdict rules.
//   unusable:   no cells; an inverted cell; a face shared by more than two cells; a
//               marker face that is not on the boundary; a boundary face in no marker;
//               no "wall" or no "farfield" marker; a wall volume more than 10 % away
//               from the volume of the surface given to the mesher, or more than 2 %
//               when the mesher kept that surface's triangles (plan.remeshSurface
//               false): smaller is the signature of a leaky surface (the mesher fills
//               the inside of the body) or of a missing part, larger of a wall that is
//               not that surface; a log line starting with "Error"; a "Model has N non
//               manifold mesh edges and M boundary mesh edges" log line with N or M
//               above zero.
//   poor:       worst cell below 0.02, or more than 0.5 % of the cells below 0.1; a
//               remeshed wall volume more than 2 % and at most 10 % away (D-037: a
//               correct but coarse wall gives -2.49 % on the tiny wing, the presets -0.2
//               to -0.4 %; a part of the body missing from the mesh would look the same
//               and leaves no other trace, so it is shown, not passed).
//   acceptable: any cell below 0.1.
//   good:       otherwise.
constexpr double kPoorThreshold = 0.1;
constexpr double kPoorMinimum = 0.02;
constexpr double kPoorFractionLimit = 0.005;
constexpr double kWallVolumeWarning = 0.02;  ///< |relative difference| above it: poor, or unusable for kept triangles
constexpr double kWallVolumeLimit = 0.10;    ///< above it, or not a number: unusable (D-037)
constexpr int kHistogramBins = 20;

constexpr const char* kMeshFile = "mesh.su2";
constexpr const char* kInputsFile = "mesh-inputs.json";
constexpr const char* kLogFile = "gmsh.log";
constexpr const char* kWallMarker = "wall";
constexpr const char* kFarfieldMarker = "farfield";

enum class Verdict { Good = 0, Acceptable = 1, Poor = 2, Unusable = 3 };

const char* verdict_name(Verdict verdict) {
    switch (verdict) {
        case Verdict::Good: return "good";
        case Verdict::Acceptable: return "acceptable";
        case Verdict::Poor: return "poor";
        case Verdict::Unusable: return "unusable";
    }
    return "unusable";
}

/// Locale-independent text with a few significant digits, for messages.
std::string significant(double value, int digits) {
    if (!std::isfinite(value)) return "not a number";
    char buffer[64];
    const auto result =
        std::to_chars(buffer, buffer + sizeof(buffer), value, std::chars_format::general, digits);
    return std::string(buffer, result.ptr);
}

std::string counted(std::size_t count, const char* singular, const char* plural) {
    return std::to_string(count) + " " + (count == 1 ? singular : plural);
}

std::string percent_of(std::size_t part, std::size_t whole) {
    return significant(100.0 * static_cast<double>(part) / static_cast<double>(whole), 3) + " %";
}

/// A relative wall-volume difference in percent: 3 significant digits, or as many more as it
/// takes not to print a limit the difference is not at (-2.0004 %, not -2 %, which would read
/// as within the 2 % limit).
std::string wall_percent(double difference) {
    const double percent = 100.0 * difference;
    for (int digits = 3; digits < 17; ++digits) {
        const std::string size = significant(std::abs(percent), digits);
        const bool looksLikeWarning = size == significant(100.0 * kWallVolumeWarning, digits) &&
                                      std::abs(difference) != kWallVolumeWarning;
        const bool looksLikeLimit = size == significant(100.0 * kWallVolumeLimit, digits) &&
                                    std::abs(difference) != kWallVolumeLimit;
        if (!looksLikeWarning && !looksLikeLimit) return significant(percent, digits);
    }
    return significant(percent, 17);
}

/// Outside text (log lines, paths, parser messages) made safe for JSON: invalid
/// UTF-8 bytes and control characters other than tab become '?'.
std::string clean_text(std::string_view text) {
    std::string out;
    out.reserve(text.size());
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
        if (!valid) {
            out += '?';
            ++i;
            continue;
        }
        out.append(text.substr(i, length));
        i += length;
    }
    return out;
}

std::string quoted_line(std::string_view line) {
    constexpr std::size_t kLimit = 200;
    if (line.size() > kLimit) return "\"" + std::string(line.substr(0, kLimit)) + "...\"";
    return "\"" + std::string(line) + "\"";
}

/// Issues in the order they are found, and the verdict they imply.
class Findings {
public:
    void add(Verdict level, Severity severity, const char* code, const char* path, std::string message) {
        verdict_ = std::max(verdict_, level);
        issues_.push_back({severity, code, path, clean_text(message)});
    }
    void unusable(const char* code, const char* path, std::string message) {
        add(Verdict::Unusable, Severity::Error, code, path, std::move(message));
    }
    /// A check that could not run; it does not change the verdict.
    void skipped(Severity severity, const char* code, const char* path, std::string message) {
        add(Verdict::Good, severity, code, path, std::move(message));
    }

    Verdict verdict() const { return verdict_; }

    /// Errors first, then warnings, then notes, each in the order found.
    json issues_json() const {
        std::vector<Issue> sorted = issues_;
        std::stable_sort(sorted.begin(), sorted.end(), [](const Issue& a, const Issue& b) {
            return static_cast<int>(a.severity) < static_cast<int>(b.severity);
        });
        json list = json::array();
        for (const Issue& issue : sorted) list.push_back(issue_to_json(issue));
        return list;
    }

private:
    Verdict verdict_ = Verdict::Good;
    std::vector<Issue> issues_;
};

// ------------------------------------------------------------------- counts

json cell_types_json(const Su2Mesh& mesh) {
    constexpr std::uint8_t kOrder[] = {kVtkTriangle, kVtkQuadrilateral, kVtkTetrahedron,
                                       kVtkHexahedron, kVtkPrism, kVtkPyramid};
    std::size_t counts[256] = {};
    for (const std::uint8_t type : mesh.cells.types) ++counts[type];
    json types = json::object();
    for (const std::uint8_t type : kOrder) {
        if (counts[type] > 0) types[element_type_name(type)] = counts[type];
    }
    return types;
}

json markers_json(const Su2Mesh& mesh) {
    json markers = json::array();
    for (const Su2Marker& marker : mesh.markers) {
        json entry = json::object();
        entry["name"] = marker.name;
        entry["faces"] = marker.faces.size();
        markers.push_back(entry);
    }
    return markers;
}

// ------------------------------------------------------------------ quality

struct QualitySummary {
    json value;
    std::size_t poorCells = 0;
    double minimum = 0.0;  ///< meaningful when there are cells
};

/// Nearest-rank percentile: the smallest value with at least `percent` % of the
/// values at or below it.
double percentile(std::vector<double> values, std::size_t percent) {
    const std::size_t rank = std::max<std::size_t>(1, (values.size() * percent + 99) / 100);
    std::nth_element(values.begin(), values.begin() + static_cast<std::ptrdiff_t>(rank - 1), values.end());
    return values[rank - 1];
}

QualitySummary summarize_quality(const CellQuality& quality) {
    QualitySummary summary;
    const std::vector<double>& values = quality.values;
    std::vector<std::size_t> counts(kHistogramBins, 0);
    double sum = 0.0;
    double minimum = std::numeric_limits<double>::infinity();
    double maximum = -minimum;
    for (const double value : values) {
        sum += value;
        minimum = std::min(minimum, value);
        maximum = std::max(maximum, value);
        if (value < kPoorThreshold) ++summary.poorCells;
        const int bin = std::min(kHistogramBins - 1, static_cast<int>(value * kHistogramBins));
        ++counts[static_cast<std::size_t>(std::max(0, bin))];
    }
    json& q = summary.value;
    q = json::object();
    q["measure"] = quality.allSimplices ? "radiusRatio"
                                        : "mixed: radiusRatio for simplices, scaledJacobian for others";
    if (values.empty()) {
        q["minimum"] = nullptr;
        q["mean"] = nullptr;
        q["maximum"] = nullptr;
        q["percentile1"] = nullptr;
    } else {
        summary.minimum = minimum;
        q["minimum"] = minimum;
        q["mean"] = sum / static_cast<double>(values.size());
        q["maximum"] = maximum;
        q["percentile1"] = percentile(values, 1);
    }
    json edges = json::array();
    for (int i = 0; i <= kHistogramBins; ++i) edges.push_back(static_cast<double>(i) / kHistogramBins);
    json histogram = json::object();
    histogram["edges"] = edges;
    histogram["counts"] = counts;
    q["histogram"] = histogram;
    q["poorCells"] = summary.poorCells;
    q["poorThreshold"] = kPoorThreshold;
    q["invertedCells"] = quality.invertedCells;
    return summary;
}

void judge_quality(const Su2Mesh& mesh, const QualitySummary& summary, Findings& findings) {
    const std::size_t cells = mesh.cell_count();
    if (cells == 0) return;
    if (summary.minimum < kPoorMinimum) {
        findings.add(Verdict::Poor, Severity::Warning, "very_low_quality", kMeshFile,
                     "The worst cell has quality " + significant(summary.minimum, 3) +
                         ", below 0.02. Such cells slow the solver's convergence and can make it diverge.");
    }
    const std::size_t poor = summary.poorCells;
    if (static_cast<double>(poor) > kPoorFractionLimit * static_cast<double>(cells)) {
        findings.add(Verdict::Poor, Severity::Warning, "many_poor_cells", kMeshFile,
                     counted(poor, "cell", "cells") + " (" + percent_of(poor, cells) +
                         ") have quality below 0.1; with more than 0.5 % the solver's convergence is "
                         "unreliable.");
    } else if (poor > 0) {
        findings.add(Verdict::Acceptable, Severity::Info, "some_poor_cells", kMeshFile,
                     counted(poor, "cell has", "cells have") + " quality below 0.1 (" + percent_of(poor, cells) +
                         " of the mesh).");
    }
}

// ----------------------------------------------------------------- topology

struct BoundarySummary {
    std::size_t faces = 0;
    std::size_t unmarkedFaces = 0;
    std::size_t markerFacesNotOnBoundary = 0;
    std::size_t duplicateMarkerFaces = 0;  ///< listed again, in the same or another marker
    std::size_t nonManifoldFaces = 0;
};

BoundarySummary check_boundary(const Su2Mesh& mesh, const BoundaryFaces& boundary) {
    BoundarySummary summary;
    summary.faces = boundary.keys.size();
    summary.nonManifoldFaces = boundary.nonManifoldFaces;
    std::vector<std::uint8_t> marked(summary.faces, 0);
    for (const Su2Marker& marker : mesh.markers) {
        for (std::size_t f = 0; f < marker.faces.size(); ++f) {
            const std::size_t index =
                boundary.find(face_key(marker.faces.element_nodes(f), marker.faces.node_count(f)));
            if (index == BoundaryFaces::npos) {
                ++summary.markerFacesNotOnBoundary;
            } else if (marked[index] != 0) {
                ++summary.duplicateMarkerFaces;
            } else {
                marked[index] = 1;
            }
        }
    }
    summary.unmarkedFaces = static_cast<std::size_t>(std::count(marked.begin(), marked.end(), 0));
    return summary;
}

void judge_topology(const Su2Mesh& mesh, const CellQuality& quality, const BoundarySummary& boundary,
                    Findings& findings) {
    if (mesh.cell_count() == 0) {
        findings.unusable("no_cells", kMeshFile,
                          "The mesh has no cells: the mesher did not fill the domain. Its log usually says why.");
    }
    if (quality.invertedCells > 0) {
        findings.unusable("inverted_cells", kMeshFile,
                          counted(quality.invertedCells, "cell is", "cells are") + " inverted (zero or negative " +
                              (mesh.dimension == 3 ? "volume" : "area") + "), for example cell " +
                              std::to_string(quality.firstInvertedCell) +
                              " (counted from 0 in the order of NELEM=). The mesher writes every cell with a "
                              "positive node order, so such a cell is tangled: the solver would turn it around, "
                              "and it would then overlap its neighbours.");
    }
    if (mesh.su2MisreadLine != 0) {
        findings.unusable("su2_would_misread", kMeshFile,
                          "Line " + std::to_string(mesh.su2MisreadLine) + ": " + mesh.su2MisreadReason +
                              ". AeroCore read the file leniently, but the solver would misread it.");
    }
    if (boundary.nonManifoldFaces > 0) {
        findings.unusable("non_manifold_faces", kMeshFile,
                          counted(boundary.nonManifoldFaces, "face is", "faces are") +
                              " shared by more than two cells, so cells overlap.");
    }
    if (boundary.markerFacesNotOnBoundary > 0) {
        findings.unusable("marker_faces_not_on_boundary", kMeshFile,
                          counted(boundary.markerFacesNotOnBoundary, "marker face is", "marker faces are") +
                              " not on the boundary of the mesh: no cell has such a face, or it lies between two "
                              "cells. The solver needs every marker face on the boundary.");
    }
    if (boundary.duplicateMarkerFaces > 0) {
        findings.unusable("duplicate_marker_faces", kMeshFile,
                          counted(boundary.duplicateMarkerFaces, "marker face is", "marker faces are") +
                              " listed more than once (twice in one marker, or in two markers), so the solver "
                              "would give them two boundary conditions or count them twice.");
    }
    if (boundary.unmarkedFaces > 0) {
        findings.unusable("unmarked_boundary_faces", kMeshFile,
                          counted(boundary.unmarkedFaces, "boundary face belongs", "boundary faces belong") +
                              " to no marker, so the solver would have no boundary condition there.");
    }
    struct RequiredMarker {
        const char* name;
        const char* code;
        const char* role;
    };
    constexpr RequiredMarker kRequired[] = {{kWallMarker, "missing_wall_marker", "the body surface"},
                                            {kFarfieldMarker, "missing_farfield_marker", "the outer boundary"}};
    for (const RequiredMarker& required : kRequired) {
        if (mesh.find_marker(required.name) != nullptr) continue;
        findings.unusable(required.code, kMeshFile,
                          std::string("The mesh has no marker named '") + required.name + "' (" + required.role +
                              "); its markers are: " + mesh.marker_names() + ".");
    }
}

// --------------------------------------------------------------- wall volume

const char* const kSkippedLeakCheck =
    " so the wall volume was not compared with the volume of the surface given to the mesher (the check "
    "that detects a leaking surface).";

/// What mesh-inputs.json says about the body surface given to the mesher.
struct ExpectedWall {
    double volume = 0.0;   ///< surface.enclosedVolume
    bool remeshed = true;  ///< plan.remeshSurface; only an explicit false means the triangles were kept
};

/// The body surface from mesh-inputs.json, or nothing (with an issue saying why).
std::optional<ExpectedWall> read_expected_wall(const std::string& workDir, Findings& findings) {
    const std::string path = join_path(workDir, kInputsFile);
    if (!file_exists(path)) {
        findings.skipped(Severity::Info, "mesh_inputs_missing", kInputsFile,
                         std::string(kInputsFile) + " was not found," + kSkippedLeakCheck);
        return std::nullopt;
    }
    json inputs;
    try {
        inputs = parse_json(read_file(path).c_str(), kInputsFile);
    } catch (const Error& e) {
        findings.skipped(Severity::Warning, "mesh_inputs_unreadable", kInputsFile,
                         std::string(e.what()) + " It was ignored," + kSkippedLeakCheck);
        return std::nullopt;
    }
    const json* volume = nullptr;
    const auto surface = inputs.find("surface");
    if (surface != inputs.end() && surface->is_object()) {
        const auto member = surface->find("enclosedVolume");
        if (member != surface->end()) volume = &*member;
    }
    if (volume == nullptr || !volume->is_number()) {
        findings.skipped(Severity::Warning, "mesh_inputs_incomplete", kInputsFile,
                         std::string(kInputsFile) + " has no number at surface.enclosedVolume," +
                             kSkippedLeakCheck);
        return std::nullopt;
    }
    const double value = volume->get<double>();
    if (!(std::isfinite(value) && value > 0.0)) {
        findings.skipped(Severity::Warning, "mesh_inputs_invalid_volume", kInputsFile,
                         "surface.enclosedVolume in " + std::string(kInputsFile) + " is " + significant(value, 6) +
                             ", not a positive volume," + kSkippedLeakCheck);
        return std::nullopt;
    }
    ExpectedWall expected;
    expected.volume = value;
    const auto plan = inputs.find("plan");
    if (plan != inputs.end() && plan->is_object()) {
        const auto remesh = plan->find("remeshSurface");
        if (remesh != plan->end() && remesh->is_boolean()) expected.remeshed = remesh->get<bool>();
    }
    return expected;
}

json judge_wall(const Su2Mesh& mesh, const BoundaryFaces& boundary, const std::string& workDir,
                Findings& findings) {
    const std::optional<double> enclosed = wall_enclosed_volume(mesh, boundary);
    const std::optional<ExpectedWall> expected = read_expected_wall(workDir, findings);
    json wall = json::object();
    wall["enclosedVolume"] = enclosed ? json(*enclosed) : json(nullptr);
    wall["expectedVolume"] = expected ? json(expected->volume) : json(nullptr);
    wall["relativeDifference"] = nullptr;
    if (!enclosed || !expected) return wall;

    const double difference = (*enclosed - expected->volume) / expected->volume;
    wall["relativeDifference"] = difference;
    const std::string volumes = "The wall encloses a volume of " + significant(*enclosed, 4) +
                                ", but the surface given to the mesher encloses " + significant(expected->volume, 4) +
                                " (" + wall_percent(difference) + " %";
    // Only a remeshed wall can differ by a coarse wall size. Kept triangles are the wall itself
    // (the one Gmsh run, core-meshing.md: 0.000002 %), so for them the earlier 2 % limit stays.
    const double limit = expected->remeshed ? kWallVolumeLimit : kWallVolumeWarning;
    const std::string beyond = expected->remeshed ? "; more than 10 % makes the mesh unusable). "
                                                  : "; the mesher kept the given triangles as the wall (surface "
                                                    "remeshing off), so more than 2 % makes the mesh unusable). ";
    if (!(std::abs(difference) <= limit)) {
        if (difference > 0.0) {
            // A filled body or a missing part takes whole closed parts out of the wall's
            // boundary faces (wall_enclosed_volume), so it can only make the wall smaller.
            findings.unusable("wall_larger_than_surface", kMeshFile,
                              volumes + beyond +
                                  "A leak or a missing part would make the wall smaller, not larger: " +
                                  kInputsFile + " probably describes another surface than the one meshed" +
                                  (expected->remeshed ? ", or the wall size is far too coarse for the body's "
                                                        "concave parts."
                                                      : "."));
        } else {
            findings.unusable("leaky_wall", kMeshFile,
                              volumes + beyond +
                                  "The surface probably leaks, and the mesher has filled the inside of the body "
                                  "with cells, or part of the body is missing from the mesh" +
                                  (expected->remeshed ? ", or the wall size is far too coarse for the body's curves."
                                                      : "."));
        }
    } else if (std::abs(difference) > kWallVolumeWarning) {
        findings.add(Verdict::Poor, Severity::Warning, "wall_volume_differs", kMeshFile,
                     volumes + ", more than 2 %). A coarse wall size changes the enclosed volume where it cuts "
                               "across curved surfaces" +
                         (difference < 0.0 ? ", and a part of the body missing from the mesh would look the same"
                                           : "") +
                         ". Check the wall in the mesh view, and treat results on this mesh as indicative until a "
                         "finer wall size brings the two volumes within 2 %.");
    }
    return wall;
}

// --------------------------------------------------------------- mesher log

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

/// Gmsh's surface classification line:
/// "Model has <N> non manifold mesh edges and <M> boundary mesh edges".
bool parse_model_edges(std::string_view line, std::uint64_t& nonManifold, std::uint64_t& open) {
    const std::size_t at = line.find("Model has ");
    if (at == std::string_view::npos) return false;
    std::string_view rest = line.substr(at + 10);
    return take_whole_number(rest, nonManifold) && take_prefix(rest, " non manifold mesh edges and ") &&
           take_whole_number(rest, open) && take_prefix(rest, " boundary mesh edges");
}

void judge_mesher_log(const std::string& workDir, Findings& findings) {
    const std::string path = join_path(workDir, kLogFile);
    if (!file_exists(path)) {
        findings.skipped(Severity::Info, "mesher_log_missing", kLogFile,
                         std::string(kLogFile) + " was not found, so the mesher's own error messages could not be "
                                                 "checked.");
        return;
    }
    std::string text;
    try {
        text = read_file(path);
    } catch (const Error& e) {
        findings.skipped(Severity::Warning, "mesher_log_unreadable", kLogFile,
                         std::string(e.what()) + " The mesher's own error messages could not be checked.");
        return;
    }
    std::size_t errorLines = 0;
    std::string firstError;
    std::string openSurfaceLine;
    std::uint64_t nonManifoldEdges = 0;
    std::uint64_t openEdges = 0;
    std::string_view rest(text);
    while (!rest.empty()) {
        const std::size_t newline = rest.find('\n');
        const std::string_view line = trim(rest.substr(0, newline));
        rest = newline == std::string_view::npos ? std::string_view() : rest.substr(newline + 1);
        if (starts_with(line, "Error")) {
            if (errorLines++ == 0) firstError = std::string(line);
        }
        std::uint64_t nonManifold = 0;
        std::uint64_t open = 0;
        if (openSurfaceLine.empty() && parse_model_edges(line, nonManifold, open) && (nonManifold > 0 || open > 0)) {
            openSurfaceLine = std::string(line);
            nonManifoldEdges = nonManifold;
            openEdges = open;
        }
    }
    if (errorLines > 0) {
        findings.unusable("mesher_error", kLogFile,
                          "The mesher log has " + counted(errorLines, "error line", "error lines") +
                              "; the first is " + quoted_line(firstError) + ".");
    }
    if (!openSurfaceLine.empty()) {
        findings.unusable("mesher_open_surface", kLogFile,
                          "The mesher found " + std::to_string(nonManifoldEdges) + " non-manifold and " +
                              std::to_string(openEdges) + " open edges in the surface it meshed (" +
                              quoted_line(openSurfaceLine) +
                              "), so the surface is not closed and the mesh cannot be trusted.");
    }
}

double triple(const Vec3& a, const Vec3& b, const Vec3& c) { return dot(a, cross(b, c)); }

} // namespace

std::optional<double> wall_enclosed_volume(const Su2Mesh& mesh, const BoundaryFaces& boundary) {
    if (mesh.dimension != 3) return std::nullopt;
    const Su2Marker* wall = mesh.find_marker(kWallMarker);
    if (wall == nullptr) return std::nullopt;
    // Measuring from the middle of the wall keeps the sum free of cancellation.
    Vec3 reference;
    for (const std::uint32_t node : wall->faces.nodes) reference = reference + mesh.node(node);
    if (!wall->faces.nodes.empty()) reference = reference * (1.0 / static_cast<double>(wall->faces.nodes.size()));
    double sixVolume = 0.0;
    std::vector<std::uint8_t> used(boundary.keys.size(), 0);  // a face listed twice counts once
    for (std::size_t f = 0; f < wall->faces.size(); ++f) {
        const std::size_t index = boundary.find(face_key(wall->faces.element_nodes(f), wall->faces.node_count(f)));
        if (index == BoundaryFaces::npos || used[index] != 0) continue;
        used[index] = 1;
        std::uint32_t nodes[4];
        const std::size_t count = cell_face_nodes(mesh, boundary.faces[index], nodes);
        Vec3 p[4];
        Vec3 center;
        for (std::size_t k = 0; k < count; ++k) {
            p[k] = mesh.node(nodes[k]) - reference;
            center = center + p[k];
        }
        if (count == 3) {
            sixVolume += triple(p[0], p[1], p[2]);
            continue;
        }
        center = center * (1.0 / static_cast<double>(count));
        for (std::size_t k = 0; k < count; ++k) sixVolume += triple(p[k], p[(k + 1) % count], center);
    }
    // The faces point out of the fluid, i.e. into the body. No wall face on the
    // boundary (the mesher filled the body) gives 0, not -0.
    return sixVolume == 0.0 ? 0.0 : -sixVolume / 6.0;
}

json mesh_report(const std::string& workDir) {
    const std::string meshPath = join_path(workDir, kMeshFile);
    if (!file_exists(meshPath)) {
        fail(AERO_ERR_IO, "The mesher produced no mesh: " + meshPath + " does not exist.");
    }
    const Su2Mesh mesh = read_su2_mesh(meshPath);
    const CellQuality quality = assess_cells(mesh);
    const BoundaryFaces boundary = find_boundary_faces(mesh);
    const BoundarySummary boundarySummary = check_boundary(mesh, boundary);
    const QualitySummary qualitySummary = summarize_quality(quality);

    Findings findings;
    judge_topology(mesh, quality, boundarySummary, findings);
    json wall = judge_wall(mesh, boundary, workDir, findings);
    judge_mesher_log(workDir, findings);
    judge_quality(mesh, qualitySummary, findings);

    json report = json::object();
    report["ok"] = findings.verdict() != Verdict::Unusable;
    report["dimension"] = mesh.dimension;
    report["nodes"] = mesh.node_count();
    report["cells"] = mesh.cell_count();
    report["cellTypes"] = cell_types_json(mesh);
    report["markers"] = markers_json(mesh);
    report["quality"] = qualitySummary.value;
    json boundaryJson = json::object();
    boundaryJson["faces"] = boundarySummary.faces;
    boundaryJson["unmarkedFaces"] = boundarySummary.unmarkedFaces;
    boundaryJson["markerFacesNotOnBoundary"] = boundarySummary.markerFacesNotOnBoundary;
    boundaryJson["duplicateMarkerFaces"] = boundarySummary.duplicateMarkerFaces;
    boundaryJson["nonManifoldFaces"] = boundarySummary.nonManifoldFaces;
    report["boundary"] = boundaryJson;
    report["wall"] = wall;
    report["verdict"] = verdict_name(findings.verdict());
    report["issues"] = findings.issues_json();
    return report;
}

} // namespace aero
