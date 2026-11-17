#include "results/surface_topology.hpp"

#include <cmath>
#include <cstdint>
#include <limits>
#include <numeric>
#include <unordered_map>
#include <utility>
#include <vector>

#include "common/error.hpp"

namespace aero {
namespace {

std::uint64_t edge_key(vtkIdType from, vtkIdType to) {
    return (static_cast<std::uint64_t>(from) << 32) | static_cast<std::uint64_t>(to);
}

Vec3 point_of(vtkUnstructuredGrid& grid, vtkIdType id) {
    double p[3];
    grid.GetPoint(id, p);
    return {p[0], p[1], p[2]};
}

class UnionFind {
public:
    explicit UnionFind(std::size_t size) : parent_(size) { std::iota(parent_.begin(), parent_.end(), 0); }
    std::size_t find(std::size_t item) {
        while (parent_[item] != item) {
            parent_[item] = parent_[parent_[item]];
            item = parent_[item];
        }
        return item;
    }
    void unite(std::size_t a, std::size_t b) { parent_[find(a)] = find(b); }

private:
    std::vector<std::size_t> parent_;
};

} // namespace

SurfaceTopology surface_topology(vtkUnstructuredGrid& surface) {
    SurfaceTopology topology;
    const vtkIdType points = surface.GetNumberOfPoints();
    if (static_cast<std::uint64_t>(points) > std::numeric_limits<std::uint32_t>::max()) {
        fail(AERO_ERR_UNSUPPORTED, "surface_flow.vtu has more than 2^32 points.");
    }
    const vtkIdType cells = surface.GetNumberOfCells();
    std::vector<std::size_t> triangleCell;
    for (vtkIdType cell = 0; cell < cells; ++cell) {
        vtkIdType count = 0;
        const vtkIdType* ids = nullptr;
        surface.GetCellPoints(cell, count, ids);
        topology.triangles.push_back({ids[0], ids[1], ids[2]});
        triangleCell.push_back(static_cast<std::size_t>(cell));
        if (count == 4) {
            topology.triangles.push_back({ids[0], ids[2], ids[3]});
            triangleCell.push_back(static_cast<std::size_t>(cell));
        }
    }

    // Closed and consistently wound: every directed edge once, and its reverse once.
    std::unordered_map<std::uint64_t, int> directed;
    std::unordered_map<std::uint64_t, std::size_t> firstTriangle; // undirected edge -> triangle
    UnionFind connected(topology.triangles.size());
    for (std::size_t t = 0; t < topology.triangles.size(); ++t) {
        const auto& tri = topology.triangles[t];
        for (int corner = 0; corner < 3; ++corner) {
            const vtkIdType a = tri[static_cast<std::size_t>(corner)];
            const vtkIdType b = tri[static_cast<std::size_t>((corner + 1) % 3)];
            ++directed[edge_key(a, b)];
            const std::uint64_t undirected = a < b ? edge_key(a, b) : edge_key(b, a);
            const auto found = firstTriangle.find(undirected);
            if (found == firstTriangle.end()) {
                firstTriangle.emplace(undirected, t);
            } else {
                connected.unite(t, found->second);
            }
        }
    }
    topology.edges = firstTriangle.size();
    for (const auto& entry : firstTriangle) {
        const vtkIdType a = static_cast<vtkIdType>(entry.first >> 32);
        const vtkIdType b = static_cast<vtkIdType>(entry.first & 0xffffffffu);
        const auto forward = directed.find(edge_key(a, b));
        const auto backward = directed.find(edge_key(b, a));
        const bool once = forward != directed.end() && forward->second == 1 && backward != directed.end() &&
                          backward->second == 1;
        if (!once) ++topology.offendingEdges;
    }
    topology.closed = topology.offendingEdges == 0;

    // Components, and each one's enclosed volume (relative to the bounds' centre, which
    // leaves a closed surface's volume unchanged and keeps the sums small).
    std::unordered_map<std::size_t, std::size_t> componentOfRoot;
    std::vector<std::size_t> triangleComponent(topology.triangles.size());
    for (std::size_t t = 0; t < topology.triangles.size(); ++t) {
        const std::size_t root = connected.find(t);
        const auto inserted = componentOfRoot.emplace(root, componentOfRoot.size());
        triangleComponent[t] = inserted.first->second;
    }
    topology.components = componentOfRoot.size();
    double bounds[6];
    surface.GetBounds(bounds);
    const Vec3 centre{0.5 * (bounds[0] + bounds[1]), 0.5 * (bounds[2] + bounds[3]), 0.5 * (bounds[4] + bounds[5])};
    std::vector<double> volume(topology.components, 0.0);
    for (std::size_t t = 0; t < topology.triangles.size(); ++t) {
        const auto& tri = topology.triangles[t];
        const Vec3 a = point_of(surface, tri[0]) - centre;
        const Vec3 b = point_of(surface, tri[1]) - centre;
        const Vec3 c = point_of(surface, tri[2]) - centre;
        volume[triangleComponent[t]] += dot(a, cross(b, c)) / 6.0;
        topology.area += 0.5 * norm(cross(b - a, c - a));
    }
    // Outward = positive enclosed volume. An open or inconsistently wound wall has no
    // outside, so nothing is flipped there.
    std::vector<bool> reversed(topology.components, false);
    for (std::size_t k = 0; k < topology.components; ++k) {
        reversed[k] = topology.closed && volume[k] < 0.0;
        if (reversed[k]) ++topology.componentsReversed;
        topology.enclosedVolume += reversed[k] ? -volume[k] : volume[k];
    }

    // Renderers may cull by winding: make each reversed component's triangles agree with its normals.
    for (std::size_t t = 0; t < topology.triangles.size(); ++t) {
        if (reversed[triangleComponent[t]]) std::swap(topology.triangles[t][1], topology.triangles[t][2]);
    }

    // Dual area vectors per node, as SU2 builds them (CPhysicalGeometry::SetBoundControlVolume).
    std::vector<double> cellSign(static_cast<std::size_t>(cells), 1.0);
    for (std::size_t t = 0; t < topology.triangles.size(); ++t) {
        if (reversed[triangleComponent[t]]) cellSign[triangleCell[t]] = -1.0;
    }
    topology.nodeArea.assign(static_cast<std::size_t>(points), Vec3{});
    for (vtkIdType cell = 0; cell < cells; ++cell) {
        vtkIdType count = 0;
        const vtkIdType* ids = nullptr;
        surface.GetCellPoints(cell, count, ids);
        std::vector<Vec3> corner(static_cast<std::size_t>(count));
        Vec3 centroid;
        for (vtkIdType k = 0; k < count; ++k) {
            corner[static_cast<std::size_t>(k)] = point_of(surface, ids[k]);
            centroid = centroid + corner[static_cast<std::size_t>(k)];
        }
        centroid = centroid * (1.0 / static_cast<double>(count));
        const double sign = cellSign[static_cast<std::size_t>(cell)];
        for (vtkIdType k = 0; k < count; ++k) {
            const Vec3& v = corner[static_cast<std::size_t>(k)];
            const Vec3 next = 0.5 * (v + corner[static_cast<std::size_t>((k + 1) % count)]);
            const Vec3 previous = 0.5 * (v + corner[static_cast<std::size_t>((k + count - 1) % count)]);
            // Vector area of the quadrilateral (v, next, centroid, previous).
            const Vec3 dual = 0.5 * cross(centroid - v, previous - next);
            Vec3& sum = topology.nodeArea[static_cast<std::size_t>(ids[k])];
            sum = sum + sign * dual;
        }
    }
    return topology;
}

} // namespace aero
