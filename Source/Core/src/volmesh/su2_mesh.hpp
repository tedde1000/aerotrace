#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "common/math.hpp"

namespace aero {

/// VTK cell type ids, which the SU2 mesh format uses for its elements.
enum : std::uint8_t {
    kVtkLine = 3,
    kVtkTriangle = 5,
    kVtkQuadrilateral = 9,
    kVtkTetrahedron = 10,
    kVtkHexahedron = 12,
    kVtkPrism = 13,
    kVtkPyramid = 14,
};

/// Number of nodes of an element type; 0 for a type that SU2 meshes do not use.
int element_node_count(std::uint8_t vtkType);
/// 1 for lines, 2 for triangles and quadrilaterals, 3 for volume cells, 0 if unknown.
int element_dimension(std::uint8_t vtkType);
/// "line", "triangle", "quadrilateral", "tetrahedron", "hexahedron", "prism",
/// "pyramid"; "unknown" otherwise.
const char* element_type_name(std::uint8_t vtkType);
bool is_simplex(std::uint8_t vtkType);

/// Elements of mixed type stored compactly: element e has type types[e] and the
/// zero-based node indices nodes[offsets[e]] .. nodes[offsets[e + 1] - 1].
struct ElementList {
    std::vector<std::uint8_t> types;
    std::vector<std::uint32_t> offsets = {0};
    std::vector<std::uint32_t> nodes;

    std::size_t size() const { return types.size(); }
    std::size_t node_count(std::size_t element) const {
        return offsets[element + 1] - offsets[element];
    }
    const std::uint32_t* element_nodes(std::size_t element) const {
        return nodes.data() + offsets[element];
    }
};

struct Su2Marker {
    std::string name;
    ElementList faces;  ///< lines in a 2D mesh, triangles and quadrilaterals in a 3D mesh
};

/// An SU2 mesh as the solver reads it.
struct Su2Mesh {
    int dimension = 0;                ///< 2 or 3
    std::vector<double> coordinates;  ///< x, y, z per node; z is 0 in a 2D mesh
    ElementList cells;
    std::vector<Su2Marker> markers;
    /// First line that AeroCore read leniently but SU2's own reader would misread
    /// (CSU2ASCIIMeshReaderBase: keywords found as "NAME=" and cut off by length,
    /// block lines read one after another without skipping any); 0 when none.
    std::size_t su2MisreadLine = 0;
    std::string su2MisreadReason;

    std::size_t node_count() const { return coordinates.size() / 3; }
    std::size_t cell_count() const { return cells.size(); }
    Vec3 node(std::uint32_t index) const {
        const double* p = &coordinates[std::size_t{index} * 3];
        return {p[0], p[1], p[2]};
    }
    const Su2Marker* find_marker(const std::string& name) const;
    /// "wall, farfield" (for messages); "none" when there are no markers.
    std::string marker_names() const;
};

/// Parses the text of an SU2 mesh: "NDIME= d", "NELEM= n" and n element lines
/// "type n1 n2 ... [index]", "NPOIN= n" and n lines "x y [z] [index]", "NMARK= m" and
/// per marker "MARKER_TAG= name", "MARKER_ELEMS= k" and k face lines. NELEM and NPOIN
/// may come in either order. Blank lines and lines starting with '%' are skipped;
/// spaces around '=' are allowed. Cells must be volume cells of the mesh's dimension,
/// marker faces must be one dimension lower; a trailing element or point index is
/// ignored, as SU2 ignores it. Anything else fails with Error(AERO_ERR_FORMAT) naming
/// `sourceName`, the line number and what was expected.
Su2Mesh parse_su2_mesh(const std::string& text, const std::string& sourceName);

/// Reads an SU2 mesh file. Error(AERO_ERR_IO) if it cannot be read.
Su2Mesh read_su2_mesh(const std::string& path);

} // namespace aero
