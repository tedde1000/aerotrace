#pragma once

namespace aero {

/// Thermodynamic state of air. SI units.
struct AirState {
    double temperature = 288.15;          ///< K
    double pressure = 101325.0;           ///< Pa
    double density = 1.225;               ///< kg/m^3
    double dynamicViscosity = 1.7894e-5;  ///< Pa s
    double kinematicViscosity = 1.4607e-5;///< m^2/s
    double speedOfSound = 340.294;        ///< m/s
};

constexpr double kAirGasConstant = 287.05287;  ///< J/(kg K), dry air
constexpr double kAirGamma = 1.4;              ///< ratio of specific heats
constexpr double kStandardGravity = 9.80665;   ///< m/s^2
constexpr double kIsaMinAltitude = -2000.0;    ///< m, geometric
constexpr double kIsaMaxAltitude = 80000.0;    ///< m, geometric

/// Sutherland's law for air: mu = 1.458e-6 T^1.5 / (T + 110.4).
double sutherland_viscosity(double temperature);

/// a = sqrt(gamma R T) for air.
double speed_of_sound(double temperature);

/// U.S./International Standard Atmosphere 1976 at a geometric altitude in metres.
/// `temperatureOffset` (K) is added to the standard temperature at the standard
/// pressure ("ISA+10" style hot/cold day). Throws Error(AERO_ERR_INVALID_ARGUMENT)
/// outside [kIsaMinAltitude, kIsaMaxAltitude] or for a non-positive temperature.
AirState standard_atmosphere(double altitude, double temperatureOffset = 0.0);

/// Completes a state from user-supplied temperature, pressure, density and
/// viscosity (kinematic viscosity and speed of sound are derived).
AirState air_state_from(double temperature, double pressure, double density,
                        double dynamicViscosity);

} // namespace aero
