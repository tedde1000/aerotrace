#include "physics/atmosphere.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <string>

#include "common/error.hpp"

namespace aero {

double sutherland_viscosity(double temperature) {
    return 1.458e-6 * std::pow(temperature, 1.5) / (temperature + 110.4);
}

double speed_of_sound(double temperature) {
    return std::sqrt(kAirGamma * kAirGasConstant * temperature);
}

AirState standard_atmosphere(double altitude, double temperatureOffset) {
    if (!(altitude >= kIsaMinAltitude && altitude <= kIsaMaxAltitude)) {
        fail(AERO_ERR_INVALID_ARGUMENT,
             "altitude must be between " + std::to_string(static_cast<int>(kIsaMinAltitude)) +
                 " m and " + std::to_string(static_cast<int>(kIsaMaxAltitude)) + " m");
    }

    // Geopotential altitude, as used by the 1976 standard's layer definitions.
    constexpr double earthRadius = 6356766.0;
    const double geopotential = earthRadius * altitude / (earthRadius + altitude);

    struct Layer {
        double base;   // geopotential altitude of the layer base, m
        double lapse;  // temperature gradient, K/m
    };
    static const Layer layers[] = {
        {0.0, -0.0065}, {11000.0, 0.0}, {20000.0, 0.0010}, {32000.0, 0.0028},
        {47000.0, 0.0}, {51000.0, -0.0028}, {71000.0, -0.0020},
    };
    constexpr std::size_t layerCount = sizeof(layers) / sizeof(layers[0]);
    constexpr double topOfModel = 84852.0;

    double temperature = 288.15;
    double pressure = 101325.0;
    for (std::size_t i = 0; i < layerCount; ++i) {
        const double layerTop = (i + 1 < layerCount) ? layers[i + 1].base : topOfModel;
        // In the lowest layer `rise` may be negative (below sea level): same gradient.
        const double rise = std::min(geopotential, layerTop) - layers[i].base;
        const double lapse = layers[i].lapse;
        if (lapse != 0.0) {
            const double next = temperature + lapse * rise;
            pressure *= std::pow(temperature / next, kStandardGravity / (kAirGasConstant * lapse));
            temperature = next;
        } else {
            pressure *= std::exp(-kStandardGravity * rise / (kAirGasConstant * temperature));
        }
        if (geopotential <= layerTop) break;
    }

    temperature += temperatureOffset;
    if (!(temperature > 0.0)) {
        fail(AERO_ERR_INVALID_ARGUMENT, "temperature offset gives a non-positive temperature");
    }
    const double density = pressure / (kAirGasConstant * temperature);
    return air_state_from(temperature, pressure, density, sutherland_viscosity(temperature));
}

AirState air_state_from(double temperature, double pressure, double density,
                        double dynamicViscosity) {
    AirState state;
    state.temperature = temperature;
    state.pressure = pressure;
    state.density = density;
    state.dynamicViscosity = dynamicViscosity;
    state.kinematicViscosity = density > 0.0 ? dynamicViscosity / density : 0.0;
    state.speedOfSound = temperature > 0.0 ? speed_of_sound(temperature) : 0.0;
    return state;
}

} // namespace aero
