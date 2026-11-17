#pragma once

#include <array>
#include <cstddef>
#include <vector>

#include <vtkType.h>
#include <vtkUnstructuredGrid.h>

#include "common/math.hpp"

/// Topology and orientation of the wall (surface_flow.vtu), computed once at open.
namespace aero {

struct SurfaceTopology {
    /// Triangles; a quadrilateral (a, b, c, d) gives (a, b, c) and (a, c, d). Wound outward when
    /// the wall is closed (a reversed component's triangles are flipped), as in the file otherwise.
    std::vector<std::array<vtkIdType, 3>> triangles;
    std::size_t edges = 0;          ///< undirected edges of the triangles
    std::size_t offendingEdges = 0; ///< edges not used exactly once in each direction
    bool closed = false;            ///< no offending edge: every component has an outside
    std::size_t components = 0;     ///< connected through shared edges
    std::size_t componentsReversed = 0;
    double area = 0.0;              ///< m^2, of the triangles
    double enclosedVolume = 0.0;    ///< m^3, sum over the oriented components (closed walls)
    /// Per surface node: the summed area vector of its dual faces (SU2's construction: the
    /// polygon vertex - edge midpoint - cell centroid - edge midpoint in every cell around it;
    /// one third of a triangle's area vector). Points out of the body when the wall is closed;
    /// as wound otherwise.
    std::vector<Vec3> nodeArea;
};

/// Checks closedness with directed edges, finds the components (union-find over shared
/// edges) and orients each closed component by the sign of its enclosed volume.
SurfaceTopology surface_topology(vtkUnstructuredGrid& surface);

} // namespace aero
