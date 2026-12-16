# M4 close-out (PROMPT_PLAN step P2)

_Specification written 2026-11-18 (session 15) before any code, for the advisor's review. Report at the end._

## 1. Inputs

The user's answers (2026-11-18):
- **Findings from looking at the app: none yet.** P1 (the user's look at the app) has not happened: the answer was
  the previous session's closing report. `NEXT_SESSION.md` section 4, item 17 stays open, including the Side-view
  question (starboard or port).
- **Item 11: (a)**, the core checks reference values in "auto" mode and refuses a mismatch (D-025).
- **Item 13: fix.** **Item 14: fix.**

Work order (advisor): (1) rotation and translation in the app, (2) item 13, (3) item 14, (4) item 11, a commit
after each. Item 11 is the only change to the C API's contract, so it goes last: if the window is short, D-025 is
written down with the design below and the code moves to P5 (no host but the CLI prepares a solver before P8).

## 2. Rotation and translation in the Geometry section

What the core does with them (`src/model/case.cpp`, `placement_matrix`):
`placement = T(translation) · Rz · Ry · Rx · Axes · S(unitScale × scale)`. So the model is scaled to metres, turned
into wind axes by Forward/Up, then rotated about the wind-axes origin, X first, then Y, then Z (fixed axes), and
finally moved by `translation`, in metres, in wind axes. The core accepts any three finite numbers for each
(`JsonReader::vec3`); there are no range rules, and none are added.

App (`AeroTraceKit`, `AeroModel`):
1. `CaseGeometryChange` gains `rotationDeg` and `translation`, each a set of per-component values
   (`[Int: Double]`, component 0-2). `apply(to:)` merges them into the **stored** array (advisor: merging in the view
   from the summary snapshot would write an old X back when X and Y are edited before the refresh lands), keeping
   every other key and value. A stored value that is missing becomes `[0, 0, 0]` first; one that is not three numbers
   is refused. A non-finite value or a component outside 0-2 is refused with `CaseEditError` before the core sees
   it; the core then validates the edited case as for every edit (`validateCaseJSON`,
   `AppModel.applyCaseGeometryNow`), and a refused edit leaves `case.json` unchanged and shows the core's message.
2. Geometry section, per case with a model, below Up: two rows, "Rotation (° about X, Y, Z)" and "Translation (m:
   X, Y, Z)", each with three number fields. One field sends one component. As for Scale, a field writes only on a
   real change (so display rounding never rewrites the case). The help text states the order: rotation about the wind axes, X then Y then Z, after units, scale and
   axes; then translation. The read-only row "Rotation, translation (not edited here)" goes.
3. The 3D view needs nothing new: after an edit the project refresh asks the core for the placement matrix again
   (`placementMatrix(caseJSON:)`), and the view refits whenever the placed box changes (`ViewportController`,
   `needsFit`). The pick marker is already dropped on a new placement (`app-viewport.md`).
4. Tests (package, hostless with `FakeCore`): a rotation edit writes `[x, y, z]` and keeps unknown keys; a
   translation edit of one component keeps the other two; a non-finite or two-number vector is refused and the file
   stays as it was; the fake core's placement adds the translation column, so a translation edit changes
   `viewPlacement`. The core's model test pins a Z rotation and the translation only; one more case pins the order
   (rotation `[90, 90, 0]` takes (0, 1, 0) to (1, 0, 0) only if X turns first), since the help text states it.
   Refit confirmed in the code: `ViewportController.update` sets `needsFit` when the placement differs.

## 3. Item 11 (a): the core checks reference values in "auto" mode (D-025)

`aero_solver_prepare(case_json, mesh_path, …)`, when `case.reference.mode` is `"auto"`:
1. Reads `mesh-inputs.json` from the directory of `mesh_path` (the file `aero_meshing_prepare` writes next to the
   mesh): `case.reference.mode` as it was at meshing, and `domain` (`aero_domain_json`'s output for this mesh).
2. The mesh must have been made in "auto" mode too (advisor: in manual mode `domain.reference` holds the case's own
   values, not derived ones); otherwise it fails as in 3. Mesh sizes follow the reference length, so such a mesh
   would have to be made again anyway.
3. Expected values: `length` and `momentOrigin` from `domain.reference`; the area from `domain.planformArea` or
   `domain.frontalArea` by the **current** case's `areaKind` (advisor: a kept mesh may be reused after the area kind
   changed). Equal when `|a − b| ≤ 1e-9 · max(|a|, |b|, L)`, with `L` the expected reference length (so a moment
   origin component of 0 compares on the body's scale). JSON round trips of doubles stay far inside this.
4. Fails with `AERO_ERR_INVALID_CASE`, before anything is written, when they differ: the message names both sets
   of values and says to copy `aero_domain_json`'s reference into the case or to switch to manual reference values.
5. Fails with `AERO_ERR_INVALID_CASE` when the mesh has no `mesh-inputs.json` (a mesh made outside AeroTrace):
   in "auto" mode there is nothing to check the values against; the message says to use manual reference values for
   such a mesh. A `mesh-inputs.json` that cannot be parsed or has no `domain.reference` is `AERO_ERR_FORMAT`.
6. In "manual" mode nothing is checked: the values are the user's own statement.

Why against `mesh-inputs.json` and not recomputed: `aero_solver_prepare` has no geometry; the file records what the
mesh was made from, so the check also catches a case whose geometry or placement changed after meshing.

Consequences: D-025 in `DECISIONS.md`; `aerocore.h` (at `aero_domain_json` and `aero_solver_prepare`) and `NEXT_SESSION.md` section 8 change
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
error, and then only its first line. Errors are deduplicated. Test (`tests/geometry/test_load.cpp`): a junk file of every format (stl, obj, ply, gltf, glb; advisor)
fails with `AERO_ERR_FORMAT` and writes nothing to stderr (file descriptor 2 redirected to a file during the load).

## 5. Item 14: the host's capture of Gmsh's output gets its own file

Today the mesh job's `log` (the host's capture of the program's stdout and stderr, opened with truncation by the
CLI's runner) and Gmsh's `-log` target are both `gmsh.log`: two writers on one file. Change: the job's `log` becomes
`gmsh-output.log`; Gmsh's `-log` stays `gmsh.log`, which `aero_meshing_report_json` reads. Hosts that poll the job's
log for progress keep working: the Gmsh API turns on terminal output (`General.Terminal = 1` on initialise), so the
same Info lines also reach stdout. `aero_meshing_prepare` removes and guards all three outputs (`mesh.su2`,
`gmsh.log`, `gmsh-output.log`; a directory with any of them but no `mesh-inputs.json` is refused as now).
`aerocore.h`, `mesh_job.hpp`, `tests/meshing/test_job.cpp` follow. Gate (advisor): the stdout claim is unverified, so one real mesh run must show `gmsh-output.log` non-empty with the "Done meshing 3D" line; `Scripts/cli-e2e.sh` alone would not notice an empty capture.

## 6. Roadmap

M4 is marked done only when nothing is left. The user's look at the app (item 17: the on-screen draw path has never
run, plus the Side-view question) is still open, so M4 stays "built, waits for the user's look" after this step.

## 7. Report (session 15)

**Step 1, rotation and translation (`8339456`).** As specified. 91 package tests (2 new model tests, the view-model
test extended with a translation edit that changes the placement); the core's model test pins the rotation order
(X, then Y, then Z). Self-test 13/13. The fields have not been used on screen (item 17).

**Step 2, item 13.** The loader now watches each algorithm's executive. STL, OBJ and PLY junk files fail with
`AERO_ERR_FORMAT` and nothing on stderr (test over fd 2). Two findings:
- The STL reader reports no error of its own for a junk file; only the executive did, with memory addresses in its
  line. The message is now "the reader failed without giving a reason." in that case.
- **glTF and GLB still write to stderr**: their JSON parse error goes through `vtkLogger` (loguru's stderr sink), not
  through `vtkErrorMacro`, so no observer sees it. The reader's own error is caught, so the load still fails cleanly
  with `AERO_ERR_FORMAT`. The fix is process-wide (`vtkLogger::SetStderrVerbosity(vtkLogger::VERBOSITY_OFF)` once,
  for example at the first load); not done, since it changes VTK logging for the whole host process (left open as
  the rest of item 13).

**Step 3, item 14.** The mesh job's `log` is `gmsh-output.log`; Gmsh's `-log` stays `gmsh.log`;
`aero_meshing_prepare` removes and guards all three outputs. Core 11/11 suites (the CLI test now expects the capture
under its new name). Gate passed: `Scripts/cli-e2e.sh` gained two checks and ran 19/19 on a real Gmsh and SU2 run;
both `gmsh-output.log` and `gmsh.log` hold "Done meshing 3D", so the capture still carries Gmsh's progress (CL 0.2854
and 0.2869, within 10 % of 0.2975, D-020).
