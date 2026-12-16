#include <algorithm>
#include <filesystem>
#include <iomanip>
#include <sstream>
#include <system_error>

#include "internal.hpp"

namespace aerotrace {

// ------------------------------------------------------------------ shared with pipelines.cpp

std::string tools_text(const Args& args, const Context& context) {
    if (args.has("tools")) return read_text(args.value("tools"));
    if (!context.env.tools.empty()) return context.env.tools;
    usage_error("this command needs the engines: give --tools FILE or set AEROTRACE_TOOLS (tools_json in aerocore.h)");
}

json normalized_case(const std::string& caseText) {
    return core_json("aero_case_normalize_json",
                     [&](char** out) { return aero_case_normalize_json(caseText.c_str(), out); });
}

std::string copy_reference(const std::string& caseText, const json& domain, std::ostream& err) {
    json value = json::parse(caseText);
    json& reference = value["reference"];
    for (const char* key : {"length", "area", "momentOrigin"}) reference[key] = domain.at("reference").at(key);
    err << "aerotrace: reference values copied from the geometry: length " << reference["length"].dump()
        << " m, area " << reference["area"].dump() << " m^2, moment origin " << reference["momentOrigin"].dump()
        << " m\n";
    return value.dump();
}

/// In "auto" reference mode aerocore.h asks hosts to copy aero_domain_json's reference values into
/// the case first; without the geometry that is impossible, so it is a usage error
/// (NEXT_SESSION.md item 11 is about the core checking it).
std::string solver_case_text(const Args& args, Context& context) {
    const std::string text = read_text(args.value("case"));
    const std::string mode = normalized_case(text).at("reference").at("mode").get<std::string>();
    if (mode != "auto") {
        if (args.has("geometry")) {
            context.err << "aerotrace: note: the case's reference mode is \"" << mode
                        << "\", so --geometry is not used.\n";
        }
        return text;
    }
    if (!args.has("geometry")) {
        usage_error("the case's reference mode is \"auto\": give --geometry FILE (the geometry the mesh was made "
                    "from) so that its derived reference values are copied into the case, as aerocore.h asks hosts "
                    "to do before aero_solver_prepare");
    }
    const GeometryHandle geometry = load_geometry(args.value("geometry"), "");
    const json domain = core_json("aero_domain_json", [&](char** out) {
        return aero_domain_json(geometry.get(), text.c_str(), out);
    });
    return copy_reference(text, domain, context.err);
}

namespace {

using Handler = int (*)(const Args&, Context&);

struct Command {
    std::vector<std::string> words;
    std::vector<std::string> positionals;
    std::vector<OptionSpec> options;
    const char* help;
    Handler run;
};

const std::vector<Command>& commands();

// ------------------------------------------------------------------ helpers

int print(Context& context, const json& value, int exitCode = kExitOk) {
    print_json(context.out, value);
    return exitCode;
}

std::string weld_options(const Args& args) {
    if (!args.has("weld")) return {};
    json options = json::object();
    options["weldTolerance"] = parse_number(args.value("weld"), "--weld");
    return options.dump();
}

std::array<double, 3> vec3(const Args& args, const std::string& option) {
    const std::vector<std::string>& v = args.values(option);
    const std::string what = "--" + option;
    return {parse_number(v.at(0), what), parse_number(v.at(1), what), parse_number(v.at(2), what)};
}

/// The case of a finished or prepared run: --case, else the run's own snapshot.
std::string run_case_text(const Args& args, const std::string& runDir) {
    return read_text(args.has("case") ? args.value("case") : join_path(runDir, "case.snapshot.json"));
}

int print_mesh(const Args& args, Context& context, const MeshHandle& mesh) {
    json summary = mesh_summary(*mesh);
    if (args.has("out")) {
        write_vtk(*mesh, args.value("out"));
        summary["written"] = absolute_path(args.value("out"));
    }
    return print(context, summary);
}

// ------------------------------------------------------------------ commands without files

int cmd_help(const Args&, Context& context) {
    std::ostream& out = context.out;
    out << "aerotrace: the AEROTRACE core from the command line. Every command prints one JSON document on\n"
           "stdout; messages go to stderr.\n\nCommands:\n";
    for (const Command& command : commands()) {
        std::string line;
        for (const std::string& word : command.words) line += (line.empty() ? "" : " ") + word;
        for (const std::string& name : command.positionals) line += " " + name;
        for (const OptionSpec& option : command.options) {
            const std::string text = "--" + option.name + " " + option.shown;
            line += option.required ? " " + text : " [" + text + "]";
        }
        out << "  " << std::left << std::setw(66) << line << ' ' << command.help << '\n';
    }
    out << "\nExit codes: 0 success, 1 a core call or file operation failed, 2 usage error, 3 unusable (a check\n"
           "said no or an engine failed), 4 the solver did not converge, 130 stopped (Ctrl-C). Engines\n"
           "(--tools FILE or the environment variable AEROTRACE_TOOLS) use the tools_json layout of\n"
           "aerocore.h.\n";
    return kExitOk;
}

int cmd_version(const Args&, Context& context) {
    json value = json::object();
    value["version"] = aero_version();
    value["build"] = core_json("aero_build_info_json", aero_build_info_json);
    return print(context, value);
}

int cmd_capabilities(const Args&, Context& context) {
    return print(context, core_json("aero_capabilities_json", aero_capabilities_json));
}

int cmd_case_default(const Args&, Context& context) {
    return print(context, core_json("aero_case_default_json", aero_case_default_json));
}

int cmd_atmosphere(const Args& args, Context& context) {
    const double altitude = parse_number(args.positional(0), "ALTITUDE");
    const double offset = args.has("offset") ? parse_number(args.value("offset"), "--offset") : 0.0;
    return print(context, core_json("aero_atmosphere_json", [&](char** out) {
                     return aero_atmosphere_json(altitude, offset, out);
                 }));
}

// ------------------------------------------------------------------ case files

int cmd_case_normalize(const Args& args, Context& context) {
    const std::string text = read_text(args.positional(0));
    return print(context, core_json("aero_case_normalize_json",
                                    [&](char** out) { return aero_case_normalize_json(text.c_str(), out); }));
}

int cmd_case_validate(const Args& args, Context& context) {
    const std::string text = read_text(args.positional(0));
    const json report = core_json("aero_case_validate_json",
                                  [&](char** out) { return aero_case_validate_json(text.c_str(), out); });
    return print(context, report, report.value("ok", false) ? kExitOk : kExitUnusable);
}

int cmd_case_derived(const Args& args, Context& context) {
    const std::string text = read_text(args.positional(0));
    return print(context, core_json("aero_case_derived_json",
                                    [&](char** out) { return aero_case_derived_json(text.c_str(), out); }));
}

// ------------------------------------------------------------------ geometry and domain

int cmd_geometry_info(const Args& args, Context& context) {
    const GeometryHandle geometry = load_geometry(args.positional(0), weld_options(args));
    return print(context, core_json("aero_geometry_info_json",
                                    [&](char** out) { return aero_geometry_info_json(geometry.get(), out); }));
}

int cmd_geometry_validate(const Args& args, Context& context) {
    const GeometryHandle geometry = load_geometry(args.positional(0), weld_options(args));
    const json report = core_json("aero_geometry_validate_json",
                                  [&](char** out) { return aero_geometry_validate_json(geometry.get(), out); });
    return print(context, report, report.value("meshable", false) ? kExitOk : kExitUnusable);
}

int cmd_geometry_export(const Args& args, Context& context) {
    const std::string text = read_text(args.value("case"));
    const std::string& path = args.value("out");
    check_output(path);
    const GeometryHandle geometry = load_geometry(args.positional(0), "");
    const aero_status status = aero_geometry_export_stl(geometry.get(), text.c_str(), path.c_str());
    if (status != AERO_OK) core_error("aero_geometry_export_stl", status);
    json value = json::object();
    value["path"] = absolute_path(path);
    std::error_code error;
    const auto bytes = std::filesystem::file_size(path, error);
    value["bytes"] = error ? json(nullptr) : json(bytes);
    return print(context, value);
}

int cmd_domain(const Args& args, Context& context) {
    const std::string text = read_text(args.value("case"));
    const GeometryHandle geometry = load_geometry(args.positional(0), "");
    return print(context, core_json("aero_domain_json", [&](char** out) {
                     return aero_domain_json(geometry.get(), text.c_str(), out);
                 }));
}

// ------------------------------------------------------------------ meshing

int cmd_mesh_estimate(const Args& args, Context& context) {
    const std::string text = read_text(args.value("case"));
    const GeometryHandle geometry = load_geometry(args.positional(0), "");
    return print(context, core_json("aero_meshing_estimate_json", [&](char** out) {
                     return aero_meshing_estimate_json(geometry.get(), text.c_str(), out);
                 }));
}

int cmd_mesh_prepare(const Args& args, Context& context) {
    const std::string tools = tools_text(args, context); // a usage error comes before any file is read
    const std::string text = read_text(args.value("case"));
    const std::string& dir = args.value("dir");
    check_output(dir);
    const GeometryHandle geometry = load_geometry(args.positional(0), "");
    return print(context, core_json("aero_meshing_prepare", [&](char** out) {
                     return aero_meshing_prepare(geometry.get(), text.c_str(), dir.c_str(), tools.c_str(), out);
                 }));
}

int cmd_mesh_report(const Args& args, Context& context) {
    const std::string& dir = args.positional(0);
    check_input(dir);
    const json report =
        core_json("aero_meshing_report_json", [&](char** out) { return aero_meshing_report_json(dir.c_str(), out); });
    return print(context, report, report.value("verdict", "") == "unusable" ? kExitUnusable : kExitOk);
}

// ------------------------------------------------------------------ solver

int cmd_solve_prepare(const Args& args, Context& context) {
    const std::string tools = tools_text(args, context);
    const std::string& mesh = args.value("mesh");
    check_input(mesh);
    const std::string& dir = args.value("dir");
    check_output(dir);
    const std::string text = solver_case_text(args, context);
    return print(context, core_json("aero_solver_prepare", [&](char** out) {
                     return aero_solver_prepare(text.c_str(), mesh.c_str(), dir.c_str(), tools.c_str(), out);
                 }));
}

int cmd_solve_history(const Args& args, Context& context) {
    const std::string& run = args.positional(0);
    const long long from = args.has("from") ? parse_count(args.value("from"), "--from") : 0;
    check_input(run);
    return print(context, core_json("aero_solver_history_json", [&](char** out) {
                     return aero_solver_history_json(run.c_str(), static_cast<int64_t>(from), out);
                 }));
}

int cmd_solve_status(const Args& args, Context& context) {
    const std::string& run = args.positional(0);
    check_input(run);
    const std::string text = run_case_text(args, run);
    return print(context, core_json("aero_solver_status_json", [&](char** out) {
                     return aero_solver_status_json(text.c_str(), run.c_str(), out);
                 }));
}

int cmd_solve_forces(const Args& args, Context& context) {
    const std::string& run = args.positional(0);
    check_input(run);
    const std::string text = run_case_text(args, run);
    return print(context, core_json("aero_solver_forces_json", [&](char** out) {
                     return aero_solver_forces_json(text.c_str(), run.c_str(), out);
                 }));
}

// ------------------------------------------------------------------ results

int cmd_results_info(const Args& args, Context& context) {
    const ResultsHandle results = open_results(args.positional(0));
    return print(context, core_json("aero_results_info_json",
                                    [&](char** out) { return aero_results_info_json(results.get(), out); }));
}

int cmd_results_forces(const Args& args, Context& context) {
    const std::string& run = args.positional(0);
    check_input(run);
    const std::string text = run_case_text(args, run);
    const ResultsHandle results = open_results(run);
    return print(context, core_json("aero_results_integrate_forces_json", [&](char** out) {
                     return aero_results_integrate_forces_json(results.get(), text.c_str(), out);
                 }));
}

int cmd_results_probe(const Args& args, Context& context) {
    const double point[3] = {parse_number(args.positional(1), "X"), parse_number(args.positional(2), "Y"),
                             parse_number(args.positional(3), "Z")};
    const ResultsHandle results = open_results(args.positional(0));
    return print(context, core_json("aero_results_probe_json", [&](char** out) {
                     return aero_results_probe_json(results.get(), point, out);
                 }));
}

int cmd_results_surface(const Args& args, Context& context) {
    if (args.has("out")) check_output(args.value("out"));
    const ResultsHandle results = open_results(args.positional(0));
    const MeshHandle mesh = core_mesh("aero_results_surface", [&](aero_render_mesh** out) {
        return aero_results_surface(results.get(), out);
    });
    return print_mesh(args, context, mesh);
}

int cmd_results_slice(const Args& args, Context& context) {
    const std::array<double, 3> origin = vec3(args, "origin");
    const std::array<double, 3> normal = vec3(args, "normal");
    if (args.has("out")) check_output(args.value("out"));
    const ResultsHandle results = open_results(args.positional(0));
    const MeshHandle mesh = core_mesh("aero_results_slice", [&](aero_render_mesh** out) {
        return aero_results_slice(results.get(), origin.data(), normal.data(), out);
    });
    return print_mesh(args, context, mesh);
}

int cmd_results_isosurface(const Args& args, Context& context) {
    const std::string& field = args.value("field");
    const double value = parse_number(args.value("value"), "--value");
    if (args.has("out")) check_output(args.value("out"));
    const ResultsHandle results = open_results(args.positional(0));
    const MeshHandle mesh = core_mesh("aero_results_isosurface", [&](aero_render_mesh** out) {
        return aero_results_isosurface(results.get(), field.c_str(), value, out);
    });
    return print_mesh(args, context, mesh);
}

int cmd_results_streamlines(const Args& args, Context& context) {
    const std::string options = args.has("options") ? read_text(args.value("options")) : std::string();
    if (args.has("out")) check_output(args.value("out"));
    const ResultsHandle results = open_results(args.positional(0));
    const MeshHandle mesh = core_mesh("aero_results_streamlines", [&](aero_render_mesh** out) {
        return aero_results_streamlines(results.get(), options.empty() ? nullptr : options.c_str(), out);
    });
    return print_mesh(args, context, mesh);
}

// ------------------------------------------------------------------ the table

const OptionSpec kCase{"case", 1, true, "CASE"};
const OptionSpec kCaseOptional{"case", 1, false, "CASE"};
const OptionSpec kTools{"tools", 1, false, "TOOLS"};
const OptionSpec kWeld{"weld", 1, false, "T"};
const OptionSpec kOut{"out", 1, false, "FILE.vtk"};

const std::vector<Command>& commands() {
    static const std::vector<Command> table = {
        {{"help"}, {}, {}, "this list", cmd_help},
        {{"version"}, {}, {}, "the core's version and build", cmd_version},
        {{"capabilities"}, {}, {}, "what the core supports", cmd_capabilities},
        {{"case", "default"}, {}, {}, "a complete case with default values", cmd_case_default},
        {{"case", "normalize"}, {"CASE"}, {}, "the case with defaults and presets filled in", cmd_case_normalize},
        {{"case", "validate"}, {"CASE"}, {}, "the case's issues (exit 3 when not ok)", cmd_case_validate},
        {{"case", "derived"}, {"CASE"}, {}, "free stream, axes, Mach, Reynolds, dynamic pressure", cmd_case_derived},
        {{"atmosphere"}, {"ALTITUDE"}, {{"offset", 1, false, "KELVIN"}}, "ISA 1976 at ALTITUDE metres",
         cmd_atmosphere},
        {{"geometry", "info"}, {"FILE"}, {kWeld}, "size, bounds, area, components, weld", cmd_geometry_info},
        {{"geometry", "validate"}, {"FILE"}, {kWeld}, "the validation report (exit 3 when not meshable)",
         cmd_geometry_validate},
        {{"geometry", "export"},
         {"FILE"},
         {kCase, {"out", 1, true, "STL"}},
         "the placed surface as STL (rotation applied: fits a mesh only at rotation 0)",
         cmd_geometry_export},
        {{"domain"}, {"FILE"}, {kCase}, "body, box, reference values, blockage", cmd_domain},
        {{"mesh", "estimate"}, {"FILE"}, {kCase}, "predicted cells, memory and time", cmd_mesh_estimate},
        {{"mesh", "prepare"},
         {"FILE"},
         {kCase, {"dir", 1, true, "DIR"}, kTools},
         "write the mesher's inputs; print the Gmsh job",
         cmd_mesh_prepare},
        {{"mesh", "report"}, {"DIR"}, {}, "the mesh report (exit 3 when unusable)", cmd_mesh_report},
        {{"mesh", "run"},
         {"FILE"},
         {kCase, {"dir", 1, true, "DIR"}, kTools},
         "mesh with Gmsh, then the mesh report (exit 3 when it fails)",
         cmd_mesh_run},
        {{"solve", "prepare"},
         {},
         {kCase, {"mesh", 1, true, "MESH"}, {"dir", 1, true, "RUN"}, kTools, {"geometry", 1, false, "FILE"}},
         "write SU2's inputs; print the SU2 job",
         cmd_solve_prepare},
        {{"solve", "run"},
         {},
         {kCase, {"mesh", 1, true, "MESH"}, {"dir", 1, true, "RUN"}, kTools, {"geometry", 1, false, "FILE"}},
         "run SU2: status, forces, labels (exit 3 failed, 4 not converged)",
         cmd_solve_run},
        {{"solve", "history"}, {"RUN"}, {{"from", 1, false, "ROW"}}, "convergence history", cmd_solve_history},
        {{"solve", "status"}, {"RUN"}, {kCaseOptional}, "the core's verdict on the run", cmd_solve_status},
        {{"solve", "forces"}, {"RUN"}, {kCaseOptional}, "SU2's forces and coefficients", cmd_solve_forces},
        {{"results", "info"}, {"RUN"}, {}, "the solution's fields and issues", cmd_results_info},
        {{"results", "forces"}, {"RUN"}, {kCaseOptional}, "the core's own force integration", cmd_results_forces},
        {{"results", "probe"}, {"RUN", "X", "Y", "Z"}, {}, "every volume field at a point", cmd_results_probe},
        {{"results", "surface"}, {"RUN"}, {kOut}, "the wall with its fields (summary)", cmd_results_surface},
        {{"results", "slice"},
         {"RUN"},
         {{"origin", 3, true, "X Y Z"}, {"normal", 3, true, "X Y Z"}, kOut},
         "a plane through the volume (summary)",
         cmd_results_slice},
        {{"results", "isosurface"},
         {"RUN"},
         {{"field", 1, true, "ID"}, {"value", 1, true, "V"}, kOut},
         "where a volume field equals V (summary)",
         cmd_results_isosurface},
        {{"results", "streamlines"},
         {"RUN"},
         {{"options", 1, false, "FILE"}, kOut},
         "streamlines (summary)",
         cmd_results_streamlines},
        {{"run"},
         {"FILE"},
         {kCase, {"dir", 1, true, "WORK"}, kTools},
         "validate, domain, mesh, solve, cross-check (exit 3, 4)",
         cmd_run},
    };
    return table;
}

const Command& find_command(const std::vector<std::string>& args) {
    const Command* best = nullptr;
    for (const Command& command : commands()) {
        if (command.words.size() > args.size()) continue;
        if (!std::equal(command.words.begin(), command.words.end(), args.begin())) continue;
        if (best == nullptr || command.words.size() > best->words.size()) best = &command;
    }
    if (best != nullptr) return *best;
    std::string subcommands;
    for (const Command& command : commands()) {
        if (command.words.size() == 2 && command.words[0] == args[0]) {
            subcommands += (subcommands.empty() ? "" : ", ") + command.words[1];
        }
    }
    if (subcommands.empty()) usage_error("unknown command '" + args[0] + "'");
    if (args.size() == 1) usage_error("'" + args[0] + "' needs one of: " + subcommands);
    usage_error("unknown command '" + args[0] + " " + args[1] + "'; '" + args[0] + "' takes: " + subcommands);
}

} // namespace

int run_cli(const std::vector<std::string>& args, std::ostream& out, std::ostream& err, const Environment& env) {
    Context context{out, err, env};
    try {
        if (args.empty()) return cmd_help(Args({}, 0, {}, {}), context);
        const Command& command = find_command(args);
        const Args parsed(args, command.words.size(), command.positionals, command.options);
        return command.run(parsed, context);
    } catch (const CliError& error) {
        err << error.what() << '\n';
        return error.exitCode();
    } catch (const std::exception& error) {
        err << "aerotrace: internal error: " << error.what() << '\n';
        return kExitFailed;
    }
}

} // namespace aerotrace
