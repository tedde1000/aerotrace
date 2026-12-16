#pragma once

#include <algorithm>
#include <array>
#include <filesystem>
#include <functional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include <vtkCellType.h>
#include <vtkFloatArray.h>
#include <vtkIdList.h>
#include <vtkNew.h>
#include <vtkPointData.h>
#include <vtkPoints.h>
#include <vtkSmartPointer.h>
#include <vtkUnstructuredGrid.h>
#include <vtkXMLUnstructuredGridReader.h>
#include <vtkXMLUnstructuredGridWriter.h>

#include "../test_support.hpp"
#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "model/case.hpp"

// Helpers shared by the results tests. Each test builds its run directory under
// test_tmp_dir(): VTU files copied from tests/data/results/ (tiny: the real su2-tiny run;
// wing-draft: the pinned 3-D wing surface with its own snapshot) or generated here.
namespace results_test {

namespace fs = std::filesystem;

inline std::string data_path(const std::string& relative) { return aero::join_path(test_data_dir(), relative); }

/// A new, empty directory under test_tmp_dir().
inline std::string fresh_dir(const std::string& name) {
    const fs::path path = fs::u8path(aero::join_path(test_tmp_dir(), "results-" + name));
    fs::remove_all(path);
    fs::create_directories(path);
    return path.u8string();
}

inline void copy_data(const std::string& relative, const std::string& dir, const std::string& name) {
    fs::copy_file(fs::u8path(data_path(relative)), fs::u8path(aero::join_path(dir, name)),
                  fs::copy_options::overwrite_existing);
}

/// tiny's snapshot: the default case with speed 30, alpha 5 deg, reference area 4 m^2,
/// length 1 m and moment origin (0.25, 0, 0) (as in su2-tiny's config.cfg).
inline aero::Case tiny_case() {
    aero::Case value = aero::default_case();
    value.flow.speed = 30.0;
    value.flow.alphaDeg = 5.0;
    value.reference.area = 4.0;
    value.reference.length = 1.0;
    value.reference.momentOrigin = {0.25, 0.0, 0.0};
    return value;
}

/// Generated grids: manual fluid, density 2 kg/m^3, speed 3 m/s (never 1, so that a
/// missing conversion fails).
inline aero::Case generated_case() {
    aero::Case value = aero::default_case();
    value.fluid.mode = aero::FluidMode::Manual;
    value.fluid.density = 2.0;
    value.flow.speed = 3.0;
    value.flow.alphaDeg = 0.0;
    value.reference.area = 4.0;
    value.reference.length = 1.0;
    return value;
}

inline void write_snapshot(const std::string& dir, const aero::Case& value) {
    aero::write_file(aero::join_path(dir, "case.snapshot.json"), aero::dump_json_pretty(aero::case_to_json(value)));
}

/// A run directory holding tiny's VTU files (as chosen) and a snapshot of `value`.
inline std::string tiny_run(const std::string& name, bool volume = true, bool surface = true,
                            const aero::Case& value = tiny_case()) {
    const std::string dir = fresh_dir(name);
    if (volume) copy_data("results/tiny/flow.vtu", dir, "flow.vtu");
    if (surface) copy_data("results/tiny/surface_flow.vtu", dir, "surface_flow.vtu");
    write_snapshot(dir, value);
    return dir;
}

/// A run directory holding the pinned wing-draft surface and its own snapshot.
inline std::string wing_run(const std::string& name) {
    const std::string dir = fresh_dir(name);
    copy_data("results/wing-draft/surface_flow.vtu", dir, "surface_flow.vtu");
    copy_data("results/wing-draft/case.snapshot.json", dir, "case.snapshot.json");
    return dir;
}

inline vtkSmartPointer<vtkUnstructuredGrid> read_grid(const std::string& path) {
    vtkNew<vtkXMLUnstructuredGridReader> reader;
    reader->SetFileName(path.c_str());
    reader->Update();
    auto grid = vtkSmartPointer<vtkUnstructuredGrid>::New();
    grid->ShallowCopy(reader->GetOutput());
    return grid;
}

/// Written like SU2 writes: raw appended binary, UInt64 headers, no compression.
inline void write_grid(vtkUnstructuredGrid* grid, const std::string& path) {
    vtkNew<vtkXMLUnstructuredGridWriter> writer;
    writer->SetInputData(grid);
    writer->SetFileName(path.c_str());
    writer->SetDataModeToAppended();
    writer->EncodeAppendedDataOff();
    writer->SetHeaderTypeToUInt64();
    writer->SetCompressorTypeToNone();
    if (writer->Write() != 1) throw std::runtime_error("cannot write " + path);
}

/// Adds (or replaces) a float point array computed from each point's coordinates.
inline void set_point_array(vtkUnstructuredGrid* grid, const char* name, int components,
                            const std::function<void(const double* point, double* value)>& compute) {
    vtkNew<vtkFloatArray> array;
    array->SetName(name);
    array->SetNumberOfComponents(components);
    array->SetNumberOfTuples(grid->GetNumberOfPoints());
    std::array<double, 9> value{};
    for (vtkIdType point = 0; point < grid->GetNumberOfPoints(); ++point) {
        double position[3];
        grid->GetPoint(point, position);
        compute(position, value.data());
        for (int component = 0; component < components; ++component) {
            array->SetComponent(point, component, value[static_cast<std::size_t>(component)]);
        }
    }
    grid->GetPointData()->AddArray(array);
}

/// The arrays an inviscid SU2 run writes, consistent with SU2's non-dimensionalisation:
/// Pressure = Cp / 2, Velocity = V / V_inf, Density = 1.
inline void set_su2_arrays(vtkUnstructuredGrid* grid, const std::function<double(const double*)>& cp,
                           const std::function<void(const double*, double*)>& velocity) {
    set_point_array(grid, "Pressure", 1, [&](const double* p, double* v) { v[0] = 0.5 * cp(p); });
    set_point_array(grid, "Velocity", 3, velocity);
    set_point_array(grid, "Pressure_Coefficient", 1, [&](const double* p, double* v) { v[0] = cp(p); });
    set_point_array(grid, "Density", 1, [](const double*, double* v) { v[0] = 1.0; });
}

/// Tetrahedra filling the box [lo, hi] with n x n x n cubes of six tetrahedra each
/// (Freudenthal split: conforming between neighbouring cubes).
inline vtkSmartPointer<vtkUnstructuredGrid> tet_box(int n, const std::array<double, 3>& lo,
                                                     const std::array<double, 3>& hi) {
    auto grid = vtkSmartPointer<vtkUnstructuredGrid>::New();
    vtkNew<vtkPoints> points;
    const int side = n + 1;
    for (int k = 0; k < side; ++k) {
        for (int j = 0; j < side; ++j) {
            for (int i = 0; i < side; ++i) {
                points->InsertNextPoint(lo[0] + (hi[0] - lo[0]) * i / n, lo[1] + (hi[1] - lo[1]) * j / n,
                                        lo[2] + (hi[2] - lo[2]) * k / n);
            }
        }
    }
    grid->SetPoints(points);
    const auto id = [side](int i, int j, int k) { return static_cast<vtkIdType>((k * side + j) * side + i); };
    // Paths from corner (0,0,0) to (1,1,1) along the three axes in every order.
    const int orders[6][3] = {{0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}};
    for (int k = 0; k < n; ++k) {
        for (int j = 0; j < n; ++j) {
            for (int i = 0; i < n; ++i) {
                for (const auto& order : orders) {
                    int corner[3] = {0, 0, 0};
                    vtkIdType tet[4];
                    tet[0] = id(i, j, k);
                    for (int step = 0; step < 3; ++step) {
                        corner[order[step]] = 1;
                        tet[step + 1] = id(i + corner[0], j + corner[1], k + corner[2]);
                    }
                    grid->InsertNextCell(VTK_TETRA, 4, tet);
                }
            }
        }
    }
    return grid;
}

/// Closed box [0,a] x [0,b] x [0,c] made of six quadrilaterals wound outward.
inline vtkSmartPointer<vtkUnstructuredGrid> quad_box(double a, double b, double c) {
    auto grid = vtkSmartPointer<vtkUnstructuredGrid>::New();
    vtkNew<vtkPoints> points;
    for (int corner = 0; corner < 8; ++corner) {
        points->InsertNextPoint((corner & 1) ? a : 0.0, (corner & 2) ? b : 0.0, (corner & 4) ? c : 0.0);
    }
    grid->SetPoints(points);
    // Corner index = x + 2y + 4z; each face counter-clockwise seen from outside.
    const vtkIdType faces[6][4] = {{0, 4, 6, 2}, {1, 3, 7, 5}, {0, 1, 5, 4},
                                   {2, 6, 7, 3}, {0, 2, 3, 1}, {4, 5, 7, 6}};
    for (const auto& face : faces) grid->InsertNextCell(VTK_QUAD, 4, face);
    return grid;
}

/// The same grid with every cell's corner order reversed (all windings flipped).
inline vtkSmartPointer<vtkUnstructuredGrid> reversed_winding(vtkUnstructuredGrid* grid) {
    auto result = vtkSmartPointer<vtkUnstructuredGrid>::New();
    result->SetPoints(grid->GetPoints());
    result->GetPointData()->ShallowCopy(grid->GetPointData());
    vtkNew<vtkIdList> ids;
    for (vtkIdType cell = 0; cell < grid->GetNumberOfCells(); ++cell) {
        grid->GetCellPoints(cell, ids);
        std::vector<vtkIdType> corners(ids->begin(), ids->end());
        std::reverse(corners.begin(), corners.end());
        result->InsertNextCell(grid->GetCellType(cell), static_cast<vtkIdType>(corners.size()), corners.data());
    }
    return result;
}

/// The same grid without one cell.
inline vtkSmartPointer<vtkUnstructuredGrid> without_cell(vtkUnstructuredGrid* grid, vtkIdType removed) {
    auto result = vtkSmartPointer<vtkUnstructuredGrid>::New();
    result->SetPoints(grid->GetPoints());
    result->GetPointData()->ShallowCopy(grid->GetPointData());
    vtkNew<vtkIdList> ids;
    for (vtkIdType cell = 0; cell < grid->GetNumberOfCells(); ++cell) {
        if (cell == removed) continue;
        grid->GetCellPoints(cell, ids);
        result->InsertNextCell(grid->GetCellType(cell), ids);
    }
    return result;
}

/// The status and message of the aero::Error that `body` throws; AERO_OK if none.
template <class Body>
std::pair<aero_status, std::string> error_of(Body&& body) {
    try {
        body();
    } catch (const aero::Error& error) {
        return {error.code(), error.what()};
    }
    return {AERO_OK, std::string()};
}

inline bool contains(const std::string& text, const std::string& part) { return text.find(part) != std::string::npos; }

} // namespace results_test
