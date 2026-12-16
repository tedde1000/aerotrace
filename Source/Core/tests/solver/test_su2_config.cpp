#include <doctest/doctest.h>

#include <cctype>
#include <clocale>
#include <cmath>
#include <set>
#include <string>

#include "common/files.hpp"
#include "common/math.hpp"
#include "common/text.hpp"
#include "solver/su2_config.hpp"
#include "solver_test_support.hpp"

using namespace aero;
using namespace solver_test;

namespace {

std::string config_for(const Case& value) { return su2_config(value, flow_state(value), "mesh.su2"); }

std::set<std::string> lines_of_file(const std::string& path) {
    std::set<std::string> lines;
    for (const std::string& line : split(read_file(path), '\n')) {
        if (!trim(line).empty()) lines.insert(std::string(trim(line)));
    }
    return lines;
}

bool is_plain_number(const std::string& token) {
    std::size_t i = 0;
    const auto digits = [&] {
        const std::size_t start = i;
        while (i < token.size() && token[i] >= '0' && token[i] <= '9') ++i;
        return i > start;
    };
    if (i < token.size() && (token[i] == '-' || token[i] == '+')) ++i;
    if (!digits()) return false;
    if (i < token.size() && token[i] == '.') {
        ++i;
        if (!digits()) return false;
    }
    if (i < token.size() && (token[i] == 'e' || token[i] == 'E')) {
        ++i;
        if (i < token.size() && (token[i] == '-' || token[i] == '+')) ++i;
        if (!digits()) return false;
    }
    return i == token.size();
}

} // namespace

TEST_CASE("the tracer case reproduces the configuration that ran in SU2 8.6.0") {
    const Case value = tracer_case();
    const auto ours = options_of(config_for(value));
    const auto tested = options_of(read_file(data_path("solver/wing_inc_euler.cfg")));

    // Differences the specification allows; OUTPUT_FILES drops SURFACE_CSV (no reader uses it).
    const std::set<std::string> allowed = {"MESH_FILENAME", "ITER", "MU_CONSTANT", "OUTPUT_FILES"};
    for (const auto& entry : tested) {
        const std::string& name = entry.first;
        const std::string& testedValue = entry.second;
        if (allowed.count(name) != 0) continue;
        INFO("option " << name << ": tested '" << testedValue << "'");
        REQUIRE(ours.count(name) == 1);
        CHECK(same_value(ours.at(name), testedValue));
    }
    for (const auto& entry : ours) {
        INFO("generated option " << entry.first << " is not in the tested file");
        CHECK(tested.count(entry.first) == 1);
    }
    CHECK(ours.at("MESH_FILENAME") == "mesh.su2");
    CHECK(ours.at("ITER") == "1000");
    CHECK(tested.at("OUTPUT_FILES") == "( RESTART, PARAVIEW, SURFACE_PARAVIEW, SURFACE_CSV )");
    CHECK(ours.at("OUTPUT_FILES") == "( RESTART, PARAVIEW, SURFACE_PARAVIEW )");
    // Sea-level ISA viscosity (Sutherland: 1.7894e-5 Pa s); the tracer file rounded it.
    CHECK(number(ours.at("MU_CONSTANT")) == doctest::Approx(1.7894e-5).epsilon(1e-4));
    CHECK(number(tested.at("MU_CONSTANT")) == doctest::Approx(number(ours.at("MU_CONSTANT"))).epsilon(5e-4));
    // The freestream components agree to the six decimals of the tested file.
    const std::vector<std::string> velocity = value_tokens(ours.at("INC_VELOCITY_INIT"));
    REQUIRE(velocity.size() == 3);
    CHECK(number(velocity[0]) == doctest::Approx(29.885840).epsilon(1e-7));
    CHECK(number(velocity[1]) == 0.0);
    CHECK(number(velocity[2]) == doctest::Approx(2.614672).epsilon(1e-6));
}

TEST_CASE("each option appears once") {
    for (Physics physics : {Physics::Inviscid, Physics::Laminar, Physics::RansSA, Physics::RansSST}) {
        Case value = tracer_case();
        value.solver.physics = physics;
        std::set<std::string> seen;
        for (const auto& option : option_lines(config_for(value))) {
            const std::string& name = option.first;
            INFO(std::string(to_string(physics)) << ": " << name);
            CHECK(seen.insert(name).second);
        }
    }
}

TEST_CASE("each physics model selects its SU2 solver, wall condition and outputs") {
    Case value = tracer_case();

    value.solver.physics = Physics::Inviscid;
    auto inviscid = options_of(config_for(value));
    CHECK(inviscid.at("SOLVER") == "INC_EULER");
    CHECK(inviscid.at("MARKER_EULER") == "( wall )");
    CHECK(inviscid.count("MARKER_HEATFLUX") == 0);
    CHECK(inviscid.count("KIND_TURB_MODEL") == 0);
    CHECK(inviscid.count("CONV_NUM_METHOD_TURB") == 0);
    CHECK(inviscid.at("VOLUME_OUTPUT") == "( COORDINATES, SOLUTION, PRIMITIVE )");

    value.solver.physics = Physics::Laminar;
    auto laminar = options_of(config_for(value));
    CHECK(laminar.at("SOLVER") == "INC_NAVIER_STOKES");
    CHECK(laminar.at("MARKER_HEATFLUX") == "( wall, 0.0 )");
    CHECK(laminar.count("MARKER_EULER") == 0);
    CHECK(laminar.count("KIND_TURB_MODEL") == 0);
    CHECK(laminar.count("CONV_NUM_METHOD_TURB") == 0);
    CHECK(laminar.count("FREESTREAM_NU_FACTOR") == 0);
    CHECK(laminar.at("VOLUME_OUTPUT") == "( COORDINATES, SOLUTION, PRIMITIVE, VORTEX_IDENTIFICATION )");
    CHECK(laminar.at("NUM_METHOD_GRAD") == "GREEN_GAUSS");  // RANS numerics only for RANS
    CHECK(laminar.at("LINEAR_SOLVER_ERROR") == "1E-2");

    value.solver.physics = Physics::RansSA;
    auto sa = options_of(config_for(value));
    const auto ransFile = options_of(read_file(data_path("solver/wing_inc_rans_sa.cfg")));
    for (const char* name : {"SOLVER", "KIND_TURB_MODEL", "FREESTREAM_NU_FACTOR", "MARKER_HEATFLUX", "NUM_METHOD_GRAD",
                             "LINEAR_SOLVER_ERROR",
                             "CONV_NUM_METHOD_TURB", "MUSCL_TURB", "TIME_DISCRE_TURB", "VISCOSITY_MODEL",
                             "MARKER_FAR", "HISTORY_OUTPUT", "VOLUME_OUTPUT"}) {
        INFO("RANS option " << name);
        REQUIRE(sa.count(name) == 1);
        CHECK(same_value(sa.at(name), ransFile.at(name)));
    }
    CHECK(sa.count("MARKER_EULER") == 0);

    value.solver.physics = Physics::RansSST;
    auto sst = options_of(config_for(value));
    CHECK(sst.at("SOLVER") == "INC_RANS");
    CHECK(sst.at("KIND_TURB_MODEL") == "SST");
    CHECK(sst.count("FREESTREAM_NU_FACTOR") == 0);  // a Spalart-Allmaras setting
    CHECK(sst.at("CONV_NUM_METHOD_TURB") == "SCALAR_UPWIND");
    CHECK(sst.at("VOLUME_OUTPUT") == laminar.at("VOLUME_OUTPUT"));
    CHECK(sst.at("NUM_METHOD_GRAD") == "WEIGHTED_LEAST_SQUARES");
    CHECK(sst.at("LINEAR_SOLVER_ERROR") == "1E-3");
}

TEST_CASE("numerics and convergence settings reach the configuration") {
    Case value = tracer_case();
    value.solver.iterations = 300;
    value.solver.outputEvery = 100;
    value.solver.convergence.residualReduction = 5.0;
    value.solver.numerics.secondOrder = false;
    value.solver.numerics.limiter = "none";
    value.solver.numerics.cflAdaptive = false;
    value.solver.numerics.cfl = 4.0;
    value.solver.numerics.linearIterations = 20;
    auto options = options_of(config_for(value));
    CHECK(options.at("ITER") == "300");
    CHECK(options.at("OUTPUT_WRT_FREQ") == "100");
    CHECK(options.at("CONV_RESIDUAL_MINVAL") == "-5");
    CHECK(options.at("MUSCL_FLOW") == "NO");
    CHECK(options.at("SLOPE_LIMITER_FLOW") == "NONE");
    CHECK(options.count("VENKAT_LIMITER_COEFF") == 0);
    CHECK(options.at("CFL_ADAPT") == "NO");
    CHECK(options.count("CFL_ADAPT_PARAM") == 0);
    CHECK(options.at("CFL_NUMBER") == "4");
    CHECK(options.at("LINEAR_SOLVER_ITER") == "20");

    value.solver.numerics.cflAdaptive = true;
    options = options_of(config_for(value));
    CHECK(options.at("CFL_ADAPT") == "YES");
    CHECK(options.at("CFL_ADAPT_PARAM") == "( 0.5, 1.2, 2, 80 )");

    // Second order and the limiter are independent switches.
    value.solver.numerics.secondOrder = true;
    value.solver.numerics.limiter = "none";
    options = options_of(config_for(value));
    CHECK(options.at("MUSCL_FLOW") == "YES");
    CHECK(options.at("SLOPE_LIMITER_FLOW") == "NONE");
    CHECK(options.count("VENKAT_LIMITER_COEFF") == 0);

    value.solver.numerics.secondOrder = false;
    value.solver.numerics.limiter = "venkatakrishnan";
    options = options_of(config_for(value));
    CHECK(options.at("MUSCL_FLOW") == "NO");
    CHECK(options.at("SLOPE_LIMITER_FLOW") == "VENKATAKRISHNAN");
    CHECK(options.at("VENKAT_LIMITER_COEFF") == "0.05");
}

TEST_CASE("a CFL number whose adaptive limit overflows is an invalid case") {
    Case value = tracer_case();
    value.solver.numerics.cfl = 1e307;  // validate_case only warns
    try {
        config_for(value);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_CASE);
        CHECK(std::string(e.what()).find("CFL number") != std::string::npos);
    }
    value.solver.numerics.cflAdaptive = false;
    CHECK(options_of(config_for(value)).at("CFL_NUMBER") == "1e+307");
}

TEST_CASE("air properties come from the resolved fluid, not from defaults") {
    Case value = tracer_case();
    value.fluid.altitude = 3000.0;  // US Standard Atmosphere 1976 at 3000 m: 268.66 K, 0.90926 kg/m^3
    auto options = options_of(config_for(value));
    CHECK(number(options.at("INC_DENSITY_INIT")) == doctest::Approx(0.90926).epsilon(1e-4));
    CHECK(number(options.at("INC_TEMPERATURE_INIT")) == doctest::Approx(268.66).epsilon(1e-4));
    CHECK(number(options.at("MU_CONSTANT")) == doctest::Approx(1.6938e-5).epsilon(5e-4));  // Sutherland
    const FlowState flow = flow_state(value);
    CHECK(number(options.at("INC_DENSITY_INIT")) == flow.air.density);
    CHECK(number(options.at("MU_CONSTANT")) == flow.air.dynamicViscosity);

    value.fluid.mode = FluidMode::Manual;
    value.fluid.temperature = 300.0;
    value.fluid.density = 1.1;
    value.fluid.pressure = 1.1 * 287.05287 * 300.0;  // consistent with the gas law
    value.fluid.dynamicViscosity = 1.85e-5;
    options = options_of(config_for(value));
    CHECK(options.at("INC_DENSITY_INIT") == "1.1");
    CHECK(options.at("INC_TEMPERATURE_INIT") == "300");
    CHECK(number(options.at("MU_CONSTANT")) == 1.85e-5);
}

TEST_CASE("every generated option name exists in SU2 8.6.0") {
    // Every active option line of Dependencies/src/SU2/config_template.cfg (NAME= or NAME =).
    std::set<std::string> known = lines_of_file(data_path("solver/su2-template-options.txt"));
    REQUIRE(known.size() == 744);
    CHECK(known.count("FREESTREAM_NU_FACTOR") == 0);  // in the source (CConfig.cpp), not in the template
    for (const std::string& name : lines_of_file(data_path("solver/su2-options-outside-template.txt"))) {
        known.insert(name);
    }
    for (Physics physics : {Physics::Inviscid, Physics::Laminar, Physics::RansSA, Physics::RansSST}) {
        for (bool variant : {false, true}) {
            Case value = tracer_case();
            value.solver.physics = physics;
            value.solver.numerics.secondOrder = variant;
            value.solver.numerics.cflAdaptive = variant;
            value.solver.numerics.limiter = variant ? "venkatakrishnan" : "none";
            for (const auto& option : option_lines(config_for(value))) {
                const std::string& name = option.first;
                INFO(std::string(to_string(physics)) << ": " << name);
                CHECK(known.count(name) == 1);
            }
        }
    }
}

TEST_CASE("numbers are written with a decimal point whatever the process locale") {
    Case value = tracer_case();
    value.flow.speed = 12.5;
    value.reference.area = 0.75;
    value.reference.momentOrigin = {0.125, -0.5, 0.0625};

    const char* current = std::setlocale(LC_NUMERIC, nullptr);
    const std::string saved = current != nullptr ? current : "C";
    const bool commaLocale = std::setlocale(LC_NUMERIC, "de_DE.UTF-8") != nullptr ||
                             std::setlocale(LC_NUMERIC, "de_DE") != nullptr;
    const std::string text = config_for(value);
    std::setlocale(LC_NUMERIC, saved.c_str());
    if (!commaLocale) MESSAGE("no comma-decimal locale installed: checked under the default locale only");

    const auto options = options_of(text);
    CHECK(options.at("REF_AREA") == "0.75");
    CHECK(options.at("REF_ORIGIN_MOMENT_X") == "0.125");
    CHECK(options.at("REF_ORIGIN_MOMENT_Y") == "-0.5");
    CHECK(options.at("REF_ORIGIN_MOMENT_Z") == "0.0625");
    CHECK(options.at("CFL_ADAPT_PARAM") == "( 0.5, 1.2, 5, 200 )");
    // SU2 lists separate items with ", ": a comma between two digits is a decimal comma.
    for (std::size_t i = 1; i + 1 < text.size(); ++i) {
        const bool decimalComma = text[i] == ',' && std::isdigit(static_cast<unsigned char>(text[i - 1])) &&
                                  std::isdigit(static_cast<unsigned char>(text[i + 1]));
        INFO("near: " << text.substr(i > 20 ? i - 20 : 0, 40));
        CHECK_FALSE(decimalComma);
    }
    for (const auto& option : options) {
        const std::string& name = option.first;
        const std::string& optionValue = option.second;
        if (name == "MESH_FILENAME") continue;
        for (const std::string& token : value_tokens(optionValue)) {
            if (token.find_first_of("0123456789") == std::string::npos) continue;
            if (std::string("+-.0123456789").find(token.front()) == std::string::npos) continue;  // SU2, ...
            INFO(name << " = " << optionValue);
            CHECK(is_plain_number(token));
        }
    }
}

TEST_CASE("an invalid case is refused with the first validation message") {
    Case value = tracer_case();
    value.solver.engine = "openfoam";
    std::string firstError;
    for (const Issue& issue : validate_case(value)) {
        if (issue.severity == Severity::Error && firstError.empty()) firstError = issue.message;
    }
    REQUIRE(firstError == "The only available solver engine is SU2.");
    try {
        config_for(value);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_CASE);
        CHECK(std::string(e.what()) == firstError);
    }
}

TEST_CASE("the header names AEROTRACE and the case; a line break in the name cannot add options") {
    Case value = tracer_case();
    value.name = "Wing\nITER= 5";
    const std::string text = config_for(value);
    CHECK(starts_with(text, "% AEROTRACE solver configuration for the case \"Wing ITER= 5\"."));
    CHECK(options_of(text).at("ITER") == "1000");

    CHECK_THROWS_AS(su2_config(tracer_case(), flow_state(tracer_case()), "my mesh.su2"), Error);
    CHECK_THROWS_AS(su2_config(tracer_case(), flow_state(tracer_case()), "../mesh.su2"), Error);
    CHECK_THROWS_AS(su2_config(tracer_case(), flow_state(tracer_case()), ""), Error);
}

TEST_CASE("SU2's incompressible axes from INC_VELOCITY_INIT are the case's only when alpha or beta is 0") {
    // Rewritten for D-032: SU2 derives its angles as atan(Vz/Vx) and atan(Vy/Vx) (CConfig.cpp), so the core
    // projects CL, CD and CSF itself whenever both are non-zero (tilt-as-flow-angle.md section 7).
    const auto su2_sideslip = [](const Case& value) {
        const std::vector<std::string> v = value_tokens(options_of(config_for(value)).at("INC_VELOCITY_INIT"));
        return std::atan(std::stod(v[1]) / std::stod(v[0])) * 180.0 / 3.14159265358979323846;
    };
    Case value = tracer_case();  // alpha 5, beta 0
    CHECK(su2_sideslip(value) == 0.0);
    value.flow.betaDeg = 5.0;  // with alpha 5: atan(tan 5 / cos 5) = 5.01902 deg
    CHECK(su2_sideslip(value) == doctest::Approx(5.01902).epsilon(1e-5));
    value.flow.alphaDeg = 0.0;  // without alpha the definitions agree
    CHECK(su2_sideslip(value) == doctest::Approx(5.0).epsilon(1e-12));
}
