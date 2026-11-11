#include "model/tools.hpp"

namespace aero {

namespace {

std::vector<std::string> read_command(const json& root, const char* key) {
    std::vector<std::string> command;
    const auto it = root.find(key);
    if (it == root.end() || it->is_null()) return command;
    if (it->is_string()) {
        const std::string value = it->get<std::string>();
        if (!value.empty()) command.push_back(value);
        return command;
    }
    if (it->is_array()) {
        for (const json& item : *it) {
            if (!item.is_string()) {
                fail(AERO_ERR_INVALID_ARGUMENT,
                     std::string("tools.") + key + ": expected a string or an array of strings");
            }
            command.push_back(item.get<std::string>());
        }
        return command;
    }
    fail(AERO_ERR_INVALID_ARGUMENT,
         std::string("tools.") + key + ": expected a string or an array of strings");
}

} // namespace

Tools parse_tools(const char* toolsJsonText) {
    const json root = parse_json(toolsJsonText, "tools");
    if (!root.is_object()) fail(AERO_ERR_INVALID_ARGUMENT, "tools: expected an object");
    Tools tools;
    tools.gmsh = read_command(root, "gmsh");
    tools.su2 = read_command(root, "su2");
    const JsonReader reader(root, "tools", AERO_ERR_INVALID_ARGUMENT);
    tools.threads = reader.integer("threads", 0);
    if (tools.threads < 0 || tools.threads > 1024) {
        fail(AERO_ERR_INVALID_ARGUMENT, "tools.threads: expected a value between 0 and 1024");
    }
    return tools;
}

json make_job_spec(const std::string& tool, const std::vector<std::string>& command,
                   const std::vector<std::string>& arguments,
                   const std::string& workingDirectory, const StringPairs& environment,
                   const std::string& logName, const StringPairs& outputs) {
    if (command.empty() || command.front().empty()) {
        fail(AERO_ERR_INVALID_ARGUMENT,
             "no executable configured for '" + tool + "': set its path in the tool settings");
    }
    json allArguments = json::array();
    for (std::size_t i = 1; i < command.size(); ++i) allArguments.push_back(command[i]);
    for (const std::string& argument : arguments) allArguments.push_back(argument);

    json environmentObject = json::object();
    for (const auto& entry : environment) environmentObject[entry.first] = entry.second;
    json outputsObject = json::object();
    for (const auto& entry : outputs) outputsObject[entry.first] = entry.second;

    json spec = json::object();
    spec["tool"] = tool;
    spec["executable"] = command.front();
    spec["arguments"] = std::move(allArguments);
    spec["workingDirectory"] = workingDirectory;
    spec["environment"] = std::move(environmentObject);
    spec["log"] = logName;
    spec["outputs"] = std::move(outputsObject);
    return spec;
}

} // namespace aero
