#include "geometry/weld.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <unordered_map>

#include "common/error.hpp"

namespace aero::geometry_detail {

namespace {

constexpr std::uint32_t kUnset = std::numeric_limits<std::uint32_t>::max();

std::uint64_t mix(std::uint64_t h, std::uint64_t value) {
    h ^= value + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
    return h;
}

struct Triple {
    std::uint64_t a = 0, b = 0, c = 0;
    bool operator==(const Triple& o) const { return a == o.a && b == o.b && c == o.c; }
};

struct TripleHash {
    std::size_t operator()(const Triple& t) const {
        return static_cast<std::size_t>(mix(mix(mix(0, t.a), t.b), t.c));
    }
};

std::uint64_t bits_of(double value) {
    if (value == 0.0) value = 0.0;  // -0 and +0 are the same position
    std::uint64_t bits = 0;
    std::memcpy(&bits, &value, sizeof bits);
    return bits;
}

Triple exact_key(const double* p) { return {bits_of(p[0]), bits_of(p[1]), bits_of(p[2])}; }

std::int64_t cell_index(double coordinate, double cell) {
    return static_cast<std::int64_t>(std::floor(coordinate / cell));
}

Triple cell_key(std::int64_t i, std::int64_t j, std::int64_t k) {
    return {static_cast<std::uint64_t>(i), static_cast<std::uint64_t>(j), static_cast<std::uint64_t>(k)};
}

struct UsedBox {
    double lo[3] = {0.0, 0.0, 0.0};
    double hi[3] = {0.0, 0.0, 0.0};
};

UsedBox used_box(const std::vector<double>& points, const std::vector<std::size_t>& triangles) {
    UsedBox box;
    bool first = true;
    for (const std::size_t raw : triangles) {
        const double* p = &points[raw * 3];
        for (std::size_t k = 0; k < 3; ++k) {
            if (!std::isfinite(p[k])) {
                fail(AERO_ERR_FORMAT, "The file contains a vertex with a coordinate that is not a finite "
                                      "number, so the surface cannot be used.");
            }
            box.lo[k] = first ? p[k] : std::min(box.lo[k], p[k]);
            box.hi[k] = first ? p[k] : std::max(box.hi[k], p[k]);
        }
        first = false;
    }
    return box;
}

} // namespace

WeldResult weld_vertices(const std::vector<double>& points, const std::vector<std::size_t>& triangles,
                         double requestedTolerance) {
    if (std::isnan(requestedTolerance) || requestedTolerance < 0.0) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The weld tolerance must be zero (automatic) or a positive length.");
    }
    const UsedBox box = used_box(points, triangles);
    double diagonal2 = 0.0;
    double reach = 0.0;  // largest coordinate magnitude, sets the smallest usable cell
    for (std::size_t k = 0; k < 3; ++k) {
        diagonal2 += (box.hi[k] - box.lo[k]) * (box.hi[k] - box.lo[k]);
        reach = std::max({reach, std::fabs(box.lo[k]), std::fabs(box.hi[k])});
    }

    WeldResult out;
    out.tolerance = requestedTolerance > 0.0 ? requestedTolerance : 1e-9 * std::sqrt(diagonal2);
    // Cells at least as large as the tolerance (so 27 cells hold every candidate) and
    // large enough that cell indices stay far from integer overflow.
    const double cell = std::max({out.tolerance, 1e-12 * reach, std::numeric_limits<double>::min()});
    const double tolerance2 = out.tolerance * out.tolerance;

    std::unordered_map<Triple, std::uint32_t, TripleHash> exact;
    std::unordered_map<Triple, std::vector<std::uint32_t>, TripleHash> grid;
    std::vector<std::uint32_t> remap(points.size() / 3, kUnset);
    out.triangles.reserve(triangles.size());

    for (const std::size_t raw : triangles) {
        if (remap[raw] == kUnset) {
            const double* p = &points[raw * 3];
            const Triple key = exact_key(p);
            const auto found = exact.find(key);
            if (found != exact.end()) {
                remap[raw] = found->second;
            } else {
                const std::int64_t ci = cell_index(p[0], cell);
                const std::int64_t cj = cell_index(p[1], cell);
                const std::int64_t ck = cell_index(p[2], cell);
                std::uint32_t nearest = kUnset;
                double nearest2 = tolerance2;
                if (out.tolerance > 0.0) {
                    for (std::int64_t di = -1; di <= 1; ++di) {
                        for (std::int64_t dj = -1; dj <= 1; ++dj) {
                            for (std::int64_t dk = -1; dk <= 1; ++dk) {
                                const auto bucket = grid.find(cell_key(ci + di, cj + dj, ck + dk));
                                if (bucket == grid.end()) continue;
                                for (const std::uint32_t candidate : bucket->second) {
                                    const double* q = &out.points[static_cast<std::size_t>(candidate) * 3];
                                    const double d2 = (p[0] - q[0]) * (p[0] - q[0]) +
                                                      (p[1] - q[1]) * (p[1] - q[1]) +
                                                      (p[2] - q[2]) * (p[2] - q[2]);
                                    if (d2 <= nearest2) {
                                        nearest = candidate;
                                        nearest2 = d2;
                                    }
                                }
                            }
                        }
                    }
                }
                if (nearest != kUnset) {
                    ++out.mergedWithinTolerance;
                } else {
                    if (out.points.size() / 3 >= kUnset) {
                        fail(AERO_ERR_UNSUPPORTED, "The surface has more than 4,294,967,294 vertices.");
                    }
                    nearest = static_cast<std::uint32_t>(out.points.size() / 3);
                    out.points.insert(out.points.end(), p, p + 3);
                    grid[cell_key(ci, cj, ck)].push_back(nearest);
                }
                exact.emplace(key, nearest);
                remap[raw] = nearest;
            }
        }
        out.triangles.push_back(remap[raw]);
    }
    return out;
}

} // namespace aero::geometry_detail
