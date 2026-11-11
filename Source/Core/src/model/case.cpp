#include "model/case.hpp"

#include <cmath>
#include <initializer_list>
#include <utility>

#include "common/text.hpp"

namespace aero {

// ================================================================ issues

namespace {
const char* severity_name(Severity severity) {
    switch (severity) {
        case Severity::Error: return "error";
        case Severity::Warning: return "warning";
        case Severity::Info: return "info";
    }
    return "error";
}
} // namespace

json issue_to_json(const Issue& issue) {
    json result = json::object();
    result["severity"] = severity_name(issue.severity);
    result["code"] = issue.code;
    result["path"] = issue.path;
    result["message"] = issue.message;
    return result;
}

json issues_to_json(const std::vector<Issue>& issues) {
    json list = json::array();
    int errors = 0;
    int warnings = 0;
    for (const Issue& issue : issues) {
        list.push_back(issue_to_json(issue));
        if (issue.severity == Severity::Error) ++errors;
        if (issue.severity == Severity::Warning) ++warnings;
    }
    json result = json::object();
    result["ok"] = (errors == 0);
    result["errors"] = errors;
    result["warnings"] = warnings;
    result["issues"] = std::move(list);
    return result;
}

bool has_errors(const std::vector<Issue>& issues) {
    for (const Issue& issue : issues) {
        if (issue.severity == Severity::Error) return true;
    }
    return false;
}

// ================================================================= enums

const char* to_string(Physics value) {
    switch (value) {
        case Physics::Inviscid: return "inviscid";
        case Physics::Laminar: return "laminar";
        case Physics::RansSA: return "ransSA";
        case Physics::RansSST: return "ransSST";
    }
    return "inviscid";
}

const char* to_string(MeshPreset value) {
    switch (value) {
        case MeshPreset::Draft: return "draft";
        case MeshPreset::Balanced: return "balanced";
        case MeshPreset::High: return "high";
        case MeshPreset::Custom: return "custom";
    }
    return "draft";
}

const char* to_string(ReferenceMode value) {
    return value == ReferenceMode::Manual ? "manual" : "auto";
}

const char* to_string(FluidMode value) {
    return value == FluidMode::Manual ? "manual" : "standardAtmosphere";
}

bool is_viscous(Physics value) { return value != Physics::Inviscid; }
bool is_turbulent(Physics value) { return value == Physics::RansSA || value == Physics::RansSST; }

namespace {

template <class Enum>
Enum read_enum(const JsonReader& reader, const char* key, Enum fallback,
               std::initializer_list<std::pair<const char*, Enum>> names) {
    if (!reader.has(key)) return fallback;
    const std::string text = reader.string(key, "");
    std::string expected;
    for (const auto& entry : names) {
        if (text == entry.first) return entry.second;
        if (!expected.empty()) expected += ", ";
        expected += entry.first;
    }
    reader.error(key, "unknown value '" + text + "' (expected one of: " + expected + ")");
}

} // namespace

// =============================================================== presets

MeshSettings mesh_preset(MeshPreset preset) {
    MeshSettings mesh;  // member defaults are the draft preset
    mesh.preset = preset;
    switch (preset) {
        case MeshPreset::Draft:
        case MeshPreset::Custom:
            break;
        case MeshPreset::Balanced:
            mesh.surfaceSize = 0.02;
            mesh.minSize = 0.005;
            mesh.farSize = 2.5;
            mesh.growthRate = 1.22;
            mesh.curvatureElements = 20;
            mesh.wake.size = 0.10;
            break;
        case MeshPreset::High:
            mesh.surfaceSize = 0.01;
            mesh.minSize = 0.0025;
            mesh.farSize = 2.0;
            mesh.growthRate = 1.15;
            mesh.curvatureElements = 32;
            mesh.wake.size = 0.06;
            break;
    }
    return mesh;
}

void resolve_presets(Case& value) {
    if (value.mesh.preset == MeshPreset::Custom) return;
    MeshSettings resolved = mesh_preset(value.mesh.preset);
    // A preset fixes the sizes; these remain the user's choice.
    resolved.wake.enabled = value.mesh.wake.enabled;
    resolved.wake.length = value.mesh.wake.length;
    resolved.boundaryLayer = value.mesh.boundaryLayer;
    resolved.optimize = value.mesh.optimize;
    resolved.threads = value.mesh.threads;
    resolved.remeshSurface = value.mesh.remeshSurface;
    value.mesh = resolved;
}

// ================================================================== JSON

Case default_case() { return Case{}; }

Case case_from_json(const json& root) {
    const JsonReader reader(root, "case");
    Case result;

    result.schema = reader.integer("schema", 1);
    if (result.schema != 1) {
        reader.error("schema", "unsupported schema version " + std::to_string(result.schema) +
                                   " (this build reads version 1)");
    }
    result.id = reader.string("id", result.id);
    result.name = reader.string("name", result.name);

    {
        const JsonReader r = reader.object("geometry");
        GeometryPlacement& g = result.geometry;
        g.file = r.string("file", g.file);
        g.unitScale = r.number("unitScale", g.unitScale);
        g.forward = to_lower(trim(r.string("forward", g.forward)));
        g.up = to_lower(trim(r.string("up", g.up)));
        g.rotationDeg = r.vec3("rotationDeg", g.rotationDeg);
        g.translation = r.vec3("translation", g.translation);
        g.scale = r.number("scale", g.scale);
    }
    {
        const JsonReader r = reader.object("reference");
        ReferenceValues& ref = result.reference;
        ref.mode = read_enum(r, "mode", ref.mode,
                             {{"auto", ReferenceMode::Auto}, {"manual", ReferenceMode::Manual}});
        ref.areaKind = r.string("areaKind", ref.areaKind);
        if (ref.areaKind != "planform" && ref.areaKind != "frontal") {
            r.error("areaKind", "unknown value '" + ref.areaKind + "' (expected planform or frontal)");
        }
        ref.length = r.number("length", ref.length);
        ref.area = r.number("area", ref.area);
        ref.momentOrigin = r.vec3("momentOrigin", ref.momentOrigin);
    }
    {
        const JsonReader r = reader.object("fluid");
        FluidSettings& f = result.fluid;
        f.mode = read_enum(r, "mode", f.mode,
                           {{"standardAtmosphere", FluidMode::StandardAtmosphere},
                            {"manual", FluidMode::Manual}});
        f.altitude = r.number("altitude", f.altitude);
        f.temperatureOffset = r.number("temperatureOffset", f.temperatureOffset);
        f.temperature = r.number("temperature", f.temperature);
        f.pressure = r.number("pressure", f.pressure);
        f.density = r.number("density", f.density);
        f.dynamicViscosity = r.number("dynamicViscosity", f.dynamicViscosity);
    }
    {
        const JsonReader r = reader.object("flow");
        result.flow.speed = r.number("speed", result.flow.speed);
        result.flow.alphaDeg = r.number("alphaDeg", result.flow.alphaDeg);
        result.flow.betaDeg = r.number("betaDeg", result.flow.betaDeg);
    }
    {
        const JsonReader r = reader.object("domain");
        DomainSettings& d = result.domain;
        d.kind = r.string("kind", d.kind);
        d.upstream = r.number("upstream", d.upstream);
        d.downstream = r.number("downstream", d.downstream);
        d.lateral = r.number("lateral", d.lateral);
        d.vertical = r.number("vertical", d.vertical);
    }
    {
        const JsonReader r = reader.object("mesh");
        MeshSettings& m = result.mesh;
        m.preset = read_enum(r, "preset", m.preset,
                             {{"draft", MeshPreset::Draft},
                              {"balanced", MeshPreset::Balanced},
                              {"high", MeshPreset::High},
                              {"custom", MeshPreset::Custom}});
        m.surfaceSize = r.number("surfaceSize", m.surfaceSize);
        m.minSize = r.number("minSize", m.minSize);
        m.farSize = r.number("farSize", m.farSize);
        m.growthRate = r.number("growthRate", m.growthRate);
        m.curvatureElements = r.integer("curvatureElements", m.curvatureElements);
        m.optimize = r.boolean("optimize", m.optimize);
        m.threads = r.integer("threads", m.threads);
        m.remeshSurface = r.boolean("remeshSurface", m.remeshSurface);
        const JsonReader w = r.object("wake");
        m.wake.enabled = w.boolean("enabled", m.wake.enabled);
        m.wake.length = w.number("length", m.wake.length);
        m.wake.size = w.number("size", m.wake.size);
        const JsonReader b = r.object("boundaryLayer");
        m.boundaryLayer.enabled = b.boolean("enabled", m.boundaryLayer.enabled);
        m.boundaryLayer.firstHeight = b.number("firstHeight", m.boundaryLayer.firstHeight);
        m.boundaryLayer.layers = b.integer("layers", m.boundaryLayer.layers);
        m.boundaryLayer.growth = b.number("growth", m.boundaryLayer.growth);
    }
    {
        const JsonReader r = reader.object("solver");
        SolverSettings& s = result.solver;
        s.engine = r.string("engine", s.engine);
        s.physics = read_enum(r, "physics", s.physics,
                              {{"inviscid", Physics::Inviscid},
                               {"laminar", Physics::Laminar},
                               {"ransSA", Physics::RansSA},
                               {"ransSST", Physics::RansSST}});
        s.time = r.string("time", s.time);
        s.iterations = r.integer("iterations", s.iterations);
        s.outputEvery = r.integer("outputEvery", s.outputEvery);
        const JsonReader c = r.object("convergence");
        s.convergence.residualReduction =
            c.number("residualReduction", s.convergence.residualReduction);
        s.convergence.coefficientTolerance =
            c.number("coefficientTolerance", s.convergence.coefficientTolerance);
        s.convergence.coefficientWindow =
            c.integer("coefficientWindow", s.convergence.coefficientWindow);
        const JsonReader n = r.object("numerics");
        s.numerics.cfl = n.number("cfl", s.numerics.cfl);
        s.numerics.cflAdaptive = n.boolean("cflAdaptive", s.numerics.cflAdaptive);
        s.numerics.secondOrder = n.boolean("secondOrder", s.numerics.secondOrder);
        s.numerics.limiter = n.string("limiter", s.numerics.limiter);
        s.numerics.linearIterations = n.integer("linearIterations", s.numerics.linearIterations);
    }
    return result;
}

json case_to_json(const Case& value) {
    json root = json::object();
    root["schema"] = value.schema;
    root["id"] = value.id;
    root["name"] = value.name;

    json geometry = json::object();
    geometry["file"] = value.geometry.file;
    geometry["unitScale"] = value.geometry.unitScale;
    geometry["forward"] = value.geometry.forward;
    geometry["up"] = value.geometry.up;
    geometry["rotationDeg"] = vec3_to_json(value.geometry.rotationDeg);
    geometry["translation"] = vec3_to_json(value.geometry.translation);
    geometry["scale"] = value.geometry.scale;
    root["geometry"] = std::move(geometry);

    json reference = json::object();
    reference["mode"] = to_string(value.reference.mode);
    reference["areaKind"] = value.reference.areaKind;
    reference["length"] = value.reference.length;
    reference["area"] = value.reference.area;
    reference["momentOrigin"] = vec3_to_json(value.reference.momentOrigin);
    root["reference"] = std::move(reference);

    json fluid = json::object();
    fluid["mode"] = to_string(value.fluid.mode);
    fluid["altitude"] = value.fluid.altitude;
    fluid["temperatureOffset"] = value.fluid.temperatureOffset;
    fluid["temperature"] = value.fluid.temperature;
    fluid["pressure"] = value.fluid.pressure;
    fluid["density"] = value.fluid.density;
    fluid["dynamicViscosity"] = value.fluid.dynamicViscosity;
    root["fluid"] = std::move(fluid);

    json flow = json::object();
    flow["speed"] = value.flow.speed;
    flow["alphaDeg"] = value.flow.alphaDeg;
    flow["betaDeg"] = value.flow.betaDeg;
    root["flow"] = std::move(flow);

    json domain = json::object();
    domain["kind"] = value.domain.kind;
    domain["upstream"] = value.domain.upstream;
    domain["downstream"] = value.domain.downstream;
    domain["lateral"] = value.domain.lateral;
    domain["vertical"] = value.domain.vertical;
    root["domain"] = std::move(domain);

    json wake = json::object();
    wake["enabled"] = value.mesh.wake.enabled;
    wake["length"] = value.mesh.wake.length;
    wake["size"] = value.mesh.wake.size;
    json boundaryLayer = json::object();
    boundaryLayer["enabled"] = value.mesh.boundaryLayer.enabled;
    boundaryLayer["firstHeight"] = value.mesh.boundaryLayer.firstHeight;
    boundaryLayer["layers"] = value.mesh.boundaryLayer.layers;
    boundaryLayer["growth"] = value.mesh.boundaryLayer.growth;
    json mesh = json::object();
    mesh["preset"] = to_string(value.mesh.preset);
    mesh["surfaceSize"] = value.mesh.surfaceSize;
    mesh["minSize"] = value.mesh.minSize;
    mesh["farSize"] = value.mesh.farSize;
    mesh["growthRate"] = value.mesh.growthRate;
    mesh["curvatureElements"] = value.mesh.curvatureElements;
    mesh["wake"] = std::move(wake);
    mesh["boundaryLayer"] = std::move(boundaryLayer);
    mesh["optimize"] = value.mesh.optimize;
    mesh["threads"] = value.mesh.threads;
    mesh["remeshSurface"] = value.mesh.remeshSurface;
    root["mesh"] = std::move(mesh);

    json convergence = json::object();
    convergence["residualReduction"] = value.solver.convergence.residualReduction;
    convergence["coefficientTolerance"] = value.solver.convergence.coefficientTolerance;
    convergence["coefficientWindow"] = value.solver.convergence.coefficientWindow;
    json numerics = json::object();
    numerics["cfl"] = value.solver.numerics.cfl;
    numerics["cflAdaptive"] = value.solver.numerics.cflAdaptive;
    numerics["secondOrder"] = value.solver.numerics.secondOrder;
    numerics["limiter"] = value.solver.numerics.limiter;
    numerics["linearIterations"] = value.solver.numerics.linearIterations;
    json solver = json::object();
    solver["engine"] = value.solver.engine;
    solver["physics"] = to_string(value.solver.physics);
    solver["time"] = value.solver.time;
    solver["iterations"] = value.solver.iterations;
    solver["convergence"] = std::move(convergence);
    solver["numerics"] = std::move(numerics);
    solver["outputEvery"] = value.solver.outputEvery;
    root["solver"] = std::move(solver);

    return root;
}

Case parse_case(const char* caseJsonText) {
    Case result = case_from_json(parse_json(caseJsonText, "case"));
    resolve_presets(result);
    return result;
}

// ============================================================= placement

Vec3 axis_from_string(const std::string& text, const std::string& path) {
    const std::string axis = to_lower(trim(text));
    if (axis == "+x" || axis == "x") return {1.0, 0.0, 0.0};
    if (axis == "-x") return {-1.0, 0.0, 0.0};
    if (axis == "+y" || axis == "y") return {0.0, 1.0, 0.0};
    if (axis == "-y") return {0.0, -1.0, 0.0};
    if (axis == "+z" || axis == "z") return {0.0, 0.0, 1.0};
    if (axis == "-z") return {0.0, 0.0, -1.0};
    fail(AERO_ERR_INVALID_CASE,
         path + ": unknown axis '" + text + "' (expected +x, -x, +y, -y, +z or -z)");
}

Mat4 placement_matrix(const GeometryPlacement& placement) {
    const Vec3 forward = axis_from_string(placement.forward, "case.geometry.forward");
    const Vec3 up = axis_from_string(placement.up, "case.geometry.up");
    if (std::fabs(dot(forward, up)) > 1e-12) {
        fail(AERO_ERR_INVALID_CASE,
             "case.geometry: forward and up must be two different, perpendicular axes");
    }
    if (!(placement.unitScale > 0.0) || !(placement.scale > 0.0)) {
        fail(AERO_ERR_INVALID_CASE, "case.geometry: unitScale and scale must be greater than zero");
    }

    // Rows are the wind axes expressed in model coordinates:
    // wind X (downstream) = -forward, wind Z = up, wind Y = Z x X = forward x up.
    const Vec3 rowX = forward * -1.0;
    const Vec3 rowY = cross(forward, up);
    const Vec3 rowZ = up;
    Mat4 axes = Mat4::identity();
    axes.at(0, 0) = rowX.x; axes.at(0, 1) = rowX.y; axes.at(0, 2) = rowX.z;
    axes.at(1, 0) = rowY.x; axes.at(1, 1) = rowY.y; axes.at(1, 2) = rowY.z;
    axes.at(2, 0) = rowZ.x; axes.at(2, 1) = rowZ.y; axes.at(2, 2) = rowZ.z;

    const Mat4 rotation = rotation_z_matrix(deg_to_rad(placement.rotationDeg.z)) *
                          rotation_y_matrix(deg_to_rad(placement.rotationDeg.y)) *
                          rotation_x_matrix(deg_to_rad(placement.rotationDeg.x));

    return translation_matrix(placement.translation) * rotation * axes *
           scaling_matrix(placement.unitScale * placement.scale);
}

// ================================================================== flow

AirState resolved_air(const FluidSettings& fluid) {
    if (fluid.mode == FluidMode::StandardAtmosphere) {
        return standard_atmosphere(fluid.altitude, fluid.temperatureOffset);
    }
    return air_state_from(fluid.temperature, fluid.pressure, fluid.density, fluid.dynamicViscosity);
}

FlowState flow_state(const Case& value) {
    FlowState state;
    state.air = resolved_air(value.fluid);
    state.speed = value.flow.speed;

    // Same definitions as SU2 uses to project forces in 3-D.
    const double alpha = deg_to_rad(value.flow.alphaDeg);
    const double beta = deg_to_rad(value.flow.betaDeg);
    state.dragDirection = {std::cos(alpha) * std::cos(beta), std::sin(beta),
                           std::sin(alpha) * std::cos(beta)};
    state.liftDirection = {-std::sin(alpha), 0.0, std::cos(alpha)};
    state.sideDirection = {-std::sin(beta) * std::cos(alpha), std::cos(beta),
                           -std::sin(beta) * std::sin(alpha)};
    state.velocity = state.dragDirection * state.speed;

    state.mach = state.air.speedOfSound > 0.0 ? state.speed / state.air.speedOfSound : 0.0;
    state.reynolds = state.air.dynamicViscosity > 0.0
                         ? state.air.density * state.speed * value.reference.length /
                               state.air.dynamicViscosity
                         : 0.0;
    state.dynamicPressure = 0.5 * state.air.density * state.speed * state.speed;
    return state;
}

json flow_state_to_json(const Case& value, const FlowState& state) {
    json fluid = json::object();
    fluid["temperature"] = state.air.temperature;
    fluid["pressure"] = state.air.pressure;
    fluid["density"] = state.air.density;
    fluid["dynamicViscosity"] = state.air.dynamicViscosity;
    fluid["kinematicViscosity"] = state.air.kinematicViscosity;
    fluid["speedOfSound"] = state.air.speedOfSound;

    json directions = json::object();
    directions["drag"] = vec3_to_json(state.dragDirection);
    directions["lift"] = vec3_to_json(state.liftDirection);
    directions["side"] = vec3_to_json(state.sideDirection);

    json result = json::object();
    result["fluid"] = std::move(fluid);
    result["speed"] = state.speed;
    result["velocity"] = vec3_to_json(state.velocity);
    result["directions"] = std::move(directions);
    result["mach"] = state.mach;
    result["reynolds"] = state.reynolds;
    result["dynamicPressure"] = state.dynamicPressure;
    result["referenceLength"] = value.reference.length;
    result["referenceArea"] = value.reference.area;
    return result;
}

// ============================================================ validation

std::vector<Issue> validate_case(const Case& value) {
    std::vector<Issue> issues;
    const auto add = [&issues](Severity severity, const char* code, const char* path,
                               const std::string& message) {
        issues.push_back(Issue{severity, code, path, message});
    };
    const auto error = [&add](const char* code, const char* path, const std::string& message) {
        add(Severity::Error, code, path, message);
    };
    const auto warning = [&add](const char* code, const char* path, const std::string& message) {
        add(Severity::Warning, code, path, message);
    };
    const auto info = [&add](const char* code, const char* path, const std::string& message) {
        add(Severity::Info, code, path, message);
    };

    bool physicsInputsValid = true;

    // ---- geometry placement
    if (!(value.geometry.unitScale > 0.0)) {
        error("unit_scale", "case.geometry.unitScale", "The unit scale must be greater than zero.");
    }
    if (!(value.geometry.scale > 0.0)) {
        error("model_scale", "case.geometry.scale", "The model scale must be greater than zero.");
    }
    {
        bool axesValid = true;
        Vec3 forward, up;
        try {
            forward = axis_from_string(value.geometry.forward, "case.geometry.forward");
        } catch (const Error& e) {
            axesValid = false;
            error("axis", "case.geometry.forward", e.what());
        }
        try {
            up = axis_from_string(value.geometry.up, "case.geometry.up");
        } catch (const Error& e) {
            axesValid = false;
            error("axis", "case.geometry.up", e.what());
        }
        if (axesValid && std::fabs(dot(forward, up)) > 1e-12) {
            error("axis_conflict", "case.geometry.up",
                  "Forward and up must be two different, perpendicular model axes.");
        }
    }

    // ---- reference values
    if (!(value.reference.length > 0.0)) {
        physicsInputsValid = false;
        error("reference_length", "case.reference.length",
              "The reference length must be greater than zero.");
    }
    if (!(value.reference.area > 0.0)) {
        error("reference_area", "case.reference.area",
              "The reference area must be greater than zero.");
    }

    // ---- fluid
    if (value.fluid.mode == FluidMode::StandardAtmosphere) {
        if (!(value.fluid.altitude >= kIsaMinAltitude && value.fluid.altitude <= kIsaMaxAltitude)) {
            physicsInputsValid = false;
            error("altitude_range", "case.fluid.altitude",
                  "The standard atmosphere is available from -2000 m to 80000 m.");
        } else if (!(standard_atmosphere(value.fluid.altitude, 0.0).temperature +
                         value.fluid.temperatureOffset > 0.0)) {
            physicsInputsValid = false;
            error("temperature", "case.fluid.temperatureOffset",
                  "The temperature offset gives a temperature at or below absolute zero.");
        }
    } else {
        if (!(value.fluid.temperature > 0.0)) {
            physicsInputsValid = false;
            error("temperature", "case.fluid.temperature", "The temperature must be above 0 K.");
        }
        if (!(value.fluid.pressure > 0.0)) {
            physicsInputsValid = false;
            error("pressure", "case.fluid.pressure", "The pressure must be greater than zero.");
        }
        if (!(value.fluid.density > 0.0)) {
            physicsInputsValid = false;
            error("density", "case.fluid.density", "The density must be greater than zero.");
        }
        if (!(value.fluid.dynamicViscosity > 0.0)) {
            physicsInputsValid = false;
            error("viscosity", "case.fluid.dynamicViscosity",
                  "The dynamic viscosity must be greater than zero.");
        }
    }

    // ---- flow
    if (!(value.flow.speed > 0.0)) {
        physicsInputsValid = false;
        error("speed", "case.flow.speed", "The airflow speed must be greater than zero.");
    }
    if (!(std::fabs(value.flow.alphaDeg) <= 90.0)) {
        error("alpha_range", "case.flow.alphaDeg",
              "The angle of attack must be between -90 and 90 degrees.");
    } else if (std::fabs(value.flow.alphaDeg) > 15.0) {
        warning("alpha_high", "case.flow.alphaDeg",
                "At this angle of attack the flow is likely separated and unsteady; a steady "
                "solution may not converge and its forces need care.");
    }
    if (!(std::fabs(value.flow.betaDeg) <= 90.0)) {
        error("beta_range", "case.flow.betaDeg",
              "The sideslip angle must be between -90 and 90 degrees.");
    }

    // ---- domain
    if (value.domain.kind != "freeAir") {
        error("domain_kind", "case.domain.kind",
              "Only the free-air domain (far-field boundary on all sides) is available.");
    }
    {
        struct Distance {
            double value;
            const char* path;
            const char* name;
            double recommended;
        };
        const Distance distances[] = {
            {value.domain.upstream, "case.domain.upstream", "upstream", 3.0},
            {value.domain.downstream, "case.domain.downstream", "downstream", 5.0},
            {value.domain.lateral, "case.domain.lateral", "lateral", 3.0},
            {value.domain.vertical, "case.domain.vertical", "vertical", 3.0},
        };
        for (const Distance& d : distances) {
            if (!(d.value > 0.0)) {
                error("domain_distance", d.path,
                      std::string("The ") + d.name + " domain distance must be greater than zero.");
            } else if (d.value < d.recommended) {
                warning("domain_small", d.path,
                        std::string("The ") + d.name + " boundary is closer than " +
                            format_number(d.recommended) +
                            " body lengths; it may influence the flow around the body.");
            }
        }
    }

    // ---- mesh
    const MeshSettings& mesh = value.mesh;
    if (!(mesh.minSize > 0.0)) {
        error("mesh_min_size", "case.mesh.minSize", "The minimum mesh size must be greater than zero.");
    }
    if (!(mesh.surfaceSize >= mesh.minSize)) {
        error("mesh_surface_size", "case.mesh.surfaceSize",
              "The surface mesh size must not be smaller than the minimum size.");
    }
    if (!(mesh.farSize > mesh.surfaceSize)) {
        error("mesh_far_size", "case.mesh.farSize",
              "The far-field mesh size must be larger than the surface size.");
    }
    if (!(mesh.growthRate > 1.0 && mesh.growthRate <= 2.0)) {
        error("mesh_growth", "case.mesh.growthRate",
              "The growth rate must be greater than 1 and at most 2.");
    } else if (mesh.growthRate > 1.4) {
        warning("mesh_growth_high", "case.mesh.growthRate",
                "Growth rates above 1.4 produce abrupt cell-size changes that reduce accuracy.");
    }
    if (mesh.curvatureElements < 0 || mesh.curvatureElements > 200) {
        error("mesh_curvature", "case.mesh.curvatureElements",
              "Elements per circle of curvature must be between 0 (off) and 200.");
    }
    if (mesh.wake.enabled && (!(mesh.wake.size > 0.0) || !(mesh.wake.length > 0.0))) {
        error("mesh_wake", "case.mesh.wake",
              "The wake refinement needs a positive length and cell size.");
    }
    if (mesh.threads < 0 || mesh.threads > 256) {
        error("mesh_threads", "case.mesh.threads", "The thread count must be between 0 (automatic) and 256.");
    }
    if (mesh.boundaryLayer.enabled) {
        error("boundary_layer_unsupported", "case.mesh.boundaryLayer.enabled",
              "Boundary-layer prism layers are not available yet.");
    }

    // ---- solver
    const SolverSettings& solver = value.solver;
    if (solver.engine != "su2") {
        error("solver_engine", "case.solver.engine", "The only available solver engine is SU2.");
    }
    if (solver.time != "steady") {
        error("time_unsupported", "case.solver.time", "Transient simulation is not available yet.");
    }
    if (solver.iterations < 1 || solver.iterations > 1000000) {
        error("iterations", "case.solver.iterations",
              "The iteration limit must be between 1 and 1000000.");
    }
    if (solver.outputEvery < 1) {
        error("output_every", "case.solver.outputEvery",
              "The output interval must be at least one iteration.");
    }
    if (!(solver.convergence.residualReduction > 0.0 && solver.convergence.residualReduction <= 14.0)) {
        error("residual_reduction", "case.solver.convergence.residualReduction",
              "The residual reduction must be between 0 and 14 orders of magnitude.");
    }
    if (!(solver.convergence.coefficientTolerance > 0.0)) {
        error("coefficient_tolerance", "case.solver.convergence.coefficientTolerance",
              "The coefficient tolerance must be greater than zero.");
    }
    if (solver.convergence.coefficientWindow < 10) {
        error("coefficient_window", "case.solver.convergence.coefficientWindow",
              "The coefficient window must be at least 10 iterations.");
    }
    if (!(solver.numerics.cfl > 0.0)) {
        error("cfl", "case.solver.numerics.cfl", "The CFL number must be greater than zero.");
    } else if (solver.numerics.cfl > 200.0) {
        warning("cfl_high", "case.solver.numerics.cfl",
                "CFL numbers above 200 often make the solver diverge.");
    }
    if (solver.numerics.limiter != "none" && solver.numerics.limiter != "venkatakrishnan") {
        error("limiter", "case.solver.numerics.limiter",
              "The slope limiter must be 'none' or 'venkatakrishnan'.");
    }
    if (solver.numerics.linearIterations < 1 || solver.numerics.linearIterations > 200) {
        error("linear_iterations", "case.solver.numerics.linearIterations",
              "Linear-solver iterations must be between 1 and 200.");
    }

    // ---- physical regime (only meaningful when the inputs above are sane)
    if (physicsInputsValid) {
        const FlowState state = flow_state(value);
        if (state.mach >= 0.7) {
            error("mach_too_high", "case.flow.speed",
                  "Mach " + format_fixed(state.mach, 2) +
                      ": the flow is compressible. Only the incompressible solver is available, "
                      "and it is not valid here.");
        } else if (state.mach > 0.3) {
            warning("compressibility", "case.flow.speed",
                    "Mach " + format_fixed(state.mach, 2) +
                        ": compressibility changes pressures by more than a few percent, which "
                        "the incompressible solver neglects.");
        }
        switch (solver.physics) {
            case Physics::Inviscid:
                info("inviscid_model", "case.solver.physics",
                     "Inviscid model: no skin friction, no boundary layer and no separation. "
                     "Drag contains only the pressure (induced) part.");
                break;
            case Physics::Laminar:
                if (state.reynolds > 5.0e5) {
                    warning("laminar_at_high_reynolds", "case.solver.physics",
                            "Reynolds number " + format_number(std::round(state.reynolds)) +
                                ": the real flow is turbulent; a laminar model will not "
                                "represent it.");
                }
                break;
            case Physics::RansSA:
            case Physics::RansSST:
                if (state.reynolds < 1.0e5) {
                    warning("rans_at_low_reynolds", "case.solver.physics",
                            "Reynolds number " + format_number(std::round(state.reynolds)) +
                                ": the real flow may be laminar or transitional; a fully "
                                "turbulent model over-predicts friction.");
                }
                break;
        }
        if (is_viscous(solver.physics) && !mesh.boundaryLayer.enabled) {
            warning("boundary_layer_unresolved", "case.mesh.boundaryLayer",
                    "The mesh has no boundary-layer prism layers, so the near-wall flow is "
                    "under-resolved: skin friction and viscous drag are unreliable. Pressure "
                    "distribution and lift are affected much less.");
        }
    }

    return issues;
}

// ========================================================== capabilities

json capabilities_json() {
    const auto format = [](const char* extension, const char* name) {
        json item = json::object();
        item["extension"] = extension;
        item["name"] = name;
        return item;
    };
    const auto physics = [](Physics id, const char* label, const char* description) {
        json item = json::object();
        item["id"] = to_string(id);
        item["label"] = label;
        item["description"] = description;
        item["viscous"] = is_viscous(id);
        item["turbulent"] = is_turbulent(id);
        return item;
    };
    const auto preset = [](MeshPreset id, const char* label, const char* description) {
        const MeshSettings values = mesh_preset(id);
        json numbers = json::object();
        numbers["surfaceSize"] = values.surfaceSize;
        numbers["minSize"] = values.minSize;
        numbers["farSize"] = values.farSize;
        numbers["growthRate"] = values.growthRate;
        numbers["curvatureElements"] = values.curvatureElements;
        numbers["wakeSize"] = values.wake.size;
        json item = json::object();
        item["id"] = to_string(id);
        item["label"] = label;
        item["description"] = description;
        item["values"] = std::move(numbers);
        return item;
    };

    json result = json::object();
    result["caseSchema"] = 1;
    result["geometryFormats"] = json::array({format("stl", "STL"), format("obj", "Wavefront OBJ"),
                                             format("ply", "PLY"), format("gltf", "glTF"),
                                             format("glb", "glTF binary")});
    result["physics"] = json::array({
        physics(Physics::Inviscid, "Inviscid (Euler)",
                "Fastest. Pressure forces and lift; no friction, no separation."),
        physics(Physics::Laminar, "Laminar (Navier-Stokes)",
                "Viscous flow without a turbulence model; for low Reynolds numbers."),
        physics(Physics::RansSA, "Turbulent RANS, Spalart-Allmaras",
                "One-equation turbulence model, robust for attached external flows."),
        physics(Physics::RansSST, "Turbulent RANS, k-omega SST",
                "Two-equation turbulence model, better for adverse pressure gradients."),
    });
    result["timeModes"] = json::array({"steady"});
    result["domainKinds"] = json::array({"freeAir"});
    result["meshPresets"] = json::array({
        preset(MeshPreset::Draft, "Draft", "Coarse and fast: for checking the setup."),
        preset(MeshPreset::Balanced, "Balanced", "Reasonable accuracy at moderate cost."),
        preset(MeshPreset::High, "High quality", "Fine surface resolution; slow."),
    });
    result["boundaryLayers"] = false;
    result["curvatureRefinement"] = false;  // minSize / curvatureElements are not applied yet
    result["surfaceRemeshing"] = true;
    result["limiters"] = json::array({"none", "venkatakrishnan"});
    json engines = json::object();
    engines["mesher"] = "gmsh";
    engines["solver"] = "su2";
    result["engines"] = std::move(engines);
    return result;
}

} // namespace aero
