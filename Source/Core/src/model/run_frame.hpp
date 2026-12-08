#pragma once

#include <optional>
#include <string>

#include "common/math.hpp"
#include "model/case.hpp"

/// A prepared run's frame (D-032, tilt-as-flow-angle.md sections 7 and 8), shared by the
/// solver readers (forces, history, status) and the results module.
namespace aero {

/// File names inside a run directory (the same as su2_files and results_files).
namespace run_files {
inline constexpr const char* kCaseSnapshot = "case.snapshot.json";
inline constexpr const char* kRunInputs = "run-inputs.json";
} // namespace run_files

/// run-inputs.json's "meshToWind", which aero_solver_prepare writes only for a case with
/// a rotation (the mesh then holds the body unrotated).
struct RunFrame {
    bool recorded = false;
    Mat4 meshToWind = Mat4::identity();  ///< W: mesh-frame points -> wind axes
    Mat4 rotation = Mat4::identity();    ///< R, W's 3x3 part: mesh-frame vectors -> wind axes
};

/// Reads runDir/run-inputs.json. No file or no "meshToWind" key: no record (runs at zero
/// rotation and every run made before D-032). A file that is not a JSON object, or a
/// record without 16 finite numbers at "matrix" whose 3x3 part is a rotation, is
/// AERO_ERR_FORMAT, never the identity.
RunFrame read_run_frame(const std::string& runDir);

/// runDir/case.snapshot.json, or nullopt when there is none.
std::optional<Case> read_run_snapshot(const std::string& runDir);

/// How SU2's coefficients reach the case's wind axes.
struct RunAxes {
    /// SU2's values are on the case's axes and pass through bit for bit: the run has no
    /// record and alpha or beta is exactly 0 (or its angles are unknown).
    bool passThrough = true;
    bool recorded = false;             ///< R comes from a meshToWind record
    Mat4 rotation = Mat4::identity();  ///< R; the identity without a record
    Vec3 lift, drag, side;             ///< flow_state's directions for the run's alpha and beta
};

/// `runCase` is the run's case (its snapshot, else the caller's), or nullptr when there is
/// none: then a run without a record passes through, and one with a record is
/// AERO_ERR_FORMAT (its angles are unknown). R comes only from the record, never from
/// the case's rotation: a run made before D-032 had its body rotated in the mesh.
RunAxes run_axes(const RunFrame& frame, const Case* runCase);

/// R·v for a mesh-frame force or moment; v itself without a record (no product).
Vec3 to_wind(const RunAxes& axes, const Vec3& meshFrame);

/// What a mesh-inputs.json record says about the body in its mesh (D-032).
enum class MeshBody {
    ModelFrame,  ///< "meshFrame": "model": meshed without the rotation
    Unrotated,   ///< no "meshFrame", made at rotation 0: the same body as the model frame's
    Rotated,     ///< no "meshFrame", made with a rotation applied to the body (before D-032)
    Unknown,     ///< no "meshFrame" and no three numbers at case.geometry.rotationDeg
};
MeshBody mesh_record_body(const json& record);

} // namespace aero
