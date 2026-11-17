#pragma once

#include <ostream>
#include <string>
#include <vector>

/// aerotrace: the command-line host of AeroCore. It uses nothing but the C API (aerocore.h).
namespace aerotrace {

/// What the tool takes from its environment. main() fills it; tests set it directly.
struct Environment {
    std::string tools; ///< AEROTRACE_TOOLS: tools_json text (aerocore.h); empty when unset
};

/// Runs one command; `args` excludes the program name. Writes one JSON document to `out`
/// (help: plain text) and messages to `err`. Returns the exit code: 0 success, 1 a core call
/// or a file operation failed, 2 usage error, 3 unusable (a check said no, an engine
/// failed), 4 the solver did not converge.
int run_cli(const std::vector<std::string>& args, std::ostream& out, std::ostream& err, const Environment& env);

} // namespace aerotrace
