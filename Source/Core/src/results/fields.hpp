#pragma once

#include <cstddef>
#include <string>
#include <vector>

#include <vtkUnstructuredGrid.h>

#include "model/case.hpp"

/// The field table: SU2's non-dimensional point arrays converted to SI units, and the
/// fields the core derives from them.
namespace aero {

enum class FieldKind { Scalar, VectorComponent, Magnitude };
const char* to_string(FieldKind kind); // scalar | vectorComponent | magnitude

/// One field. Its values live only as a vtkFloatArray named `id` in the point data of the
/// volume and/or surface grid.
struct FieldInfo {
    std::string id;
    std::string label;
    std::string unit;
    FieldKind kind = FieldKind::Scalar;
    std::string group;      ///< pressure | velocity | vorticity | turbulence | surface | mesh | solver
    std::string source;     ///< solver | derived
    std::string definition;
    bool onVolume = false;
    bool onSurface = false;
    bool hasRange = false;  ///< false when no value is finite
    double minimum = 0.0;   ///< over the finite values of both grids
    double maximum = 0.0;
    std::size_t volumeNonFinite = 0;
    std::size_t surfaceNonFinite = 0;
};

/// The volume's velocity in m/s as one 3-component array, for filters (not a field).
inline constexpr const char* kVelocityArray = "aero:velocity";

/// Converts the point arrays SU2 wrote on both grids (either may be null) to field arrays
/// in SI units with the run's free stream, removes SU2's arrays and returns the field
/// table in the documented order. Adds the issues nonDimensionalMismatch, nonFiniteValues,
/// totalPressureAboveFreeStream and inviscid.
std::vector<FieldInfo> build_fields(vtkUnstructuredGrid* volume, vtkUnstructuredGrid* surface, const Case& snapshot,
                                    const FlowState& flow, std::vector<Issue>& issues);

/// The value rounded to `digits` significant digits, locale independent ("1102.5").
std::string format_significant(double value, int digits);

/// The field with this id, or nullptr.
const FieldInfo* find_field(const std::vector<FieldInfo>& fields, const std::string& id);

} // namespace aero
