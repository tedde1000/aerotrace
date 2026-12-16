// The pipelines of CLI stage B (specification item 8): mesh run, solve run and run. Each starts its
// engine with run_job, reports progress on stderr while it runs and prints one document.

#include <chrono>
#include <cmath>
#include <cstdint>
#include <exception>
#include <fstream>
#include <functional>
#include <iomanip>
#include <sstream>
#include <string>
#include <utility>

#include "internal.hpp"

namespace aerotrace {
namespace {

using Clock = std::chrono::steady_clock;

/// What a step prints, and its exit code.
struct Step {
    json value;
    int code = kExitOk;
};

/// Reads what an engine appended to its log since the last call.
class LogTail {
public:
    explicit LogTail(std::string path) : path_(std::move(path)) {}

    /// The new complete lines; with `all`, also an unterminated last line.
    std::string next(bool all) {
        std::ifstream in(path_, std::ios::binary);
        if (!in) return {};
        in.seekg(0, std::ios::end);
        const std::streamoff size = in.tellg();
        if (size <= offset_) return {};
        in.seekg(offset_);
        std::string chunk(static_cast<std::size_t>(size - offset_), '\0');
        in.read(&chunk[0], static_cast<std::streamsize>(chunk.size()));
        chunk.resize(static_cast<std::size_t>(in.gcount()));
        std::size_t end = chunk.size();
        if (!all) {
            const std::size_t newline = chunk.rfind('\n');
            if (newline == std::string::npos) return {};
            end = newline + 1;
        }
        offset_ += static_cast<std::streamoff>(end);
        return chunk.substr(0, end);
    }

private:
    std::string path_;
    std::streamoff offset_ = 0;
};

/// The member `key` of an object, or null.
json member(const json& object, const char* key) {
    return object.is_object() && object.contains(key) ? object.at(key) : json(nullptr);
}

/// A number for a progress line (a coefficient may be {"total",...}): six digits, or "-".
std::string number_text(const json& value) {
    const json number = value.is_object() ? member(value, "total") : value;
    if (!number.is_number()) return "-";
    std::ostringstream text;
    text << std::setprecision(6) << number.get<double>();
    return text.str();
}

std::string seconds_text(double seconds) {
    std::ostringstream text;
    text << std::fixed << std::setprecision(1) << seconds;
    return text.str();
}

/// How an engine that did not finish normally ended.
std::string ending(const json& spec, const JobResult& result) {
    const std::string engine = spec.value("tool", std::string("the engine"));
    if (result.signal != 0) return engine + " was ended by signal " + std::to_string(result.signal);
    return engine + " exited with code " + std::to_string(result.exitCode);
}

bool finished_normally(const JobResult& result) {
    return !result.stopped && result.signal == 0 && result.exitCode == 0;
}

/// The fields every engine step reports about its job.
json job_fields(const json& spec, const JobResult& result) {
    json value = json::object();
    value["job"] = spec;
    value["exit"] = result.signal == 0 ? json(result.exitCode) : json(nullptr);
    value["signal"] = result.signal == 0 ? json(nullptr) : json(result.signal);
    value["seconds"] = result.seconds;
    if (result.stopped) value["stopped"] = true;
    return value;
}

/// A core call after its engine failed: its JSON, or null with the reason on stderr.
json best_effort(const char* function, const std::function<aero_status(char**)>& call, std::ostream& err) {
    try {
        return core_json(function, call);
    } catch (const CliError& error) {
        err << error.what() << '\n';
        return nullptr;
    }
}

/// The D-014 labels: what a result can be trusted for.
json labels(const json& normalized, const json& convergence) {
    const std::string preset = normalized.at("mesh").at("preset").get<std::string>();
    const std::string physics = normalized.at("solver").at("physics").get<std::string>();
    json value = json::object();
    value["meshPreset"] = preset;
    value["physics"] = physics;
    value["convergence"] = convergence;
    value["indicative"] = preset == "draft";
    value["dragReliable"] = !(physics == "inviscid" || preset == "draft");
    return value;
}

// ------------------------------------------------------------------ mesh

struct MeshOutput {
    json warnings = json::array();
    json errors = json::array();
    json fraction; // the last progress fraction reported, null before the first
    bool unreadable = false;
};

/// Passes new log text through aero_meshing_parse_output and reports it on stderr. Never throws:
/// it runs between waits for Gmsh, where an exception would stop Gmsh (run_job).
void take_mesh_output(const std::string& text, MeshOutput& output, std::ostream& err) {
    if (text.empty()) return;
    try {
        const json parsed = core_json("aero_meshing_parse_output",
                                      [&](char** out) { return aero_meshing_parse_output(text.c_str(), out); });
        for (const json& event : parsed.at("events")) {
            const std::string kind = event.value("kind", std::string());
            const std::string message = event.value("message", std::string());
            if (kind == "progress") {
                const json fraction = member(event, "fraction");
                if (!fraction.is_number() || fraction == output.fraction) continue;
                output.fraction = fraction;
                err << "mesh: " << message << " (" << std::lround(fraction.get<double>() * 100.0) << " %)\n";
            } else if (kind == "warning") {
                output.warnings.push_back(message);
                err << "mesh: warning: " << message << '\n';
            } else if (kind == "error") {
                output.errors.push_back(message);
                err << "mesh: error: " << message << '\n';
            }
        }
    } catch (const std::exception& error) {
        if (!output.unreadable) {
            err << "aerotrace: note: part of the mesher's log could not be read (" << error.what() << ")\n";
        }
        output.unreadable = true;
    }
}

Step mesh_step(const aero_geometry* geometry, const std::string& caseText, const std::string& dir,
               const std::string& tools, Context& context) {
    const json spec = core_json("aero_meshing_prepare", [&](char** out) {
        return aero_meshing_prepare(geometry, caseText.c_str(), dir.c_str(), tools.c_str(), out);
    });
    const Job job = job_from_json(spec);
    context.err << "mesh: running " << job.executable << " in " << job.workingDirectory << '\n';
    LogTail tail(job.log);
    MeshOutput output;
    const JobResult result = run_job(job, [&] { take_mesh_output(tail.next(false), output, context.err); });
    if (!result.stopped) take_mesh_output(tail.next(true), output, context.err);

    Step step;
    step.value = job_fields(spec, result);
    step.value["events"] = json::object({{"warnings", output.warnings}, {"errors", output.errors}});
    step.value["report"] = nullptr;
    if (result.stopped) {
        step.code = kExitStopped;
        return step;
    }
    const bool normal = finished_normally(result);
    const auto report = [&](char** out) { return aero_meshing_report_json(dir.c_str(), out); };
    step.value["report"] = normal ? core_json("aero_meshing_report_json", report)
                                  : best_effort("aero_meshing_report_json", report, context.err);
    const json verdict = member(step.value["report"], "verdict");
    if (normal) {
        context.err << "mesh: done in " << seconds_text(result.seconds) << " s: "
                    << number_text(member(step.value["report"], "cells")) << " cells, verdict "
                    << (verdict.is_string() ? verdict.get<std::string>() : std::string("-")) << '\n';
        // Why the verdict is what it is: the report's warnings and errors. Since D-037 a wall
        // volume 2-10 % off is a warning that lets the pipeline go on, so it must be seen here.
        const json issues = member(step.value["report"], "issues");
        if (issues.is_array()) {
            for (const json& issue : issues) {
                const json severity = member(issue, "severity");
                const json message = member(issue, "message");
                if (!severity.is_string() || !message.is_string() || severity == "info") continue;
                context.err << "mesh: report " << severity.get<std::string>() << ": " << message.get<std::string>()
                            << '\n';
            }
        }
    } else {
        context.err << "mesh: " << ending(spec, result) << '\n';
    }
    const bool unusable = verdict.is_string() && verdict.get<std::string>() == "unusable";
    step.code = (!normal || !output.errors.empty() || unusable) ? kExitUnusable : kExitOk;
    return step;
}

// ------------------------------------------------------------------ solve

/// Reports SU2's progress on stderr, reading its history at most once a second. Never throws: it
/// runs between waits for SU2, where an exception would stop SU2 (run_job).
class SolveProgress {
public:
    SolveProgress(std::string caseText, std::string runDir, std::ostream& err)
        : caseText_(std::move(caseText)), runDir_(std::move(runDir)), err_(err) {}

    void poll(bool force) {
        const Clock::time_point now = Clock::now();
        if (!force && polled_ && now - last_ < std::chrono::seconds(1)) return;
        polled_ = true;
        last_ = now;
        try {
            const json history = core_json("aero_solver_history_json", [&](char** out) {
                return aero_solver_history_json(runDir_.c_str(), rows_, out);
            });
            const std::int64_t rows = history.at("rows").get<std::int64_t>();
            if (rows <= rows_) return;
            rows_ = rows;
            const json status = core_json("aero_solver_status_json", [&](char** out) {
                return aero_solver_status_json(caseText_.c_str(), runDir_.c_str(), out);
            });
            const json iterations = member(status, "iterations");
            if (!iterations.is_number() || iterations.get<std::int64_t>() == iteration_) return;
            iteration_ = iterations.get<std::int64_t>();
            const json coefficients = member(status, "coefficients");
            err_ << "solve: iteration " << iteration_ << ", " << status.value("state", std::string("-")) << ", cl "
                 << number_text(member(coefficients, "cl")) << ", cd " << number_text(member(coefficients, "cd"))
                 << '\n';
        } catch (const std::exception&) {
            // SU2 is writing its history; the next poll reads it again.
        }
    }

private:
    std::string caseText_;
    std::string runDir_;
    std::ostream& err_;
    std::int64_t rows_ = 0;
    std::int64_t iteration_ = -1;
    bool polled_ = false;
    Clock::time_point last_{};
};

Step solve_step(const std::string& caseText, const std::string& meshPath, const std::string& dir,
                const std::string& tools, Context& context) {
    const json normalized = normalized_case(caseText);
    const json spec = core_json("aero_solver_prepare", [&](char** out) {
        return aero_solver_prepare(caseText.c_str(), meshPath.c_str(), dir.c_str(), tools.c_str(), out);
    });
    const Job job = job_from_json(spec);
    context.err << "solve: running " << job.executable << " in " << job.workingDirectory << '\n';
    SolveProgress progress(caseText, dir, context.err);
    const JobResult result = run_job(job, [&] { progress.poll(false); });
    if (!result.stopped) progress.poll(true);

    Step step;
    step.value = job_fields(spec, result);
    const bool normal = finished_normally(result);
    const auto status = [&](char** out) { return aero_solver_status_json(caseText.c_str(), dir.c_str(), out); };
    step.value["status"] = normal ? core_json("aero_solver_status_json", status)
                                  : best_effort("aero_solver_status_json", status, context.err);
    step.value["forces"] = nullptr;
    if (normal) {
        step.value["forces"] = core_json("aero_solver_forces_json", [&](char** out) {
            return aero_solver_forces_json(caseText.c_str(), dir.c_str(), out);
        });
    }
    const json state = member(step.value["status"], "state");
    step.value["labels"] = labels(normalized, state);
    if (result.stopped) {
        step.code = kExitStopped;
        return step;
    }
    if (!normal) {
        context.err << "solve: " << ending(spec, result) << '\n';
        step.code = kExitUnusable;
        return step;
    }
    const json coefficients = member(step.value["forces"], "coefficients");
    const std::string stateText = state.is_string() ? state.get<std::string>() : std::string("-");
    context.err << "solve: done in " << seconds_text(result.seconds) << " s: " << stateText << ", cl "
                << number_text(member(coefficients, "cl")) << ", cd " << number_text(member(coefficients, "cd"))
                << '\n';
    step.code = stateText == "converged" ? kExitOk : kExitNotConverged;
    if (step.code == kExitNotConverged) {
        context.err << "solve: the run is \"" << stateText << "\", not converged: label its results as such.\n";
    }
    return step;
}

int finish(Context& context, const Step& step) {
    print_json(context.out, step.value);
    if (step.code == kExitStopped) context.err << "aerotrace: stopped\n";
    return step.code;
}

} // namespace

int cmd_mesh_run(const Args& args, Context& context) {
    const std::string tools = tools_text(args, context); // a usage error comes before any file is read
    const std::string text = read_text(args.value("case"));
    const std::string dir = absolute_path(args.value("dir"));
    check_output(dir);
    const GeometryHandle geometry = load_geometry(args.positional(0), "");
    return finish(context, mesh_step(geometry.get(), text, dir, tools, context));
}

int cmd_solve_run(const Args& args, Context& context) {
    const std::string tools = tools_text(args, context);
    const std::string mesh = absolute_path(args.value("mesh"));
    check_input(mesh);
    const std::string dir = absolute_path(args.value("dir"));
    check_output(dir);
    const std::string text = solver_case_text(args, context);
    return finish(context, solve_step(text, mesh, dir, tools, context));
}

int cmd_run(const Args& args, Context& context) {
    const std::string tools = tools_text(args, context);
    const std::string text = read_text(args.value("case"));
    const std::string& geometryPath = args.positional(0);
    check_input(geometryPath);
    const std::string work = absolute_path(args.value("dir"));
    check_output(work);

    // From here on every failure or stop prints what there is, with "stoppedAt" (specification
    // item 8). A stop during a core call between engines takes effect before the next step.
    StopSignals stopSignals;
    json value = json::object();
    for (const char* key : {"case", "geometry", "domain", "mesh", "solver", "crossCheck", "labels"}) {
        value[key] = nullptr;
    }
    std::string stage = "geometry";
    const auto stop = [&](int code) {
        value["stoppedAt"] = stage;
        print_json(context.out, value);
        if (code == kExitStopped) context.err << "aerotrace: stopped\n";
        return code;
    };
    try {
        const GeometryHandle geometry = load_geometry(geometryPath, "");
        value["geometry"] = core_json("aero_geometry_validate_json", [&](char** out) {
            return aero_geometry_validate_json(geometry.get(), out);
        });
        if (!value["geometry"].value("meshable", false)) {
            context.err << "run: the geometry is not meshable (see \"geometry\")\n";
            return stop(kExitUnusable);
        }

        stage = "domain";
        if (stop_requested()) return stop(kExitStopped);
        value["domain"] = core_json("aero_domain_json", [&](char** out) {
            return aero_domain_json(geometry.get(), text.c_str(), out);
        });
        const json normalized = normalized_case(text);
        const bool automatic = normalized.at("reference").at("mode") == "auto";
        const std::string caseText = automatic ? copy_reference(text, value["domain"], context.err) : text;
        value["case"] = json::parse(caseText);
        value["labels"] = labels(normalized, nullptr);

        stage = "mesh";
        if (stop_requested()) return stop(kExitStopped);
        const std::string meshDir = join_path(work, "mesh");
        const Step mesh = mesh_step(geometry.get(), caseText, meshDir, tools, context);
        value["mesh"] = mesh.value;
        if (mesh.code != kExitOk) return stop(mesh.code);

        stage = "solver";
        if (stop_requested()) return stop(kExitStopped);
        const std::string meshName = mesh.value.at("job").at("outputs").at("mesh").get<std::string>();
        const std::string meshPath = !meshName.empty() && meshName.front() == '/' ? meshName : join_path(meshDir, meshName);
        const std::string runDir = join_path(work, "run");
        const Step solver = solve_step(caseText, meshPath, runDir, tools, context);
        value["solver"] = solver.value;
        value["labels"] = solver.value.at("labels");
        if (solver.code != kExitOk && solver.code != kExitNotConverged) return stop(solver.code);

        stage = "crossCheck";
        if (stop_requested()) return stop(kExitStopped);
        const ResultsHandle results = open_results(runDir);
        value["crossCheck"] = core_json("aero_results_integrate_forces_json", [&](char** out) {
            return aero_results_integrate_forces_json(results.get(), caseText.c_str(), out);
        });
        context.err << "run: cross-check: cl " << number_text(member(member(solver.value["forces"], "coefficients"), "cl"))
                    << " from SU2, "
                    << number_text(member(member(value["crossCheck"], "coefficients"), "cl"))
                    << " from the core's integration of the surface\n";
        print_json(context.out, value);
        return solver.code;
    } catch (const CliError& error) {
        context.err << error.what() << '\n';
        return stop(error.exitCode());
    } catch (const std::exception& error) {
        context.err << "aerotrace: internal error: " << error.what() << '\n';
        return stop(kExitFailed);
    }
}

} // namespace aerotrace
