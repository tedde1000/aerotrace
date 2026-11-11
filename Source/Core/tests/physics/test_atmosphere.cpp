#include <doctest/doctest.h>

#include "common/error.hpp"
#include "physics/atmosphere.hpp"

using namespace aero;

// Reference values: U.S. Standard Atmosphere 1976 tables.

TEST_CASE("standard atmosphere at sea level") {
    const AirState air = standard_atmosphere(0.0);
    CHECK(air.temperature == doctest::Approx(288.15));
    CHECK(air.pressure == doctest::Approx(101325.0));
    CHECK(air.density == doctest::Approx(1.2250).epsilon(1e-4));
    CHECK(air.dynamicViscosity == doctest::Approx(1.7894e-5).epsilon(1e-4));
    CHECK(air.kinematicViscosity == doctest::Approx(1.4607e-5).epsilon(1e-4));
    CHECK(air.speedOfSound == doctest::Approx(340.294).epsilon(1e-5));
}

TEST_CASE("standard atmosphere at the tropopause and above") {
    // 11 km and 20 km geopotential correspond to these geometric altitudes.
    const AirState tropopause = standard_atmosphere(11019.07);
    CHECK(tropopause.temperature == doctest::Approx(216.65).epsilon(1e-5));
    CHECK(tropopause.pressure == doctest::Approx(22632.06).epsilon(2e-4));
    CHECK(tropopause.density == doctest::Approx(0.363918).epsilon(3e-4));

    const AirState stratosphere = standard_atmosphere(20063.1);
    CHECK(stratosphere.temperature == doctest::Approx(216.65).epsilon(1e-5));
    CHECK(stratosphere.pressure == doctest::Approx(5474.89).epsilon(5e-4));

    const AirState high = standard_atmosphere(32162.0);
    CHECK(high.temperature == doctest::Approx(228.65).epsilon(2e-4));
    CHECK(high.pressure == doctest::Approx(868.02).epsilon(2e-3));
}

TEST_CASE("standard atmosphere at 1000 m geometric altitude") {
    const AirState air = standard_atmosphere(1000.0);
    CHECK(air.temperature == doctest::Approx(281.651).epsilon(1e-5));
    CHECK(air.pressure == doctest::Approx(89876.3).epsilon(1e-4));
    CHECK(air.density == doctest::Approx(1.11166).epsilon(1e-4));
}

TEST_CASE("temperature offset changes density at constant pressure") {
    const AirState standard = standard_atmosphere(0.0);
    const AirState hot = standard_atmosphere(0.0, 20.0);
    CHECK(hot.pressure == doctest::Approx(standard.pressure));
    CHECK(hot.temperature == doctest::Approx(308.15));
    CHECK(hot.density == doctest::Approx(standard.density * 288.15 / 308.15).epsilon(1e-9));
    CHECK(hot.dynamicViscosity > standard.dynamicViscosity);
}

TEST_CASE("below sea level and out of range") {
    const AirState below = standard_atmosphere(-500.0);
    CHECK(below.pressure > 101325.0);
    CHECK(below.temperature > 288.15);
    CHECK_THROWS_AS(standard_atmosphere(90000.0), Error);
    CHECK_THROWS_AS(standard_atmosphere(-5000.0), Error);
    CHECK_THROWS_AS(standard_atmosphere(0.0, -400.0), Error);
}
