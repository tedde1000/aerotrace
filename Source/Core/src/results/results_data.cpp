#include "results/results_data.hpp"

#include <algorithm>
#include <chrono>
#include <string>
#include <vector>

#include <vtkAbstractArray.h>
#include <vtkCellType.h>
#include <vtkCommand.h>
#include <vtkDataArray.h>
#include <vtkExecutive.h>
#include <vtkNew.h>
#include <vtkPointData.h>
#include <vtkPoints.h>
#include <vtkStaticCellLocator.h>
#include <vtkStaticPointLocator.h>
#include <vtkXMLUnstructuredGridReader.h>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "results/vtk_messages.hpp"

namespace aero {
namespace {

using results_detail::describe_errors;
using results_detail::VtkMessageLog;

/// Plural name of a VTK cell type for messages; empty for types not named here.
std::string cell_type_name(int type) {
    switch (type) {
    case VTK_VERTEX: return "vertices";
    case VTK_POLY_VERTEX: return "point clouds";
    case VTK_LINE: return "lines";
    case VTK_POLY_LINE: return "polylines";
    case VTK_TRIANGLE: return "triangles";
    case VTK_TRIANGLE_STRIP: return "triangle strips";
    case VTK_POLYGON: return "polygons";
    case VTK_QUAD: return "quadrilaterals";
    case VTK_TETRA: return "tetrahedra";
    case VTK_HEXAHEDRON: return "hexahedra";
    case VTK_WEDGE: return "prisms";
    case VTK_PYRAMID: return "pyramids";
    default: return std::string();
    }
}

/// Number of corners of the cell types this module reads; 0 for every other type.
vtkIdType corner_count(int type, bool surface) {
    if (surface) {
        if (type == VTK_TRIANGLE) return 3;
        if (type == VTK_QUAD) return 4;
        return 0;
    }
    switch (type) {
    case VTK_TETRA: return 4;
    case VTK_PYRAMID: return 5;
    case VTK_WEDGE: return 6;
    case VTK_HEXAHEDRON: return 8;
    default: return 0;
    }
}

[[noreturn]] void fail_cell_type(int type, const char* fileName, bool surface) {
    const std::string name = cell_type_name(type);
    const std::string found = (name.empty() ? std::string("cells") : name) + " (VTK cell type " +
                              std::to_string(type) + ")";
    if (surface) {
        fail(AERO_ERR_UNSUPPORTED, std::string(fileName) + " contains " + found +
                                       ": AeroCore reads walls made of triangles and quadrilaterals. A "
                                       "two-dimensional run writes lines and is not supported.");
    }
    fail(AERO_ERR_UNSUPPORTED, std::string(fileName) + " contains " + found +
                                   ": AeroCore reads volumes made of tetrahedra, prisms, pyramids and hexahedra. A "
                                   "two-dimensional run writes triangles or quadrilaterals and is not supported.");
}

void check_cells(vtkUnstructuredGrid& grid, const char* fileName, bool surface) {
    const vtkIdType points = grid.GetNumberOfPoints();
    const vtkIdType cells = grid.GetNumberOfCells();
    if (points == 0 || cells == 0) {
        fail(AERO_ERR_FORMAT, std::string(fileName) + " holds " + std::to_string(points) + " points and " +
                                  std::to_string(cells) +
                                  " cells: it is empty or was not written completely. If SU2 is still running, "
                                  "the file may be being rewritten: open it again.");
    }
    for (vtkIdType cell = 0; cell < cells; ++cell) {
        const int type = grid.GetCellType(cell);
        const vtkIdType corners = corner_count(type, surface);
        if (corners == 0) fail_cell_type(type, fileName, surface);
        vtkIdType count = 0;
        const vtkIdType* ids = nullptr;
        grid.GetCellPoints(cell, count, ids);
        if (count != corners) {
            fail(AERO_ERR_FORMAT, std::string(fileName) + ": cell " + std::to_string(cell) + " is one of the " +
                                      cell_type_name(type) + " but has " + std::to_string(count) + " corners instead of " +
                                      std::to_string(corners) + ".");
        }
        for (vtkIdType corner = 0; corner < count; ++corner) {
            if (ids[corner] < 0 || ids[corner] >= points) {
                fail(AERO_ERR_FORMAT, std::string(fileName) + ": cell " + std::to_string(cell) +
                                          " refers to point " + std::to_string(ids[corner]) + ", but the file has " +
                                          std::to_string(points) + " points.");
            }
        }
    }
}

void check_point_arrays(vtkUnstructuredGrid& grid, const char* fileName) {
    vtkPointData* data = grid.GetPointData();
    const vtkIdType points = grid.GetNumberOfPoints();
    for (int index = 0; index < data->GetNumberOfArrays(); ++index) {
        vtkAbstractArray* array = data->GetAbstractArray(index);
        const char* rawName = array->GetName();
        const std::string name = rawName != nullptr ? rawName : "";
        if (name.empty()) fail(AERO_ERR_FORMAT, std::string(fileName) + " has a point array without a name.");
        if (vtkDataArray::SafeDownCast(array) == nullptr) {
            fail(AERO_ERR_FORMAT, std::string(fileName) + ": the point array " + name + " is not numeric.");
        }
        if (array->GetNumberOfTuples() != points) {
            fail(AERO_ERR_FORMAT, std::string(fileName) + ": the point array " + name + " has " +
                                      std::to_string(array->GetNumberOfTuples()) + " values for " +
                                      std::to_string(points) + " points.");
        }
    }
}

vtkSmartPointer<vtkUnstructuredGrid> read_grid(const std::string& path, const char* fileName,
                                               std::vector<Issue>& issues) {
    vtkNew<VtkMessageLog> log;
    vtkNew<vtkXMLUnstructuredGridReader> reader;
    log->watch(reader);
    log->watch(reader->GetExecutive());
    reader->SetReaderErrorObserver(log);
    reader->SetParserErrorObserver(log);
    reader->SetFileName(path.c_str());
    reader->Update();
    // The reader may report an error and still return points: the log decides.
    if (!log->errors.empty()) {
        fail(AERO_ERR_FORMAT, std::string(fileName) + " cannot be read: " + describe_errors(log->errors) +
                                  " If SU2 is still running, the file may be being rewritten: open it again.");
    }
    for (const std::string& warning : log->warnings) {
        issues.push_back({Severity::Warning, "vtkWarning", "",
                          std::string("VTK warned while reading ") + fileName + ": " + warning});
    }
    auto grid = vtkSmartPointer<vtkUnstructuredGrid>::New();
    grid->ShallowCopy(reader->GetOutput());
    return grid;
}

/// D-032: the run's model was meshed unrotated, so its files are in the mesh frame. Refuses
/// before changing anything when an array cannot be turned.
void turn_to_wind_axes(vtkUnstructuredGrid& grid, const char* fileName, const RunFrame& frame) {
    vtkPointData* data = grid.GetPointData();
    const std::vector<std::string>& turned = turned_vector_arrays();
    std::vector<vtkDataArray*> vectors;
    for (int index = 0; index < data->GetNumberOfArrays(); ++index) {
        vtkDataArray* array = data->GetArray(index);
        if (array == nullptr) continue;  // check_point_arrays: every point array is numeric
        const std::string name = array->GetName();
        const int components = array->GetNumberOfComponents();
        const bool known = std::find(turned.begin(), turned.end(), name) != turned.end();
        if (components == 1 && !known) continue;
        if (!known || components != 3) {
            fail(AERO_ERR_UNSUPPORTED,
                 std::string(fileName) + ": the point array " + name + " has " + std::to_string(components) +
                     " components. The run's model was meshed unrotated and the flow turned (D-032), so its vectors "
                     "must be turned to wind axes, and AeroCore turns only " +
                     "Velocity, Vorticity, Skin_Friction_Coefficient and Normal; it cannot show this array.");
        }
        vectors.push_back(array);
    }
    vtkPoints* points = grid.GetPoints();
    for (vtkIdType id = 0; id < points->GetNumberOfPoints(); ++id) {
        double p[3];
        points->GetPoint(id, p);
        const Vec3 w = frame.meshToWind.transform_point({p[0], p[1], p[2]});
        points->SetPoint(id, w.x, w.y, w.z);
    }
    points->Modified();
    for (vtkDataArray* array : vectors) {
        for (vtkIdType id = 0; id < array->GetNumberOfTuples(); ++id) {
            double v[3];
            array->GetTuple(id, v);
            const Vec3 r = frame.rotation.transform_vector({v[0], v[1], v[2]});
            array->SetTuple3(id, r.x, r.y, r.z);
        }
        array->Modified();
    }
    grid.Modified();
}

Case read_snapshot(const std::string& path) {
    try {
        return parse_case(read_file(path).c_str());
    } catch (const Error& error) {
        fail(error.code(), std::string("The run's ") + results_files::kCaseSnapshot + " cannot be used: " + error.what());
    }
}

} // namespace

ResultsData open_results(const std::string& runDir) {
    const auto started = std::chrono::steady_clock::now();
    if (!directory_exists(runDir)) fail(AERO_ERR_IO, "The run directory " + runDir + " does not exist.");
    const std::string snapshotPath = join_path(runDir, results_files::kCaseSnapshot);
    if (!file_exists(snapshotPath)) {
        fail(AERO_ERR_NOT_FOUND, "The run directory " + runDir + " has no " + results_files::kCaseSnapshot +
                                     ": without the run's free stream, SU2's non-dimensional values cannot be "
                                     "converted to SI units. aero_solver_prepare writes it.");
    }
    ResultsData data;
    data.runDir = runDir;
    data.snapshot = read_snapshot(snapshotPath);
    data.flow = flow_state(data.snapshot);

    const std::string volumePath = join_path(runDir, results_files::kVolume);
    const std::string surfacePath = join_path(runDir, results_files::kSurface);
    const bool hasVolume = file_exists(volumePath);
    const bool hasSurface = file_exists(surfacePath);
    if (!hasVolume && !hasSurface) {
        fail(AERO_ERR_NOT_FOUND, std::string("The run has no solution files yet (") + results_files::kVolume + ", " +
                                     results_files::kSurface + "): SU2 writes them every " +
                                     std::to_string(data.snapshot.solver.outputEvery) +
                                     " iterations and when it ends.");
    }
    if (hasVolume) {
        data.volume = read_grid(volumePath, results_files::kVolume, data.issues);
        check_cells(*data.volume, results_files::kVolume, false);
        check_point_arrays(*data.volume, results_files::kVolume);
    }
    if (hasSurface) {
        data.surface = read_grid(surfacePath, results_files::kSurface, data.issues);
        check_cells(*data.surface, results_files::kSurface, true);
        check_point_arrays(*data.surface, results_files::kSurface);
    }
    data.frame = read_run_frame(runDir);
    if (data.frame.recorded) {
        if (data.volume) turn_to_wind_axes(*data.volume, results_files::kVolume, data.frame);
        if (data.surface) turn_to_wind_axes(*data.surface, results_files::kSurface, data.frame);
    }
    data.fields = build_fields(data.volume.Get(), data.surface.Get(), data.snapshot, data.flow, data.issues);
    if (data.volume) {
        // One cell locator and one point locator, shared by probes (and the streamline seed check).
        data.cellLocator = vtkSmartPointer<vtkStaticCellLocator>::New();
        data.cellLocator->SetDataSet(data.volume);
        data.cellLocator->BuildLocator();
        data.pointLocator = vtkSmartPointer<vtkStaticPointLocator>::New();
        data.pointLocator->SetDataSet(data.volume);
        data.pointLocator->BuildLocator();
    }
    if (data.surface) {
        data.topology = surface_topology(*data.surface);
        if (!data.topology.closed) {
            data.issues.push_back({Severity::Warning, "surfaceNotClosed", "",
                                   std::string("The wall in ") + results_files::kSurface +
                                       " is not closed or not consistently wound: " +
                                       std::to_string(data.topology.offendingEdges) +
                                       " edges are not used exactly once in each direction. It has no defined "
                                       "outside: its normals are shown as wound and its forces cannot be integrated."});
        }
    }
    data.openSeconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
    return data;
}

const std::vector<std::string>& turned_vector_arrays() {
    static const std::vector<std::string> names = {"Velocity", "Vorticity", "Skin_Friction_Coefficient", "Normal"};
    return names;
}

vtkUnstructuredGrid& require_volume(const ResultsData& data) {
    if (!data.volume) {
        fail(AERO_ERR_NOT_FOUND, std::string("The run has no volume solution (") + results_files::kVolume +
                                     " is missing in " + data.runDir + ").");
    }
    return *data.volume;
}

vtkUnstructuredGrid& require_surface(const ResultsData& data) {
    if (!data.surface) {
        fail(AERO_ERR_NOT_FOUND, std::string("The run has no wall solution (") + results_files::kSurface +
                                     " is missing in " + data.runDir + ").");
    }
    return *data.surface;
}

} // namespace aero
