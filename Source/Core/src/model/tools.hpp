#pragma once

#include <string>
#include <utility>
#include <vector>

#include "common/json_util.hpp"

namespace aero {

/// The external engines as the host configured them (`tools_json` of the C API):
/// {"gmsh": "/path/gmsh" | ["/usr/bin/python3", "/path/gmsh-run.py"],
///  "su2":  "/path/SU2_CFD" | [...], "threads": 8}
/// A command is an executable followed by fixed leading arguments.
struct Tools {
    std::vector<std::string> gmsh;
    std::vector<std::string> su2;
    int threads = 0;  ///< 0 = let the core decide
};

/// Throws Error(AERO_ERR_INVALID_JSON / AERO_ERR_INVALID_ARGUMENT) on malformed input.
/// Missing tools are left empty; make_job_spec rejects an empty command.
Tools parse_tools(const char* toolsJsonText);

using StringPairs = std::vector<std::pair<std::string, std::string>>;

/// Builds the job spec documented in aerocore.h:
/// {"tool","executable","arguments":[...],"workingDirectory","environment":{},
///  "log","outputs":{}}. "arguments" is the command's leading arguments followed by
/// `arguments`. Throws Error(AERO_ERR_INVALID_ARGUMENT) if `command` is empty.
json make_job_spec(const std::string& tool, const std::vector<std::string>& command,
                   const std::vector<std::string>& arguments,
                   const std::string& workingDirectory, const StringPairs& environment,
                   const std::string& logName, const StringPairs& outputs);

} // namespace aero
