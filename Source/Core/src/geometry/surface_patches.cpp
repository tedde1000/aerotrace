#include "geometry/surface_patches.hpp"

#include <algorithm>
#include <cmath>
#include <numeric>

#include "geometry/surface_topology.hpp"

namespace aero::geometry_detail {

namespace {

constexpr int kSplitRounds = 3;

/// Labels connected groups of triangles that share a non-sharp manifold edge and have
/// the same key. Labels are numbered in order of each group's lowest triangle index.
std::size_t flood_fill(const EdgeTable& table, const std::vector<char>& sharp,
                       const std::vector<std::size_t>& key, std::vector<std::size_t>& label) {
    const std::size_t count = key.size();
    label.assign(count, kNone);
    std::size_t labels = 0;
    std::vector<std::size_t> stack;
    for (std::size_t seed = 0; seed < count; ++seed) {
        if (label[seed] != kNone) continue;
        label[seed] = labels;
        stack.push_back(seed);
        while (!stack.empty()) {
            const std::size_t t = stack.back();
            stack.pop_back();
            for (int c = 0; c < 3; ++c) {
                const std::size_t e = table.edgeOf[t * 3 + static_cast<std::size_t>(c)];
                if (e == kNone || sharp[e]) continue;
                const std::size_t other = neighbour(table, t, c);
                if (other == kNone || label[other] != kNone || key[other] != key[t]) continue;
                label[other] = labels;
                stack.push_back(other);
            }
        }
        ++labels;
    }
    return labels;
}

/// Regions that must be split: a sharp edge inside them, or no border edge at all.
std::vector<char> unacceptable_regions(const EdgeTable& table, const std::vector<char>& sharp,
                                       const std::vector<std::size_t>& label, std::size_t regions) {
    std::vector<char> innerSharp(regions, 0), border(regions, 0);
    for (std::size_t e = 0; e < table.edges.size(); ++e) {
        const EdgeInfo& edge = table.edges[e];
        if (edge.count != 2) {
            for (std::size_t k = 0; k < edge.count; ++k) border[label[table.uses[edge.first + k].triangle]] = 1;
            continue;
        }
        const std::size_t a = label[table.uses[edge.first].triangle];
        const std::size_t b = label[table.uses[edge.first + 1].triangle];
        if (a == b) {
            if (sharp[e]) innerSharp[a] = 1;
        } else {
            border[a] = border[b] = 1;
        }
    }
    std::vector<char> split(regions, 0);
    for (std::size_t r = 0; r < regions; ++r) split[r] = innerSharp[r] || !border[r];
    return split;
}

/// Principal axis of the area-weighted covariance of each region's normals.
std::vector<Vec3> normal_axes(const std::vector<Vec3>& normal, const std::vector<double>& area,
                              const std::vector<std::size_t>& label, std::size_t regions) {
    std::vector<double> total(regions, 0.0);
    std::vector<Vec3> mean(regions);
    for (std::size_t t = 0; t < normal.size(); ++t) {
        total[label[t]] += area[t];
        mean[label[t]] = mean[label[t]] + normal[t] * area[t];
    }
    for (std::size_t r = 0; r < regions; ++r) mean[r] = mean[r] * (1.0 / total[r]);
    std::vector<std::array<double, 9>> covariance(regions, std::array<double, 9>{});
    for (std::size_t t = 0; t < normal.size(); ++t) {
        const Vec3 d = normal[t] - mean[label[t]];
        const double c[3] = {d.x, d.y, d.z};
        std::array<double, 9>& m = covariance[label[t]];
        for (std::size_t i = 0; i < 3; ++i) {
            for (std::size_t j = 0; j < 3; ++j) m[i * 3 + j] += area[t] * c[i] * c[j] / total[label[t]];
        }
    }
    std::vector<Vec3> axes(regions);
    for (std::size_t r = 0; r < regions; ++r) axes[r] = principal_axis(covariance[r]);
    return axes;
}

} // namespace

Vec3 principal_axis(const std::array<double, 9>& matrix) {
    double a[3][3], v[3][3] = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) a[i][j] = matrix[static_cast<std::size_t>(i * 3 + j)];
    }
    const double scale = std::fabs(a[0][0]) + std::fabs(a[1][1]) + std::fabs(a[2][2]) +
                         std::fabs(a[0][1]) + std::fabs(a[0][2]) + std::fabs(a[1][2]);
    for (int sweep = 0; sweep < 50; ++sweep) {
        const double off = std::fabs(a[0][1]) + std::fabs(a[0][2]) + std::fabs(a[1][2]);
        if (off <= 1e-15 * scale) break;
        for (const auto& [p, q] : {std::pair<int, int>{0, 1}, {0, 2}, {1, 2}}) {
            if (a[p][q] == 0.0) continue;
            // Rotation in the (p, q) plane that zeroes a[p][q] (Numerical Recipes, jacobi).
            const double theta = (a[q][q] - a[p][p]) / (2.0 * a[p][q]);
            const double t = (theta >= 0.0 ? 1.0 : -1.0) / (std::fabs(theta) + std::sqrt(theta * theta + 1.0));
            const double c = 1.0 / std::sqrt(t * t + 1.0);
            const double s = t * c;
            for (int k = 0; k < 3; ++k) {
                const double kp = a[k][p], kq = a[k][q];
                a[k][p] = c * kp - s * kq;
                a[k][q] = s * kp + c * kq;
            }
            for (int k = 0; k < 3; ++k) {
                const double pk = a[p][k], qk = a[q][k];
                a[p][k] = c * pk - s * qk;
                a[q][k] = s * pk + c * qk;
            }
            for (int k = 0; k < 3; ++k) {
                const double kp = v[k][p], kq = v[k][q];
                v[k][p] = c * kp - s * kq;
                v[k][q] = s * kp + c * kq;
            }
        }
    }
    int largest = 0;
    for (int k = 1; k < 3; ++k) {
        if (a[k][k] > a[largest][largest]) largest = k;
    }
    return normalized(Vec3{v[0][largest], v[1][largest], v[2][largest]});
}

PatchPartition feature_patches(const TriMesh& surface, double featureAngleDeg) {
    const std::size_t count = surface.triangle_count();
    std::vector<std::size_t> all(count);
    std::iota(all.begin(), all.end(), std::size_t{0});
    const EdgeTable table = build_edge_table(surface, all);

    std::vector<Vec3> normal(count);
    std::vector<double> area(count);
    for (std::size_t t = 0; t < count; ++t) {
        const Vec3 twice = area_vector(surface, t);
        area[t] = 0.5 * norm(twice);
        normal[t] = normalized(twice);
    }

    PatchPartition out;
    const double cosFeature = std::cos(deg_to_rad(featureAngleDeg));
    std::vector<char> sharp(table.edges.size(), 0);
    for (std::size_t e = 0; e < table.edges.size(); ++e) {
        const EdgeInfo& edge = table.edges[e];
        if (edge.count != 2) continue;
        const Vec3& n0 = normal[table.uses[edge.first].triangle];
        const Vec3& n1 = normal[table.uses[edge.first + 1].triangle];
        if (dot(n0, n1) < cosFeature) {
            sharp[e] = 1;
            ++out.sharpEdges;
        }
    }

    std::vector<std::size_t> key(count, 0), label;
    std::size_t regions = flood_fill(table, sharp, key, label);
    for (int round = 0; round < kSplitRounds; ++round) {
        const std::vector<char> split = unacceptable_regions(table, sharp, label, regions);
        if (std::find(split.begin(), split.end(), 1) == split.end()) break;
        const std::vector<Vec3> axes = normal_axes(normal, area, label, regions);
        for (std::size_t t = 0; t < count; ++t) {
            const bool negativeHalf = split[label[t]] && dot(normal[t], axes[label[t]]) <= 0.0;
            key[t] = 2 * label[t] + (negativeHalf ? 1 : 0);
        }
        regions = flood_fill(table, sharp, key, label);
    }

    // Number the patches by decreasing area; equal areas keep their order.
    std::vector<double> regionArea(regions, 0.0);
    for (std::size_t t = 0; t < count; ++t) regionArea[label[t]] += area[t];
    std::vector<std::size_t> order(regions);
    std::iota(order.begin(), order.end(), std::size_t{0});
    std::stable_sort(order.begin(), order.end(),
                     [&](std::size_t a, std::size_t b) { return regionArea[a] > regionArea[b]; });
    std::vector<std::size_t> rank(regions);
    for (std::size_t i = 0; i < regions; ++i) rank[order[i]] = i;

    out.patches = regions;
    out.patchOf.resize(count);
    for (std::size_t t = 0; t < count; ++t) out.patchOf[t] = rank[label[t]];
    for (std::size_t e = 0; e < table.edges.size(); ++e) {
        if (!sharp[e]) continue;
        const EdgeInfo& edge = table.edges[e];
        if (out.patchOf[table.uses[edge.first].triangle] == out.patchOf[table.uses[edge.first + 1].triangle]) {
            ++out.unresolvedSharpEdges;
        }
    }
    return out;
}

} // namespace aero::geometry_detail
