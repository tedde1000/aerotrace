// The placed surface: bounds and silhouette areas in the wind frame.

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>
#include <vector>

#include "geometry/surface_topology.hpp"
#include "geometry/trimesh.hpp"

namespace aero {

namespace {

struct Point2 {
    double u = 0.0;
    double v = 0.0;
};

Point2 project(const Vec3& p, ProjectionAxis axis) {
    switch (axis) {
    case ProjectionAxis::X: return {p.y, p.z};
    case ProjectionAxis::Y: return {p.z, p.x};
    case ProjectionAxis::Z: return {p.x, p.y};
    }
    return {p.x, p.y};
}

/// Silhouette sampled on rows: the row lines run through the centres of `rows`
/// equal strips across the v extent; on each line the covered length is the exact
/// union of the triangles' intervals; the area is the strip height times the sum.
class Silhouette {
public:
    Silhouette(double v0, double height, std::size_t rows) : v0_(v0), height_(height), intervals_(rows) {}

    void add_triangle(const Point2& a, const Point2& b, const Point2& c) {
        const double twiceArea = (b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v);
        if (twiceArea == 0.0) return;  // edge-on: no area
        const double rows = static_cast<double>(intervals_.size());
        const double vmin = std::min({a.v, b.v, c.v});
        const double vmax = std::max({a.v, b.v, c.v});
        const double firstRow = std::max(0.0, std::ceil((vmin - v0_) / height_ - 0.5));
        const double lastRow = std::min(rows - 1.0, std::floor((vmax - v0_) / height_ - 0.5));
        for (double row = firstRow; row <= lastRow; row += 1.0) {
            const double vc = v0_ + (row + 0.5) * height_;
            double umin = std::numeric_limits<double>::infinity();
            double umax = -umin;
            const Point2* corners[3] = {&a, &b, &c};
            for (int k = 0; k < 3; ++k) {
                const Point2& p = *corners[k];
                const Point2& q = *corners[(k + 1) % 3];
                if ((p.v > vc && q.v > vc) || (p.v < vc && q.v < vc)) continue;
                if (p.v == q.v) {
                    umin = std::min({umin, p.u, q.u});
                    umax = std::max({umax, p.u, q.u});
                } else {
                    const double u = p.u + (vc - p.v) / (q.v - p.v) * (q.u - p.u);
                    umin = std::min(umin, u);
                    umax = std::max(umax, u);
                }
            }
            if (umin < umax) intervals_[static_cast<std::size_t>(row)].emplace_back(umin, umax);
        }
    }

    double area() {
        double length = 0.0;
        for (auto& row : intervals_) {
            std::sort(row.begin(), row.end());
            double start = 0.0, end = 0.0;
            bool open = false;
            for (const auto& [u0, u1] : row) {
                if (open && u0 <= end) {
                    end = std::max(end, u1);
                    continue;
                }
                if (open) length += end - start;
                start = u0;
                end = u1;
                open = true;
            }
            if (open) length += end - start;
        }
        return length * height_;
    }

private:
    double v0_, height_;
    std::vector<std::vector<std::pair<double, double>>> intervals_;
};

} // namespace

void placed_bounds(const TriMesh& mesh, const Mat4& placement, double outBounds[6]) {
    for (int k = 0; k < 6; ++k) outBounds[k] = 0.0;
    for (std::size_t i = 0; i < mesh.vertex_count(); ++i) {
        const Vec3 p = placement.transform_point(geometry_detail::vertex_of(mesh, static_cast<std::uint32_t>(i)));
        const double c[3] = {p.x, p.y, p.z};
        for (int k = 0; k < 3; ++k) {
            outBounds[2 * k] = i == 0 ? c[k] : std::min(outBounds[2 * k], c[k]);
            outBounds[2 * k + 1] = i == 0 ? c[k] : std::max(outBounds[2 * k + 1], c[k]);
        }
    }
}

double projected_area(const TriMesh& mesh, const Mat4& placement, ProjectionAxis axis) {
    constexpr double kRows = 4096.0;
    if (mesh.vertex_count() == 0 || mesh.triangle_count() == 0) return 0.0;

    std::vector<Point2> points(mesh.vertex_count());
    double lo[2] = {0.0, 0.0}, hi[2] = {0.0, 0.0};
    for (std::size_t i = 0; i < points.size(); ++i) {
        points[i] = project(placement.transform_point(geometry_detail::vertex_of(mesh, static_cast<std::uint32_t>(i))),
                            axis);
        lo[0] = i == 0 ? points[i].u : std::min(lo[0], points[i].u);
        hi[0] = i == 0 ? points[i].u : std::max(hi[0], points[i].u);
        lo[1] = i == 0 ? points[i].v : std::min(lo[1], points[i].v);
        hi[1] = i == 0 ? points[i].v : std::max(hi[1], points[i].v);
    }
    const double extentU = hi[0] - lo[0];
    const double extentV = hi[1] - lo[1];
    if (!(extentU > 0.0) || !(extentV > 0.0)) return 0.0;

    // Rows across the shorter extent, so thin outlines get the finest sampling.
    const bool transpose = extentV > extentU;
    if (transpose) {
        for (Point2& p : points) std::swap(p.u, p.v);
    }
    const double v0 = transpose ? lo[0] : lo[1];
    const double height = std::min(extentU, extentV) / kRows;
    Silhouette silhouette(v0, height, static_cast<std::size_t>(kRows));
    for (std::size_t t = 0; t < mesh.triangle_count(); ++t) {
        silhouette.add_triangle(points[mesh.triangles[3 * t]], points[mesh.triangles[3 * t + 1]],
                                points[mesh.triangles[3 * t + 2]]);
    }
    return silhouette.area();
}

} // namespace aero
