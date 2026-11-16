# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-11-16 20:40 CET (session 9: geometry module)._

## 0. Read this first: usage is the schedule

**How to work is defined in `OPUS_GUIDE.md`: check usage, do one task, commit, report, stop.**

Development runs on Claude Pro. Measured:
- Implementing one module directly in the session (solver, session 6): about 25 % of a 5-hour
  window for code and tests.
- **Ultracode review workflows are expensive.** Four review agents at max effort took the 5-hour
  window from 25 % to 100 % in 18 minutes (2026-11-11 23:21–23:39); three were cut off before
  reporting. **Commit before launching any workflow**, time-box the agents in their prompts, and
  check usage between phases.
- Earlier, agents launched four at a time were cut off by the limit three times and lost all
  uncommitted work.
- A session here starts at about 150k tokens before any work (plugins, connectors, skills), and
  resuming a long conversation after a limit reset is costly. **Keep sessions short and start fresh
  ones**; the documents in this repository carry the context.
- Weekly allowance on 2026-11-16 20:30 CET: all models **7 %**, Fable 0 % (resets 2026-11-23 20:00 CET).
- geometry (session 9, no review): about 33 % of a 5-hour window (13 % to 46 %) including the C API run and
  one Gmsh run, inside the 35-45 % estimate; weekly 2 % to 7 %. It ran in a conversation resumed after a
  compaction and ended at 363k tokens: start the next task in a **fresh** session.
- domain + meshing (session 8, no review): about 56 % of a 5-hour window including a manual Gmsh
  check, above the 30–35 % estimate; weekly 90 % → 96 %.
- volmesh (session 7): implementation 27 % of a 5-hour window; a two-agent review (about 40 tool
  calls each) 23 %; fixes and handover about 15 %.
- The user's chosen setup: Opus 5.5, max effort, Ultracode on, Fable 5.2 as advisor. The user
  switches the advisor on with `/advisor fable` (`/advisor Fable 5.2` is refused; a session cannot
  do it; inside pasted text it is not run).

Rules that follow:
1. Call the usage tool before launching anything. Never run more than one or two agents at once
   unless the window has room for all of them (see the measurement above).
2. Prefer Sonnet/Opus for implementation agents and for routine lead work; spend Fable only on
   design questions and reviews.
3. Agents must write code to disk early and write a report file before returning.
4. If a workflow stalls on a limit, stop it explicitly. Do not leave it to retry.

## 1. What AEROTRACE currently contains

- Workspace + git repository on the T7 (`develop`), recovery documents, architecture,
  decisions (D-001…D-015), roadmap, validation record.
- Toolchain on the T7: CMake (venv), VTK 9.7.2 static headless (`Libraries/vtk`), Gmsh 4.15.2
  SDK (`MeshingTools/gmsh`), **SU2 8.6.0 arm64 serial** (`Solvers/su2/bin/SU2_CFD`).
- Proven by hand: wing STL → Gmsh → SU2 → `.vtu` + forces. Mesh study in
  `Documentation/VALIDATION.md` (lift converged to ~3 %, drag not converged).
- AeroCore (`Source/Core`): `aerocore.h` (full C API contract), modules `common`, `physics`,
  `model`, `render`, `solver` (session 6), `volmesh` (session 7), `domain` + `meshing` (session 8) and
  **`geometry`** (session 9), all with C glue and tests; job-spec helper (`src/model/tools.hpp`).
- Real solver output for unit tests: `Source/Core/tests/data/su2-tiny/` and the solver module's
  own fixtures in `Source/Core/tests/data/solver/`.
- Complete written specifications for the remaining modules: `Scripts/workflows/core-modules.workflow.js`.

No Swift code exists. The `results` module and the CLI do not exist yet.

## 2. Most recently done

Session 9: the `geometry` module (loading five formats through VTK, welding, validation, render meshes,
silhouette areas, STL export with feature patches) and the first run of the geometry, domain and meshing
C glue through `ctypes`: tracer wing → prepare → Gmsh → volmesh report acceptable, trailing edge kept
exactly. Details, deviations and questions: `Documentation/reports/core-geometry.md`; scripts and
evidence: `Validation/runs/geometry-check/`.
Session 8: the `domain` module (box, reference values, blockage, box edges) and the `meshing` module
(mesh plan, the tested Gmsh recipe as a generated script, cost estimate, Gmsh log events, job
preparation). One manual Gmsh run of the generated script on the tracer wing: 189k tetrahedra,
volmesh verdict acceptable. The estimate leaves out the specified wake term (it double counted).
Details, deviations and questions: `Documentation/reports/core-meshing.md`.
Session 7: the `volmesh` module (SU2 mesh reader, quality, mesh report and verdict, boundary and
slice render meshes, `aero_meshing_report_json` / `aero_volume_mesh_*` glue), tested against the
real tiny mesh with independent Python values and on four large real Gmsh meshes, reviewed by two
agents and corrected. Details, deviations and questions: `Documentation/reports/core-volmesh.md`.
Session 6: the `solver` module (`Documentation/reports/core-solver.md`).

## 3. What currently works

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace" && Scripts/build-core.sh   # 100% tests passed out of 9
```
- Gmsh: `/usr/bin/python3 -I MeshingTools/gmsh-run.py <script.geo> -nt 8 -log <log> -`
- SU2: only against files on the internal disk (see 4.1). Copy the binary and the case to the
  session scratch directory, run there, copy results back with `cp`.

## 4. Broken, blocked or waiting for the user

1. **macOS denies ad-hoc-signed programs file access on the T7** (D-012). Workarounds are in
   place for Gmsh, core tests and SU2. The likely real fix is a code-signing identity
   (Xcode ▸ Settings ▸ Accounts ▸ add Apple ID ▸ Manage Certificates ▸ Apple Development),
   then sign engines, test binaries and the app and re-test. **Only the user can do this.**
2. **Graphify works again (2026-11-16).** `graphify query` reads the graph and the commit hook's rebuild
   completed (1,731 nodes, 3,345 edges); the `EPERM` and exit-137 failures of sessions 5-8 did not recur.
   It does not index `Scripts/workflows/*.js` (grep the spec constants there). `graphify claude install`
   still gets `EPERM` on `CLAUDE.md`.
3. `Scripts/build-su2.sh` is the agent's untested script. The procedure that worked: copy the
   source tree to a directory on the internal disk, `python meson.py setup build ...` with the
   build directory **inside** the source root (or symlink `Common`, `SU2_CFD`, `externals` next
   to the build directory), `ninja -C build install`, copy `SU2_CFD` to `Solvers/su2/bin`.
   Rewrite the script accordingly.
4. `Scripts/gmsh-run.py` is an unchecked copy; use `MeshingTools/gmsh-run.py`.
5. `CLAUDE.md` tells sessions to run `Scripts/doctor.sh`, which does not exist. Write it or drop the line.
6. The full build prints one linker warning, `ignoring duplicate libraries` (static module
   libraries reach `libAeroCore.dylib` both directly and through dependencies). Present since
   session 1; harmless; fix in `CMakeLists.txt` when convenient.
7. Questions for the lead from the solver module (`Documentation/reports/core-solver.md`):
   confirm or revert D-015 (solver verdicts now follow SU2's residual measure); SU2's
   incompressible sideslip angle is `atan(Vy/Vx)`, not the case's convention (drag and side
   force axes differ when both angles are non-zero); the `stalled` state in `aerocore.h` has no
   definition; status judges with the caller's iteration limit, not the run's snapshot.
8. Questions for the lead from the volmesh module (`Documentation/reports/core-volmesh.md`): the 2 %
   leak tolerance calls the correct coarse tiny mesh leaky (-2.49 %; real leak -100 %, so 10 % would
   do); `naca0012_2d.geo` names its wall `airfoil` but the report requires `wall` (the 3D meshing
   module writes `wall` / `farfield`; decide before a 2D path exists); drop the specification's parser
   leniency, which SU2 does not share (such files are now flagged unusable).
9. Questions for the lead from domain + meshing (`Documentation/reports/core-meshing.md`): accept the
   estimate calibrated at the recipe's box and wake (it ignores wake settings and distances); domain
   distances are multiples of the largest extent, so the tracer wing's default box is 7x the recipe's
   volume; the in-script `General.AbortOnError = 3` overrides `AEROTRACE_GMSH_KEEPGOING`;
   `remeshSurface = false` meshed but poorly (1.7 % of cells below 0.1) in the one manual run.
10. Questions for the lead from geometry (`Documentation/reports/core-geometry.md`): binary STL export stores
   float32 without checking for collapsed vertices; silhouette areas of thin outlines are within +-1.6 %
   (wing frontal area -0.70 %), or require 512 cells across the shorter side; VTK reader warnings are silenced.

## 5. Most relevant files

- `Source/Core/include/aerocore.h` — the contract
- `Source/Core/src/model/case.hpp`, `src/model/tools.hpp`, `src/geometry/trimesh.hpp`
- `Source/Core/src/solver/` — the first module built from a specification; use it and
  `tests/solver/` as the pattern
- `Source/Core/CMakeLists.txt` — modules appear automatically (`src/<module>/*.cpp`,
  `tests/<module>/*.cpp`, `src/api/api_<module>.cpp`)
- `Scripts/build-core.sh` — `--target test_<module>` for one module
- `Scripts/workflows/core-modules.workflow.js` — the module specifications (`GEOMETRY` is next)
- `Documentation/reports/core-*.md` — what each module does and where it deviates
- `Documentation/research/gmsh.md`, `tracer-bullet.md`, `vtk.md`; `Documentation/VALIDATION.md`

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"
git status && git log --oneline -8
Scripts/build-core.sh
```

## 7. Exact next task

Start a **fresh session** (the session 9 conversation ended at 363k tokens).

1. **Integration, solver half** (estimate 15-25 % of a 5-hour window). The front half ran in session 9
   (`Validation/runs/geometry-check/smoke_geometry.py`: load → validate → domain → estimate →
   `aero_meshing_prepare` → Gmsh → `aero_meshing_report_json`). Extend it: `aero_solver_prepare` on that mesh
   (default case, inviscid), run SU2 the way section 3 describes (binary and run directory on the internal
   disk, results copied back with `cp`), then `aero_solver_history_json`, `aero_solver_status_json`,
   `aero_solver_forces_json` through `ctypes`, and compare CL with the tracer bullet (0.3052, V-1 0.308-0.318).
   Also exercise the glue's error paths (null pointers, bad JSON, unmeshable geometry).
2. Then the **`results` module**. Its contract is in `aerocore.h` (section "results", line 328 on), but no
   written specification exists in `Scripts/workflows/core-modules.workflow.js`: write it first (VTU reading,
   surface fields, slices, streamlines, isosurfaces, probing; test data `tests/data/su2-tiny/flow.vtu`,
   `surface_flow.vtu`).
3. Then the CLI and the Swift app.

## 8. Decisions and lessons that must not be lost

- `Documentation/DECISIONS.md` is binding: Swift/SwiftUI + Metal; C++ core behind the C API;
  Gmsh and SU2 as child processes; VTK headless; T7 first; surface patches along sharp edges
  are produced by the core; draft results are labelled indicative.
- CMake uses Unix Makefiles (Ninja is ad-hoc signed and cannot read the T7).
- SU2 8.6.0 builds only with the build directory inside the source root.
- Subagents are refused permission to run downloaded binaries and external build scripts;
  the lead session has to run Gmsh and SU2.
- Never fake results; lift from draft meshes is indicative, drag is not usable (V-1).
- SU2 facts verified in its source (session 6): `relrms[...]` is measured from the running maximum
  (`COutput.cpp` 1918–1922); the two `Time(sec)` history columns are the time per iteration and its
  running average, not elapsed time (`COutput.cpp` 2198/2200); incompressible runs take AOA and
  sideslip from `INC_VELOCITY_INIT` (`CConfig.cpp` ~3905–3931); vorticity and Q-criterion exist only
  for viscous runs (`CFlowOutput.cpp` 1626).
- Option lists extracted from `config_template.cfg` must accept `NAME = value` as well as `NAME= value`
  (the first extraction missed 91 options).
- VTK facts verified in session 9 (tests in `tests/geometry/test_load.cpp`): `vtkSTLReader`'s default merging
  drops triangles whose merged corners coincide (the core turns it off and welds itself); STL, OBJ and PLY coordinates arrive as float32; `vtkGLTFReader` applies node
  transforms for .gltf and .glb; VTK errors are routed to an observer instead of the console.
