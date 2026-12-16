#include "volmesh/su2_mesh.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <string_view>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"

namespace aero {

int element_node_count(std::uint8_t vtkType) {
    switch (vtkType) {
        case kVtkLine: return 2;
        case kVtkTriangle: return 3;
        case kVtkQuadrilateral: return 4;
        case kVtkTetrahedron: return 4;
        case kVtkHexahedron: return 8;
        case kVtkPrism: return 6;
        case kVtkPyramid: return 5;
        default: return 0;
    }
}

int element_dimension(std::uint8_t vtkType) {
    switch (vtkType) {
        case kVtkLine: return 1;
        case kVtkTriangle:
        case kVtkQuadrilateral: return 2;
        case kVtkTetrahedron:
        case kVtkHexahedron:
        case kVtkPrism:
        case kVtkPyramid: return 3;
        default: return 0;
    }
}

const char* element_type_name(std::uint8_t vtkType) {
    switch (vtkType) {
        case kVtkLine: return "line";
        case kVtkTriangle: return "triangle";
        case kVtkQuadrilateral: return "quadrilateral";
        case kVtkTetrahedron: return "tetrahedron";
        case kVtkHexahedron: return "hexahedron";
        case kVtkPrism: return "prism";
        case kVtkPyramid: return "pyramid";
        default: return "unknown";
    }
}

bool is_simplex(std::uint8_t vtkType) {
    return vtkType == kVtkLine || vtkType == kVtkTriangle || vtkType == kVtkTetrahedron;
}

const Su2Marker* Su2Mesh::find_marker(const std::string& name) const {
    for (const Su2Marker& marker : markers) {
        if (marker.name == name) return &marker;
    }
    return nullptr;
}

std::string Su2Mesh::marker_names() const {
    if (markers.empty()) return "none";
    std::string names;
    for (const Su2Marker& marker : markers) {
        if (!names.empty()) names += ", ";
        names += marker.name;
    }
    return names;
}

namespace {

constexpr std::uint64_t kMaxCount = std::numeric_limits<std::uint32_t>::max();

bool is_blank(char c) { return c == ' ' || c == '\t'; }
bool is_digit(char c) { return c >= '0' && c <= '9'; }
bool is_letter(char c) { return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'); }

/// Printable ASCII other than the space: what SU2 keeps of a marker name (its reader
/// deletes spaces from MARKER_TAG lines), and safe in JSON and C strings.
bool is_name_character(char c) { return c > ' ' && c < 0x7f; }

/// For messages: at most 60 characters, anything but printable ASCII shown as '?'
/// (a NUL would cut the message short, an invalid UTF-8 byte would break JSON).
std::string quoted(std::string_view text) {
    constexpr std::size_t kLimit = 60;
    std::string shown(text.substr(0, kLimit));
    for (char& c : shown) {
        if (!is_name_character(c) && c != ' ') c = '?';
    }
    return "'" + shown + (text.size() > kLimit ? "...'" : "'");
}

struct KeyValue {
    std::string_view key;
    std::string_view value;
    bool exact = false;  ///< "NAME=" at the very start of the line, as SU2 expects it
};

/// Single pass over the text with a cursor on the current line. Node indices are
/// checked after everything is read, because NELEM may come before NPOIN.
class Su2Parser {
public:
    Su2Parser(const std::string& text, const std::string& sourceName)
        : next_(text.data()), end_(text.data() + text.size()), source_(sourceName) {}

    Su2Mesh parse() {
        while (advance_content_line()) {
            KeyValue entry;
            if (!parse_key_value(entry)) fail_unexpected_line();
            note_inexact_keyword(entry);
            if (entry.key == "NDIME") {
                read_dimension(entry.value);
            } else if (entry.key == "NELEM") {
                read_cells(entry.value);
            } else if (entry.key == "NPOIN") {
                read_points(entry.value);
            } else if (entry.key == "NMARK") {
                read_markers(entry.value);
            } else if (entry.key == "MARKER_TAG" || entry.key == "MARKER_ELEMS") {
                if (nmarkLine_ == 0) fail_here(std::string(entry.key) + "= comes before NMARK=");
                fail_here(std::string(entry.key) + "= beyond the " + std::to_string(mesh_.markers.size()) +
                          " markers announced by NMARK= on line " + std::to_string(nmarkLine_));
            } else {
                fail_here("unsupported keyword " + quoted(std::string(entry.key) + "=") +
                          "; AeroCore reads NDIME, NELEM, NPOIN, NMARK, MARKER_TAG and MARKER_ELEMS");
            }
        }
        require_section(ndimeLine_, "an NDIME= line (the dimension)");
        require_section(nelemLine_, "an NELEM= section (the cells)");
        require_section(npoinLine_, "an NPOIN= section (the points)");
        require_section(nmarkLine_, "an NMARK= section (the boundary markers)");
        check_node_indices(mesh_.cells, cellLines_);
        for (std::size_t m = 0; m < mesh_.markers.size(); ++m) {
            check_node_indices(mesh_.markers[m].faces, markerLines_[m]);
        }
        return std::move(mesh_);
    }

private:
    // ------------------------------------------------------------------ lines

    bool advance_line() {
        if (next_ >= end_) return false;
        lineBegin_ = next_;
        const void* newline = std::memchr(next_, '\n', static_cast<std::size_t>(end_ - next_));
        lineEnd_ = newline != nullptr ? static_cast<const char*>(newline) : end_;
        next_ = newline != nullptr ? lineEnd_ + 1 : end_;
        if (lineEnd_ > lineBegin_ && lineEnd_[-1] == '\r') --lineEnd_;
        ++lineNumber_;
        pos_ = lineBegin_;
        return true;
    }

    /// Next line that is neither blank nor a '%' comment; the cursor is left on
    /// its first non-blank character.
    bool advance_content_line() {
        while (advance_line()) {
            skip_blanks();
            if (pos_ != lineEnd_ && *pos_ != '%') return true;
        }
        return false;
    }

    std::string_view line_text() const {
        return trim(std::string_view(lineBegin_, static_cast<std::size_t>(lineEnd_ - lineBegin_)));
    }

    [[noreturn]] void fail_at(std::size_t line, const std::string& what) const {
        fail(AERO_ERR_FORMAT, source_ + ", line " + std::to_string(line) + ": " + what + ".");
    }
    [[noreturn]] void fail_here(const std::string& what) const { fail_at(lineNumber_, what); }

    [[noreturn]] void fail_unexpected_line() const {
        const std::string_view text = line_text();
        if (!text.empty() && (is_digit(text[0]) || text[0] == '-' || text[0] == '.')) {
            fail_here("data line " + quoted(text) +
                      " outside any section; a count (NELEM=, NPOIN= or MARKER_ELEMS=) is smaller than "
                      "the number of lines that follow it");
        }
        fail_here("expected a section keyword (NDIME=, NELEM=, NPOIN= or NMARK=), found " + quoted(text));
    }

    void require_section(std::size_t line, const char* what) const {
        if (line == 0) fail_at(lineNumber_, "the file ends without " + std::string(what));
    }

    /// Remembers the first line SU2 would read differently.
    void note_su2_misread(std::size_t line, const std::string& reason) {
        if (mesh_.su2MisreadLine != 0) return;
        mesh_.su2MisreadLine = line;
        mesh_.su2MisreadReason = reason;
    }

    void note_inexact_keyword(const KeyValue& entry) {
        if (entry.exact) return;
        note_su2_misread(lineNumber_, "SU2 expects '" + std::string(entry.key) +
                                          "=' at the start of the line, without blanks before it or before '='");
    }

    /// Advances to the next content line of a block that SU2 reads line by line;
    /// a skipped blank or comment line is noted.
    bool advance_block_line(const std::string& block) {
        const std::size_t previous = lineNumber_;
        if (!advance_content_line()) return false;
        if (lineNumber_ != previous + 1) {
            note_su2_misread(previous + 1, "a blank or comment line inside " + block +
                                               "; SU2 reads these lines one after another without skipping any");
        }
        return true;
    }

    // ----------------------------------------------------------------- tokens

    void skip_blanks() {
        while (pos_ < lineEnd_ && is_blank(*pos_)) ++pos_;
    }

    bool at_line_end() {
        skip_blanks();
        return pos_ == lineEnd_;
    }

    std::string_view token_at_cursor() {
        skip_blanks();
        const char* tokenEnd = pos_;
        while (tokenEnd < lineEnd_ && !is_blank(*tokenEnd)) ++tokenEnd;
        return std::string_view(pos_, static_cast<std::size_t>(tokenEnd - pos_));
    }

    bool token_ends(const char* p) const { return p == lineEnd_ || is_blank(*p); }

    /// Unsigned decimal integer followed by a blank or the line end; saturates
    /// instead of overflowing. Leaves the cursor unchanged on failure.
    bool read_whole_number(std::uint64_t& value) {
        skip_blanks();
        const char* p = pos_;
        if (p == lineEnd_ || !is_digit(*p)) return false;
        std::uint64_t result = 0;
        constexpr std::uint64_t kLimit = std::numeric_limits<std::uint64_t>::max();
        for (; p < lineEnd_ && is_digit(*p); ++p) {
            const auto digit = static_cast<std::uint64_t>(*p - '0');
            result = result > (kLimit - digit) / 10 ? kLimit : result * 10 + digit;
        }
        if (!token_ends(p)) return false;
        pos_ = p;
        value = result;
        return true;
    }

    /// Locale-independent number followed by a blank or the line end.
    bool read_number(double& value) {
        skip_blanks();
        // A leading whitespace character other than a blank (e.g. a stray '\r')
        // would let strtod skip into the next line.
        if (pos_ == lineEnd_ || std::strchr(" \t\r\n\v\f", *pos_) != nullptr) return false;
        // strtod reads hexadecimal floats ("0x1p3" = 8), SU2's stream reads them as 0.
        for (const char* q = pos_; q < lineEnd_ && !is_blank(*q); ++q) {
            if (*q == 'x' || *q == 'X') return false;
        }
        const char* p = pos_;
        double parsed = 0.0;
        if (!parse_double_advance(p, parsed) || p > lineEnd_ || !token_ends(p)) return false;
        pos_ = p;
        value = parsed;
        return true;
    }

    /// SU2 lines may end with the element or point index, which SU2 ignores.
    void read_optional_index(const std::string& after) {
        if (at_line_end()) return;
        const char* restBegin = pos_;
        std::uint64_t ignored = 0;
        if (!read_whole_number(ignored) || !at_line_end()) {
            const std::string_view rest(restBegin, static_cast<std::size_t>(lineEnd_ - restBegin));
            fail_here("unexpected text " + quoted(trim(rest)) + " after " + after);
        }
    }

    bool parse_key_value(KeyValue& out) const {
        const char* p = lineBegin_;
        while (p < lineEnd_ && is_blank(*p)) ++p;
        const char* keyBegin = p;
        if (p == lineEnd_ || !is_letter(*p)) return false;
        while (p < lineEnd_ && (is_letter(*p) || is_digit(*p) || *p == '_')) ++p;
        const char* keyEnd = p;
        while (p < lineEnd_ && is_blank(*p)) ++p;
        if (p == lineEnd_ || *p != '=') return false;
        ++p;
        out.exact = keyBegin == lineBegin_ && keyEnd + 1 == p;  // p is past the "="
        out.key = std::string_view(keyBegin, static_cast<std::size_t>(keyEnd - keyBegin));
        out.value = trim(std::string_view(p, static_cast<std::size_t>(lineEnd_ - p)));
        return true;
    }

    std::uint64_t parse_count(std::string_view value, std::string_view key) const {
        std::uint64_t result = 0;
        bool digitsOnly = !value.empty();
        bool tooLarge = false;
        for (const char c : value) {
            if (!is_digit(c)) {
                digitsOnly = false;
                break;
            }
            if (!tooLarge) {
                result = result * 10 + static_cast<std::uint64_t>(c - '0');
                tooLarge = result > kMaxCount;
            }
        }
        if (!digitsOnly) {
            fail_here(std::string(key) + "= must be followed by one whole number, found " + quoted(value));
        }
        if (tooLarge) {
            fail(AERO_ERR_UNSUPPORTED, source_ + ", line " + std::to_string(lineNumber_) + ": " +
                                           std::string(key) + "= " + std::string(value) +
                                           " is more than AeroCore can hold (" +
                                           std::to_string(kMaxCount) + ").");
        }
        return result;
    }

    // --------------------------------------------------------------- sections

    void begin_section(std::size_t& sectionLine, const char* key) {
        if (sectionLine != 0) {
            fail_here(std::string("a second ") + key + "= section; the first is on line " +
                      std::to_string(sectionLine));
        }
        if (ndimeLine_ == 0 && std::strcmp(key, "NDIME") != 0) {
            fail_here(std::string(key) + "= comes before NDIME=; the dimension must be given first");
        }
        sectionLine = lineNumber_;
    }

    /// Capacity hint that a corrupt count cannot turn into a huge allocation.
    std::size_t plausible_count(std::uint64_t announced) const {
        const auto remainingLines = static_cast<std::uint64_t>(end_ - next_) / 4 + 1;
        return static_cast<std::size_t>(std::min(announced, remainingLines));
    }

    /// Fails when a block of `count` data lines is cut short by a keyword line.
    void require_data_line(std::uint64_t index, std::uint64_t count, const std::string& what,
                           std::size_t announcedOn) {
        if (!advance_block_line("the " + what)) {
            fail_here("the file ends after " + std::to_string(index) + " of the " + std::to_string(count) +
                      " " + what + " announced on line " + std::to_string(announcedOn));
        }
        KeyValue keyword;
        if (parse_key_value(keyword)) {
            fail_here("found " + quoted(line_text()) + " after " + std::to_string(index) + " of the " +
                      std::to_string(count) + " " + what + " announced on line " +
                      std::to_string(announcedOn));
        }
    }

    void read_dimension(std::string_view value) {
        begin_section(ndimeLine_, "NDIME");
        const std::uint64_t dimension = parse_count(value, "NDIME");
        if (dimension != 2 && dimension != 3) fail_here("NDIME= must be 2 or 3, found " + quoted(value));
        mesh_.dimension = static_cast<int>(dimension);
    }

    void read_cells(std::string_view value) {
        begin_section(nelemLine_, "NELEM");
        const std::uint64_t count = parse_count(value, "NELEM");
        const std::size_t hint = plausible_count(count);
        mesh_.cells.types.reserve(hint);
        mesh_.cells.offsets.reserve(hint + 1);
        mesh_.cells.nodes.reserve(hint * 4);
        cellLines_.reserve(hint);
        for (std::uint64_t i = 0; i < count; ++i) {
            require_data_line(i, count, "elements (NELEM=)", nelemLine_);
            read_element(mesh_.cells, mesh_.dimension, "a cell", cellLines_);
        }
    }

    void read_points(std::string_view value) {
        begin_section(npoinLine_, "NPOIN");
        const std::uint64_t count = parse_count(value, "NPOIN");
        mesh_.coordinates.reserve(plausible_count(count) * 3);
        const int dimension = mesh_.dimension;
        for (std::uint64_t i = 0; i < count; ++i) {
            require_data_line(i, count, "points (NPOIN=)", npoinLine_);
            for (int axis = 0; axis < dimension; ++axis) {
                if (at_line_end()) {
                    fail_here("a point of a " + std::to_string(dimension) + "-dimensional mesh needs " +
                              std::to_string(dimension) + " coordinates, but the line has " +
                              std::to_string(axis));
                }
                const std::string_view token = token_at_cursor();
                double coordinate = 0.0;
                if (!read_number(coordinate)) {
                    fail_here("expected a coordinate (a number), found " + quoted(token));
                }
                if (!std::isfinite(coordinate)) {
                    fail_here("coordinate " + quoted(token) + " is not a finite number");
                }
                mesh_.coordinates.push_back(coordinate);
            }
            if (dimension == 2) mesh_.coordinates.push_back(0.0);
            read_optional_index("the coordinates of a point");
        }
    }

    void read_markers(std::string_view value) {
        begin_section(nmarkLine_, "NMARK");
        const std::uint64_t count = parse_count(value, "NMARK");
        for (std::uint64_t m = 0; m < count; ++m) {
            if (!advance_block_line("the markers (NMARK=)")) {
                fail_here("the file ends after " + std::to_string(m) + " of the " + std::to_string(count) +
                          " markers announced by NMARK= on line " + std::to_string(nmarkLine_));
            }
            KeyValue tag;
            if (!parse_key_value(tag) || tag.key != "MARKER_TAG") {
                fail_here("expected MARKER_TAG= for marker " + std::to_string(m + 1) + " of " +
                          std::to_string(count) + ", found " + quoted(line_text()));
            }
            note_inexact_keyword(tag);
            read_marker(std::string(tag.value));
        }
    }

    void read_marker(const std::string& name) {
        const std::size_t tagLine = lineNumber_;
        if (name.empty()) fail_here("MARKER_TAG= has no marker name");
        for (const char c : name) {
            if (!is_name_character(c)) {
                fail_here("marker name " + quoted(name) +
                          " contains a space, a control character or a non-ASCII byte; SU2 deletes spaces "
                          "from marker names, so only printable ASCII without spaces is accepted");
            }
        }
        for (std::size_t m = 0; m < mesh_.markers.size(); ++m) {
            if (mesh_.markers[m].name == name) {
                fail_here("marker " + quoted(name) + " is defined twice; the first is on line " +
                          std::to_string(markerTagLines_[m]));
            }
        }
        if (!advance_block_line("the markers (NMARK=)")) {
            fail_here("the file ends before MARKER_ELEMS= of marker " + quoted(name));
        }
        KeyValue elements;
        if (!parse_key_value(elements) || elements.key != "MARKER_ELEMS") {
            fail_here("expected MARKER_ELEMS= after MARKER_TAG= " + name + " (line " + std::to_string(tagLine) +
                      "), found " + quoted(line_text()));
        }
        note_inexact_keyword(elements);
        const std::size_t elementsLine = lineNumber_;
        const std::uint64_t count = parse_count(elements.value, "MARKER_ELEMS");
        Su2Marker marker;
        marker.name = name;
        std::vector<std::size_t> lines;
        lines.reserve(plausible_count(count));
        const std::string context = "a face of marker " + quoted(name);
        for (std::uint64_t i = 0; i < count; ++i) {
            require_data_line(i, count, "faces of marker " + quoted(name) + " (MARKER_ELEMS=)", elementsLine);
            read_element(marker.faces, mesh_.dimension - 1, context, lines);
        }
        mesh_.markers.push_back(std::move(marker));
        markerLines_.push_back(std::move(lines));
        markerTagLines_.push_back(tagLine);
    }

    /// "type n1 n2 ... [index]" with the node count of the type.
    void read_element(ElementList& list, int requiredDimension, const std::string& role,
                      std::vector<std::size_t>& lines) {
        const std::string_view typeToken = token_at_cursor();
        std::uint64_t type = 0;
        if (!read_whole_number(type)) {
            fail_here("expected an element type (a whole number), found " + quoted(typeToken));
        }
        const auto vtkType = static_cast<std::uint8_t>(std::min<std::uint64_t>(type, 255));
        const int nodeCount = type <= 255 ? element_node_count(vtkType) : 0;
        if (nodeCount == 0) {
            fail_here("unknown element type " + quoted(typeToken) +
                      "; SU2 meshes use 3 (line), 5 (triangle), 9 (quadrilateral), 10 (tetrahedron), "
                      "12 (hexahedron), 13 (prism) and 14 (pyramid)");
        }
        if (element_dimension(vtkType) != requiredDimension) {
            fail_here(std::string("a ") + element_type_name(vtkType) + " (type " + std::to_string(type) +
                      ") cannot be " + role + " of a " + std::to_string(mesh_.dimension) +
                      "-dimensional mesh");
        }
        for (int k = 0; k < nodeCount; ++k) {
            if (at_line_end()) {
                fail_here(std::string("a ") + element_type_name(vtkType) + " needs " +
                          std::to_string(nodeCount) + " node indices, but the line has " + std::to_string(k));
            }
            const std::string_view token = token_at_cursor();
            std::uint64_t index = 0;
            if (!read_whole_number(index)) {
                fail_here("expected a node index (a whole number), found " + quoted(token));
            }
            if (index >= kMaxCount) fail_here("node index " + quoted(token) + " is too large");
            list.nodes.push_back(static_cast<std::uint32_t>(index));
        }
        read_optional_index(std::string("the ") + std::to_string(nodeCount) + " node indices of a " +
                            element_type_name(vtkType));
        if (list.nodes.size() > kMaxCount) {
            fail(AERO_ERR_UNSUPPORTED, source_ + ", line " + std::to_string(lineNumber_) +
                                           ": the mesh has more node references than AeroCore can hold.");
        }
        list.types.push_back(vtkType);
        list.offsets.push_back(static_cast<std::uint32_t>(list.nodes.size()));
        lines.push_back(lineNumber_);
    }

    void check_node_indices(const ElementList& list, const std::vector<std::size_t>& lines) const {
        const std::size_t nodeCount = mesh_.node_count();
        for (std::size_t e = 0; e < list.size(); ++e) {
            const std::uint32_t* nodes = list.element_nodes(e);
            for (std::size_t k = 0; k < list.node_count(e); ++k) {
                if (nodes[k] >= nodeCount) {
                    fail_at(lines[e], "node index " + std::to_string(nodes[k]) +
                                          " is out of range; NPOIN= on line " + std::to_string(npoinLine_) +
                                          " announces " + std::to_string(nodeCount) +
                                          " points, numbered from 0");
                }
            }
        }
    }

    const char* next_;
    const char* end_;
    const char* lineBegin_ = nullptr;
    const char* lineEnd_ = nullptr;
    const char* pos_ = nullptr;
    std::size_t lineNumber_ = 0;
    const std::string& source_;

    std::size_t ndimeLine_ = 0;
    std::size_t nelemLine_ = 0;
    std::size_t npoinLine_ = 0;
    std::size_t nmarkLine_ = 0;

    Su2Mesh mesh_;
    std::vector<std::size_t> cellLines_;
    std::vector<std::vector<std::size_t>> markerLines_;
    std::vector<std::size_t> markerTagLines_;
};

} // namespace

Su2Mesh parse_su2_mesh(const std::string& text, const std::string& sourceName) {
    return Su2Parser(text, sourceName).parse();
}

Su2Mesh read_su2_mesh(const std::string& path) {
    if (!file_exists(path)) fail(AERO_ERR_IO, "The mesh file " + path + " does not exist.");
    return parse_su2_mesh(read_file(path), path);
}

} // namespace aero
