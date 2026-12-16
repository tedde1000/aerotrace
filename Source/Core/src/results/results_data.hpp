#pragma once

#include <string>
#include <vector>

#include <vtkSmartPointer.h>
#include <vtkStaticCellLocator.h>
#include <vtkStaticPointLocator.h>
#include <vtkUnstructuredGrid.h>

#include "model/case.hpp"
#include "model/run_frame.hpp"
#include "results/fields.hpp"
#include "results/surface_topology.hpp"

/// Opening a run's solution files (SU2's flow.vtu and surface_flow.vtu) and the state
/// the rest of the results module reads from. VTK types stay inside src/results/.
namespace aero {

/// The same names as su2_files in src/solver/su2_config.hpp; this module does not
/// include solver headers.
namespace results_files {
inline constexpr const char* kVolume = "flow.vtu";
inline constexpr const char* kSurface = "surface_flow.vtu";
inline constexpr const char* kCaseSnapshot = "case.snapshot.json";
} // namespace results_files

/// One opened run. SU2 rewrites both files while it runs (every solver.outputEvery
/// iterations) and nothing in them says which iteration they hold: hosts label results
/// with aero_solver_status_json.
struct ResultsData {
    std::string runDir;
    Case snapshot;  ///< the case the run was prepared with (case.snapshot.json)
    RunFrame frame; ///< run-inputs.json's meshToWind; points and vectors below are turned by it
    FlowState flow; ///< flow_state(snapshot): the free stream SU2's values are relative to
    vtkSmartPointer<vtkUnstructuredGrid> volume;  ///< null when flow.vtu is absent
    vtkSmartPointer<vtkUnstructuredGrid> surface; ///< null when surface_flow.vtu is absent
    std::vector<FieldInfo> fields;                ///< computed once, at open
    SurfaceTopology topology;                     ///< of the wall; empty without one
    vtkSmartPointer<vtkStaticCellLocator> cellLocator;   ///< of the volume, built at open
    vtkSmartPointer<vtkStaticPointLocator> pointLocator; ///< of the volume, built at open
    std::vector<Issue> issues;
    double openSeconds = 0.0;
};

/// Reads runDir/case.snapshot.json, runDir/flow.vtu and runDir/surface_flow.vtu (one of
/// the two VTU files may be missing). Errors: AERO_ERR_IO (no such directory),
/// AERO_ERR_NOT_FOUND (no snapshot, or neither VTU), AERO_ERR_FORMAT (a file VTK cannot
/// read or that is inconsistent), AERO_ERR_UNSUPPORTED (cell types other than triangles
/// and quadrilaterals on the wall, tetrahedra, prisms, pyramids and hexahedra in the volume).
/// D-032: with a meshToWind record (read_run_frame) every point is mapped by W and the
/// point arrays of turned_vector_arrays() are turned by R before anything is derived, so
/// all results are in wind axes; any other point array with more than one component is
/// AERO_ERR_UNSUPPORTED then, so nothing is shown in the wrong frame.
ResultsData open_results(const std::string& runDir);

/// The 3-component point arrays that turn with the body: SU2's Velocity, Vorticity
/// (VORTEX_IDENTIFICATION, a pseudovector: R·w as det R = +1) and
/// Skin_Friction_Coefficient, pinned from G4's ransSA flow.vtu and surface_flow.vtu
/// (limiter study, 2026-12-08), and Normal when present.
const std::vector<std::string>& turned_vector_arrays();

/// The volume or the surface; AERO_ERR_NOT_FOUND naming the missing file.
vtkUnstructuredGrid& require_volume(const ResultsData& data);
vtkUnstructuredGrid& require_surface(const ResultsData& data);

} // namespace aero
