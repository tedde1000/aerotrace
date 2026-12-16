#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>

#include "cli.hpp"

int main(int argc, char** argv) {
    const std::vector<std::string> args(argv + 1, argv + argc);
    aerotrace::Environment env;
    if (const char* tools = std::getenv("AEROTRACE_TOOLS")) env.tools = tools;
    return aerotrace::run_cli(args, std::cout, std::cerr, env);
}
