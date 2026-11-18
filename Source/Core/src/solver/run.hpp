#pragma once

#include <string>

#include "model/case.hpp"

namespace aero {

/// Throws Error(AERO_ERR_IO) unless `runDir` is an existing directory.
void require_run_directory(const std::string& runDir);

/// Prepares `runDir` (created if needed) for an SU2 run of `value`:
///   mesh.su2            the mesh: a symbolic link to `meshPath`, or a copy if the
///                       file system refuses links, so config.cfg has no absolute path
///   config.cfg          su2_config()
///   case.snapshot.json  the normalised case
///   run-inputs.json     {"engine":"su2","mesh":<absolute mesh path>,
///                        "meshInRunDirectory":"symbolicLink|copy|original",
///                        "previousOutputsRemoved":[...],"flow":<flow_state_to_json>}
/// Outputs of an earlier run in the same directory (history.csv, solver.log, ...) are
/// removed and listed, so that status and forces never describe an older run. A
/// mesh.su2 that AeroCore did not put there (e.g. written by the mesher) is never
/// deleted: preparing then fails with AERO_ERR_IO before anything is changed.
/// Nothing is written if the case is invalid (AERO_ERR_INVALID_CASE) or the mesh file
/// does not exist (AERO_ERR_IO).
/// In "auto" reference mode the case's length, area and moment origin must equal those
/// recorded in mesh-inputs.json beside the mesh (domain.reference; the area by the case's
/// current areaKind), within 1e-9 x max(|a|, |b|, length); a mesh without that file or made
/// in manual mode is refused too (AERO_ERR_INVALID_CASE), a malformed file is
/// AERO_ERR_FORMAT; nothing is written then either (D-025).
void prepare_run(const Case& value, const std::string& meshPath, const std::string& runDir);

} // namespace aero
