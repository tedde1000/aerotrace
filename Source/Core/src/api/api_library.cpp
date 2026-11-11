// C API: library-level functions.

#include <cstdlib>
#include <string>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "common/text.hpp"

#ifndef AEROCORE_VERSION
#  define AEROCORE_VERSION "0.0.0"
#endif
#ifndef AEROCORE_MODULES
#  define AEROCORE_MODULES ""
#endif

extern "C" {

const char* aero_version(void) { return AEROCORE_VERSION; }

const char* aero_last_error(void) { return aero::api::last_error(); }

void aero_string_free(char* string) { std::free(string); }

aero_status aero_build_info_json(char** out_json) {
    return aero::api::guard([&] {
        aero::json info = aero::json::object();
        info["version"] = AEROCORE_VERSION;
#if defined(__VERSION__)
        info["compiler"] = __VERSION__;
#else
        info["compiler"] = "unknown";
#endif
#if defined(AEROCORE_VTK_VERSION)
        info["vtk"] = AEROCORE_VTK_VERSION;
#else
        info["vtk"] = nullptr;
#endif
        aero::json modules = aero::json::array();
        for (const std::string& name : aero::split(AEROCORE_MODULES, ',')) {
            if (!name.empty()) modules.push_back(name);
        }
        info["modules"] = std::move(modules);
        aero::api::return_string(out_json, aero::dump_json(info));
    });
}

} // extern "C"
