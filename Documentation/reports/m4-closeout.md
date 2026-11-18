# M4 close-out (PROMPT_PLAN step P2)

_Specification written 2026-11-18 (session 15) before any code, for the advisor's review. Report at the end._

## 1. Inputs

The user's answers (2026-11-18):
- **Findings from looking at the app: none yet.** P1 (the user's look at the app) has not happened: the answer was
  the previous session's closing report. `NEXT_SESSION.md` section 4, item 17 stays open, including the Side-view
  question (starboard or port).
- **Item 11: (a)**, the core checks reference values in "auto" mode and refuses a mismatch (D-025).
- **Item 13: fix.** **Item 14: fix.**

Work order, by value, so that a session cut short by the usage window leaves the most useful part done:
(1) rotation and translation in the app, (2) item 11, (3) item 13, (4) item 14.

## 2. Rotation and translation in the Geometry section

What the core does with them (`src/model/case.cpp`, `placement_matrix`):
`placement = T(translation) · Rz · Ry · Rx · Axes · S(unitScale × scale)`. So the model is scaled to metres, turned
into wind axes by Forward/Up, then rotated about the wind-axes origin, X first, then Y, then Z (fixed axes), and
finally moved by `translation`, in metres, in wind axes. The core accepts any three finite numbers for each
(`JsonReader::vec3`); there are no range rules, and none are added.

App (`AeroTraceKit`, `AeroModel`):
1. `CaseGeometryChange` gains `rotationDeg: [Double]?` and `translation: [Double]?`. `apply(to:)` writes the full
   three-number array for a key that is set and keeps every other key and value, as for the existing keys. A value
   that does not have three finite numbers is refused in `apply` with `CaseEditError` ("… must be three finite
   numbers"), before the core sees it; the core then validates the edited case as for every edit
   (`validateCaseJSON`, `AppModel.applyCaseGeometryNow`), and a refused edit leaves `case.json` unchanged and shows
   the core's message.
2. Geometry section, per case with a model, below Up: two rows, "Rotation (° about X, Y, Z)" and "Translation (m:
   X, Y, Z)", each with three number fields. One field edits one component: the change carries the whole vector with
   that component replaced. As for Scale, a field writes only on a real change (so display rounding never rewrites
   the case). The help text states the order: rotation about the wind axes, X then Y then Z, after units, scale and
   axes; then translation. The read-only row "Rotation, translation (not edited here)" goes.
3. The 3D view needs nothing new: after an edit the project refresh asks the core for the placement matrix again
   (`placementMatrix(caseJSON:)`), and the view refits whenever the placed box changes (`ViewportController`,
   `needsFit`). The pick marker is already dropped on a new placement (`app-viewport.md`).
4. Tests (package, hostless with `FakeCore`): a rotation edit writes `[x, y, z]` and keeps unknown keys; a
   translation edit of one component keeps the other two; a non-finite or two-number vector is refused and the file
   stays as it was; the fake core's placement adds the translation column, so a translation edit changes
   `viewPlacement`. The real core's placement with rotation and translation is already covered by the core's model
   tests (`tests/model`), so the self-test is not extended.

## 3. Item 11 (a): the core checks reference values in "auto" mode (D-025)

`aero_solver_prepare(case_json, mesh_path, …)`, when `case.reference.mode` is `"auto"`:
1. Reads `mesh-inputs.json` from the directory of `mesh_path` (the file `aero_meshing_prepare` writes next to the
   mesh). Its `domain.reference` holds the values derived for this mesh (`aero_domain_json`'s `reference`).
2. Compares the case's `reference.length`, `reference.area` and the three `reference.momentOrigin` components with
   them: equal when `|a − b| ≤ 1e-9 · max(|a|, |b|, L)`, with `L` the derived reference length (so a moment origin
   component of 0 compares on the body's scale). JSON round trips of doubles stay far inside this.
3. Fails with `AERO_ERR_INVALID_CASE`, before anything is written, when they differ: the message names both sets
   of values and says to copy `aero_domain_json`'s reference into the case or to switch to manual reference values.
4. Fails with `AERO_ERR_INVALID_CASE` when the mesh has no `mesh-inputs.json` (a mesh made outside AeroTrace):
   in "auto" mode there is nothing to check the values against; the message says to use manual reference values for
   such a mesh. A `mesh-inputs.json` that cannot be parsed or has no `domain.reference` is `AERO_ERR_FORMAT`.
5. In "manual" mode nothing is checked: the values are the user's own statement.

Why against `mesh-inputs.json` and not recomputed: `aero_solver_prepare` has no geometry; the file records what the
mesh was made from, so the check also catches a case whose geometry or placement changed after meshing.

Consequences: `aerocore.h` (at `aero_domain_json` and `aero_solver_prepare`) and `NEXT_SESSION.md` section 8 change
from "the core does not check". The CLI already copies the values (`cli/commands.cpp`, `copy_reference`) and meshes
with `aero_meshing_prepare`, so `Scripts/cli-e2e.sh` must still pass unchanged. `Validation/tools/smoke_solver.py`
copies them too. The app's mesh store (`CaseMeshStore`, D-022) keeps `mesh.su2` only today: P6 must keep
`mesh-inputs.json` beside it (noted in `PROMPT_PLAN.md`). The solver tests use manual mode (`tracer_case`).
Tests (`tests/solver/test_run.cpp`): auto with matching values passes; a different area fails with nothing written;
a different moment origin fails; no `mesh-inputs.json` fails; manual without `mesh-inputs.json` passes (existing).

## 4. Item 13: no VTK message on stderr from the geometry loader

`src/geometry/trimesh_load.cpp`: the loader's observer also watches each algorithm's executive (the reader and the
triangle filter), as `results` does (`vtk_messages.hpp`, `watch_algorithm`). The executive's error repeats the
reader's failure with a dump of the pipeline request, so it is kept only when the algorithm itself reported no
error, and then only its first line. Errors are deduplicated. Test (`tests/geometry/test_load.cpp`): a junk `.stl`
fails with `AERO_ERR_FORMAT` and writes nothing to stderr (file descriptor 2 redirected to a file during the load).

## 5. Item 14: the host's capture of Gmsh's output gets its own file

Today the mesh job's `log` (the host's capture of the program's stdout and stderr, opened with truncation by the
CLI's runner) and Gmsh's `-log` target are both `gmsh.log`: two writers on one file. Change: the job's `log` becomes
`gmsh-output.log`; Gmsh's `-log` stays `gmsh.log`, which `aero_meshing_report_json` reads. Hosts that poll the job's
log for progress keep working: the Gmsh API turns on terminal output (`General.Terminal = 1` on initialise), so the
same Info lines also reach stdout. `aero_meshing_prepare` removes and guards all three outputs (`mesh.su2`,
`gmsh.log`, `gmsh-output.log`; a directory with any of them but no `mesh-inputs.json` is refused as now).
`aerocore.h`, `mesh_job.hpp`, `tests/meshing/test_job.cpp` follow. `Scripts/cli-e2e.sh` checks it end to end.

## 6. Roadmap

M4 is marked done only when nothing is left. The user's look at the app (item 17: the on-screen draw path has never
run, plus the Side-view question) is still open, so M4 stays "built, waits for the user's look" after this step.
