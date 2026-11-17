#pragma once

#include <array>
#include <cstddef>
#include <functional>
#include <memory>
#include <ostream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include <nlohmann/json.hpp>

#include "aerocore.h"
#include "cli.hpp"

/// The pieces of the command-line tool (internal header, shared with its tests).
namespace aerotrace {

using json = nlohmann::ordered_json; // keeps the core's key order

enum ExitCode : int { kExitOk = 0, kExitFailed = 1, kExitUsage = 2, kExitUnusable = 3, kExitNotConverged = 4,
               kExitStopped = 130 };

/// Ends a command: the complete text for stderr (lines without the final newline) and the
/// exit code.
class CliError : public std::runtime_error {
public:
    CliError(int exitCode, const std::string& text) : std::runtime_error(text), exitCode_(exitCode) {}
    int exitCode() const { return exitCode_; }

private:
    int exitCode_;
};

/// "aerotrace: <message>" plus the pointer to help, exit 2.
[[noreturn]] void usage_error(const std::string& message);
/// "aerotrace: <function>: <STATUS>: <aero_last_error()>", exit 1.
[[noreturn]] void core_error(const std::string& function, aero_status status);
/// "aerotrace: <path>: IO: <message>", exit 1; with the DeepGuard hint (D-023) when access was refused.
[[noreturn]] void io_error(const std::string& path, const std::string& message, bool notPermitted);
/// The status's enum name without the AERO_ERR_ prefix ("IO", "INVALID_ARGUMENT", ...).
const char* status_name(aero_status status);

// ------------------------------------------------------------------ arguments

struct OptionSpec {
    std::string name;      ///< without "--"
    int values = 1;        ///< 1 = one value, 3 = three numbers
    bool required = false;
    std::string shown;     ///< what the value is called in the help text
};

/// The words after the command: positional arguments in order and "--name value" options.
/// Only words starting with "--" are options, so negative numbers are positional. Every
/// mistake is a usage error naming the word.
class Args {
public:
    Args(const std::vector<std::string>& words, std::size_t first, const std::vector<std::string>& positionalNames,
         const std::vector<OptionSpec>& options);

    const std::string& positional(std::size_t index) const { return positionals_.at(index); }
    bool has(const std::string& option) const;
    /// The option's values; a usage error naming the option when it was not given.
    const std::vector<std::string>& values(const std::string& option) const;
    const std::string& value(const std::string& option) const { return values(option).at(0); }

private:
    std::vector<std::string> positionals_;
    std::vector<std::pair<std::string, std::vector<std::string>>> options_;
};

/// A finite number written completely in `text` (C locale), else a usage error naming `what`.
double parse_number(const std::string& text, const std::string& what);
/// A whole number of 0 or more, else a usage error naming `what`.
long long parse_count(const std::string& text, const std::string& what);

// ------------------------------------------------------------------ the core

/// Calls a core function that returns a JSON string: its JSON, or core_error.
json core_json(const char* function, const std::function<aero_status(char**)>& call);

using GeometryHandle = std::unique_ptr<aero_geometry, void (*)(aero_geometry*)>;
using ResultsHandle = std::unique_ptr<aero_results, void (*)(aero_results*)>;
using MeshHandle = std::unique_ptr<aero_render_mesh, void (*)(aero_render_mesh*)>;

/// aero_geometry_load; optionsJson empty = null.
GeometryHandle load_geometry(const std::string& path, const std::string& optionsJson);
ResultsHandle open_results(const std::string& runDir);
/// Calls a core function that returns a render mesh: the mesh, or core_error.
MeshHandle core_mesh(const char* function, const std::function<aero_status(aero_render_mesh**)>& call);
/// {"primitive","vertices","elements","bounds":{"min","max"},"fields":[{"name","minimum","maximum"}]}.
json mesh_summary(const aero_render_mesh& mesh);
/// The mesh as a legacy ASCII VTK POLYDATA file with every field as point data (nan for
/// non-finite values).
void write_vtk(const aero_render_mesh& mesh, const std::string& path);

// ------------------------------------------------------------------ files and output

/// Opens an input file or directory; stops with the DeepGuard hint (D-023) when access is refused. A
/// path that does not exist is left to the core to report.
void check_input(const std::string& path);
/// The same for the nearest existing directory of an output path.
void check_output(const std::string& path);
/// A whole text file (case, options, tools), or io_error.
std::string read_text(const std::string& path);
std::string join_path(const std::string& directory, const std::string& name);
std::string absolute_path(const std::string& path);
void print_json(std::ostream& out, const json& value);

struct Context {
    std::ostream& out;
    std::ostream& err;
    const Environment& env;
};

// ------------------------------------------------------------- engines (process.cpp)

/// A job spec of aerocore.h (aero_meshing_prepare, aero_solver_prepare), ready to start.
struct Job {
    std::string executable;
    std::vector<std::string> arguments;
    std::string workingDirectory;
    std::vector<std::pair<std::string, std::string>> environment; // added to the CLI's own
    std::string log;                                              // absolute
};

/// How a job ended.
struct JobResult {
    int exitCode = -1;    // the engine's exit code; -1 when a signal ended it
    int signal = 0;       // the signal that ended it, or 0
    bool stopped = false; // SIGINT or SIGTERM reached the CLI while the job ran
    double seconds = 0.0; // wall-clock
};

/// The job spec's fields; a spec without them is an internal error (exit 1).
Job job_from_json(const json& spec);

/// While one exists, SIGINT, SIGTERM, SIGHUP and SIGQUIT are counted instead of ending the CLI, and
/// SIGCHLD has its default action. Guards nest: the outermost installs the handlers, resets the count
/// and restores what was there before. run_job holds one; `run` holds one for its whole run.
class StopSignals {
public:
    StopSignals();
    ~StopSignals();
    StopSignals(const StopSignals&) = delete;
    StopSignals& operator=(const StopSignals&) = delete;
};

/// Whether a stop signal arrived while the outermost StopSignals guard existed.
bool stop_requested();

/// Runs a job (CLI specification item 7): the engine in its own process group, stdout and
/// stderr into the log, onTick (may be empty) about every 200 ms while it runs and once after
/// it ends unless stopped. SIGINT or SIGTERM to the CLI sends SIGTERM to the group (SIGKILL
/// after a second signal or 10 s). An engine that cannot start is CliError exit 3, with the
/// reason also appended to the log.
JobResult run_job(const Job& job, const std::function<void()>& onTick);

// ------------------------------------------------------------- shared by the commands

/// --tools FILE, else AEROTRACE_TOOLS, else a usage error.
std::string tools_text(const Args& args, const Context& context);
/// aero_case_normalize_json of a case text.
json normalized_case(const std::string& caseText);
/// The case text with aero_domain_json's reference length, area and moment origin copied in (the
/// host's step for "auto" mode, aerocore.h), noted on stderr.
std::string copy_reference(const std::string& caseText, const json& domain, std::ostream& err);
/// The case for aero_solver_prepare: --case, with the reference copied from --geometry in "auto" mode.
std::string solver_case_text(const Args& args, Context& context);

/// The stage B pipelines (pipelines.cpp, specification item 8).
int cmd_mesh_run(const Args& args, Context& context);
int cmd_solve_run(const Args& args, Context& context);
int cmd_run(const Args& args, Context& context);

} // namespace aerotrace
