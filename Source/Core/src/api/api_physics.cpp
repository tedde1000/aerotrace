// C API: physics helpers.

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/json_util.hpp"
#include "physics/atmosphere.hpp"

extern "C" {

aero_status aero_atmosphere_json(double altitude_m, double temperature_offset_k, char** out_json) {
    return aero::api::guard([&] {
        const aero::AirState air = aero::standard_atmosphere(altitude_m, temperature_offset_k);
        aero::json result = aero::json::object();
        result["altitude"] = altitude_m;
        result["temperatureOffset"] = temperature_offset_k;
        result["temperature"] = air.temperature;
        result["pressure"] = air.pressure;
        result["density"] = air.density;
        result["dynamicViscosity"] = air.dynamicViscosity;
        result["kinematicViscosity"] = air.kinematicViscosity;
        result["speedOfSound"] = air.speedOfSound;
        aero::api::return_string(out_json, aero::dump_json(result));
    });
}

} // extern "C"
