#include <doctest/doctest.h>

#include <cmath>
#include <limits>
#include <string>

#include "meshing/mesh_plan.hpp"
#include "meshing_test_support.hpp"

using namespace aero;
using namespace meshing_test;

TEST_CASE("plan values for the tested wing") {
    const Case value = tracer_case();
    const DomainInfo domain = wing_domain(value);
    const MeshPlan plan = plan_mesh(domain, value, 8);
    CHECK(plan.referenceLength == doctest::Approx(1.0));
    CHECK(plan.wallSize == doctest::Approx(0.03));
    CHECK(plan.farSize == doctest::Approx(2.0));
    CHECK(plan.growthRate == doctest::Approx(1.3));
    CHECK(plan.distMin == doctest::Approx(0.02));               // recipe: 0.02
    CHECK(plan.distMax == doctest::Approx(0.02 + 1.97 / 0.3));  // 6.5867; recipe: 6.0 (see below)
    CHECK(plan.distMax == doctest::Approx(6.586667).epsilon(1e-6));
    // The box is the domain's.
    CHECK(plan.boxMin.x == domain.boxMin.x);
    CHECK(plan.boxMax.z == domain.boxMax.z);
    // Wake with the default length 2: x from 1 - 0.2 to 1 + 2, y +-(2 + 0.3), z +-(0.06 + 0.5).
    REQUIRE(plan.wake.enabled);
    CHECK(plan.wake.min.x == doctest::Approx(0.8));  // recipe: 0.8
    CHECK(plan.wake.max.x == doctest::Approx(3.0));
    CHECK(plan.wake.min.y == doctest::Approx(-2.3));  // recipe: -2.3
    CHECK(plan.wake.max.y == doctest::Approx(2.3));
    CHECK(plan.wake.min.z == doctest::Approx(-0.56));  // recipe: -0.6, measured from the chord line
    CHECK(plan.wake.max.z == doctest::Approx(0.56));
    CHECK(plan.wake.size == doctest::Approx(0.12));      // recipe: 0.12
    CHECK(plan.wake.thickness == doctest::Approx(1.5));  // recipe: 1.5
    CHECK(plan.threads == 8);
    CHECK(plan.optimize);
    CHECK(plan.remeshSurface);
    CHECK(plan.featureAngleDeg == 40.0);
}

TEST_CASE("the rules give the recipe's numbers where they can") {
    // The recipe's wake ends 8 chords behind the leading edge: wake length 7. Its DistMax
    // 6.0 corresponds to a growth rate of 1 + 1.97 / 5.98 = 1.3294.
    Case value = tracer_case();
    value.mesh.wake.length = 7.0;
    value.mesh.growthRate = 1.0 + 1.97 / 5.98;
    const MeshPlan plan = plan_mesh(wing_domain(value), value, 8);
    CHECK(plan.wake.max.x == doctest::Approx(8.0));
    CHECK(plan.distMax == doctest::Approx(6.0).epsilon(1e-12));
}

TEST_CASE("sizes scale with the reference length") {
    // Auto: L = the body's x extent, 2.5.
    Case value = default_case();  // draft sizes: 0.04 / 3.0, wake 0.2 x L, length 2 x X extent
    const double body[6] = {1.0, 3.5, -1.0, 1.0, -0.2, 0.2};
    const DomainInfo domain = compute_domain(body, 1.0, 5.0, value);
    MeshPlan plan = plan_mesh(domain, value, 0);
    CHECK(plan.referenceLength == doctest::Approx(2.5));
    CHECK(plan.wallSize == doctest::Approx(0.1));
    CHECK(plan.farSize == doctest::Approx(7.5));
    CHECK(plan.distMin == doctest::Approx(0.1 * 2.0 / 3.0));
    CHECK(plan.distMax == doctest::Approx(0.1 * 2.0 / 3.0 + 7.4 / 0.3));
    CHECK(plan.wake.min.x == doctest::Approx(3.5 - 0.5));
    CHECK(plan.wake.max.x == doctest::Approx(3.5 + 5.0));
    CHECK(plan.wake.min.y == doctest::Approx(-1.0 - 0.75));
    CHECK(plan.wake.max.y == doctest::Approx(1.0 + 0.75));
    CHECK(plan.wake.min.z == doctest::Approx(-0.2 - 1.25));
    CHECK(plan.wake.max.z == doctest::Approx(0.2 + 1.25));
    CHECK(plan.wake.size == doctest::Approx(0.5));
    CHECK(plan.wake.thickness == doctest::Approx(3.75));

    // Manual: L is the case's reference length; the wake's x range still follows the body.
    value = tracer_case();
    value.reference.mode = ReferenceMode::Manual;
    value.reference.length = 0.5;
    plan = plan_mesh(wing_domain(value), value, 0);
    CHECK(plan.referenceLength == doctest::Approx(0.5));
    CHECK(plan.wallSize == doctest::Approx(0.015));
    CHECK(plan.farSize == doctest::Approx(1.0));
    CHECK(plan.wake.size == doctest::Approx(0.06));
    CHECK(plan.wake.min.x == doctest::Approx(0.8));
    CHECK(plan.wake.max.x == doctest::Approx(3.0));
    CHECK(plan.wake.max.y == doctest::Approx(2.15));
    CHECK(plan.wake.max.z == doctest::Approx(0.31));
    CHECK(plan.wake.thickness == doctest::Approx(0.75));
}

TEST_CASE("thread count: the case's, else the tools', else 4") {
    Case value = tracer_case();
    const DomainInfo domain = wing_domain(value);
    CHECK(plan_mesh(domain, value, 8).threads == 8);
    CHECK(plan_mesh(domain, value, 0).threads == 4);
    CHECK(plan_mesh(domain, value, -3).threads == 4);
    value.mesh.threads = 6;
    CHECK(plan_mesh(domain, value, 8).threads == 6);
    CHECK(plan_mesh(domain, value, 0).threads == 6);
}

TEST_CASE("wake, optimisation and surface mode follow the case") {
    Case value = tracer_case();
    value.mesh.wake.enabled = false;
    value.mesh.wake.size = 0.0;  // unused without the wake
    value.mesh.optimize = false;
    value.mesh.remeshSurface = false;
    const MeshPlan plan = plan_mesh(wing_domain(value), value, 0);
    CHECK_FALSE(plan.wake.enabled);
    CHECK_FALSE(plan.optimize);
    CHECK_FALSE(plan.remeshSurface);
    const json j = plan_to_json(plan);
    CHECK(j["wake"] == json::parse(R"({"enabled":false})"));
}

TEST_CASE("settings the rules cannot use") {
    const auto failure = [](const Case& value) {
        return failure_of([&] { plan_mesh(wing_domain(value), value, 0); });
    };
    Case value = tracer_case();
    value.mesh.surfaceSize = 0.0;
    Failure f = failure(value);
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.mesh.surfaceSize"));

    value = tracer_case();
    value.mesh.farSize = 0.03;  // equal to the surface size
    f = failure(value);
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.mesh.farSize"));

    value = tracer_case();
    value.mesh.growthRate = 1.0;
    f = failure(value);
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.mesh.growthRate"));
    value.mesh.growthRate = std::numeric_limits<double>::quiet_NaN();
    CHECK(failure(value).code == AERO_ERR_INVALID_CASE);

    value = tracer_case();
    value.mesh.wake.length = 0.0;
    f = failure(value);
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(contains(f.message, "case.mesh.wake"));

    DomainInfo noLength = wing_domain(tracer_case());
    noLength.reference.length = 0.0;
    CHECK(failure_of([&] { plan_mesh(noLength, tracer_case(), 0); }).code == AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("plan JSON lists the absolute sizes and the unused settings") {
    const Case value = tracer_case();
    const json j = plan_to_json(plan_mesh(wing_domain(value), value, 8));
    std::string keys;
    for (const auto& item : j.items()) keys += item.key() + ",";
    CHECK(keys ==
          "referenceLength,wallSize,farSize,growthRate,distMin,distMax,box,wake,threads,optimize,remeshSurface,"
          "featureAngleDeg,unusedSettings,");
    CHECK(j["wallSize"].get<double>() == doctest::Approx(0.03));
    CHECK(j["distMax"].get<double>() == doctest::Approx(6.586667).epsilon(1e-6));
    CHECK(j["box"]["min"][0].get<double>() == doctest::Approx(-20.0));
    CHECK(j["box"]["max"][1].get<double>() == doctest::Approx(22.0));
    CHECK(j["wake"]["enabled"] == true);
    CHECK(j["wake"]["min"][0].get<double>() == doctest::Approx(0.8));
    CHECK(j["wake"]["max"][2].get<double>() == doctest::Approx(0.56));
    CHECK(j["wake"]["size"].get<double>() == doctest::Approx(0.12));
    CHECK(j["wake"]["thickness"].get<double>() == doctest::Approx(1.5));
    CHECK(j["threads"] == 8);
    CHECK(j["optimize"] == true);
    CHECK(j["remeshSurface"] == true);
    CHECK(j["featureAngleDeg"] == 40.0);
    REQUIRE(j["unusedSettings"].size() == 2);
    CHECK(j["unusedSettings"][0]["path"] == "case.mesh.minSize");
    CHECK(j["unusedSettings"][1]["path"] == "case.mesh.curvatureElements");
    CHECK_FALSE(j["unusedSettings"][0]["reason"].get<std::string>().empty());
    CHECK_FALSE(j["unusedSettings"][1]["reason"].get<std::string>().empty());
}

namespace {

struct SweepRow {
    double wall, wake, far;           // lc_wall, lc_wake, lc_far (chords)
    long long wallTriangles, tets, nodes;  // measured, gmsh.md section 3.3
    long long triangles, cells, estimatedNodes;  // expected estimate (independent Python computation)
    double ratio;                     // estimated cells / measured tets
};

// gmsh.md section 3.3, measured with the recipe's wake box (x 0.8 .. 8, so wake length 7).
const SweepRow kSweep[] = {
    {0.04, 0.16, 2.0, 12486, 103045, 20586, 12468, 105977, 20780, 1.0285},
    {0.03, 0.12, 2.0, 21948, 195643, 38025, 22165, 188403, 36942, 0.9630},
    {0.025, 0.12, 2.0, 31526, 239498, 47609, 31918, 271300, 53196, 1.1328},
    {0.02, 0.10, 2.0, 49170, 391170, 76669, 49871, 423907, 83119, 1.0837},
    {0.015, 0.08, 2.0, 86994, 737388, 142257, 88660, 753612, 147767, 1.0220},
    {0.03, 0.12, 1.0, 22156, 380825, 68972, 22165, 328029, 64319, 0.8614},
    {0.03, 0.12, 4.0, 21818, 128983, 27318, 22165, 108209, 21217, 0.8389},
};

json sweep_estimate(const SweepRow& row, bool wake) {
    Case value = tracer_case();
    value.mesh.surfaceSize = row.wall;
    value.mesh.farSize = row.far;
    value.mesh.wake.size = row.wake;
    value.mesh.wake.length = 7.0;
    value.mesh.wake.enabled = wake;
    return mesh_estimate(plan_mesh(wing_domain(value), value, 8), kWingWettedArea);
}

} // namespace

TEST_CASE("estimate against the measured size sweep, all seven rows") {
    for (const SweepRow& row : kSweep) {
        CAPTURE(row.wall);
        CAPTURE(row.far);
        const json e = sweep_estimate(row, true);
        CHECK(e["surfaceTriangles"].get<long long>() == row.triangles);
        CHECK(e["cells"].get<long long>() == row.cells);
        CHECK(e["nodes"].get<long long>() == row.estimatedNodes);
        const double triangles = e["surfaceTriangles"].get<double>();
        const double cells = e["cells"].get<double>();
        // Wall triangles within 2 %, cells within the specified factor 1.5 (in fact 0.84 to 1.13).
        CHECK(std::fabs(triangles / double(row.wallTriangles) - 1.0) < 0.02);
        CHECK(cells / double(row.tets) == doctest::Approx(row.ratio).epsilon(1e-3));
        CHECK(cells / double(row.tets) < 1.5);
        CHECK(cells / double(row.tets) > 1.0 / 1.5);
        CHECK(e["nodes"].get<double>() / double(row.nodes) < 1.5);
        CHECK(e["nodes"].get<double>() / double(row.nodes) > 1.0 / 1.5);
    }
}

TEST_CASE("estimate fields and their formulas") {
    const json e = sweep_estimate(kSweep[1], true);  // the recipe's sizes
    std::string keys;
    for (const auto& item : e.items()) keys += item.key() + ",";
    CHECK(keys == "surfaceTriangles,cells,nodes,memoryMB,meshSeconds,solveSecondsPerIteration,confidence,");
    CHECK(e["surfaceTriangles"].is_number_integer());
    CHECK(e["cells"].is_number_integer());
    CHECK(e["nodes"].is_number_integer());
    // From the unrounded 188403.0667 cells (Python).
    CHECK(e["memoryMB"].get<double>() == doctest::Approx(442.6046).epsilon(1e-6));
    CHECK(e["meshSeconds"].get<double>() == doctest::Approx(3.29705).epsilon(1e-5));
    CHECK(e["solveSecondsPerIteration"].get<double>() == doctest::Approx(0.207243).epsilon(1e-5));
    CHECK(e["confidence"] == "rough");
    // The memory rule against the solver's measured peak at 195,613 cells (VALIDATION.md: 0.46 GB).
    CHECK(160.0 + 1.5 * 195.613 == doctest::Approx(460.0).epsilon(0.02));
}

TEST_CASE("the estimate does not follow the wake settings (calibrated at the recipe's wake)") {
    // The 8.5 tetrahedra per wall triangle already contain the recipe's wake box; adding
    // a wake term would count it twice (see mesh_plan.cpp). Pinned so a change is deliberate.
    CHECK(sweep_estimate(kSweep[1], true) == sweep_estimate(kSweep[1], false));
}

TEST_CASE("estimate errors") {
    const Case value = tracer_case();
    const MeshPlan plan = plan_mesh(wing_domain(value), value, 8);
    CHECK(failure_of([&] { mesh_estimate(plan, 0.0); }).code == AERO_ERR_GEOMETRY);
    CHECK(failure_of([&] { mesh_estimate(plan, std::numeric_limits<double>::quiet_NaN()); }).code ==
          AERO_ERR_GEOMETRY);
    Case tiny = tracer_case();
    tiny.mesh.surfaceSize = 1e-9;  // 2e19 wall triangles
    Failure f = failure_of([&] { mesh_estimate(plan_mesh(wing_domain(tiny), tiny, 8), kWingWettedArea); });
    CHECK(f.code == AERO_ERR_UNSUPPORTED);
    CHECK(contains(f.message, "unrealistically large"));
    CHECK(failure_of([&] { mesh_estimate(MeshPlan{}, kWingWettedArea); }).code == AERO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("require_meshable fails with the first validation error") {
    CHECK_NOTHROW(require_meshable(tracer_case()));
    Case value = tracer_case();
    value.mesh.growthRate = 1.0;
    Failure f = failure_of([&] { require_meshable(value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(f.message == "The growth rate must be greater than 1 and at most 2.");
    value = tracer_case();
    value.mesh.boundaryLayer.enabled = true;
    f = failure_of([&] { require_meshable(value); });
    CHECK(f.code == AERO_ERR_INVALID_CASE);
    CHECK(f.message == "Boundary-layer prism layers are not available yet.");
}
