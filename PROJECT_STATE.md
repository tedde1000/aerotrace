# AEROTRACE — Project State

_Authoritative current state. Updated at every checkpoint. Last update: 2026-12-15 06:05 (**pull request 5**: D-036's rule 3 now bounds the residual's rise in the last iteration, as its reasons say; the code had bounded only how far the last row lies short of the target, so a 2-order jump could read "converged" (an independent review found it); tested on Linux only; earlier, 2026-12-14 20:35 (**pull request 5 open, D-036** (stacked on 1): a run SU2 stopped at its residual target is no longer "maxIterations" when its last history row lies up to 0.1 orders short of the target; tested on Linux only, the T7 build and test and `solve status` on V-10's seven runs are pending; earlier, 2026-12-10 14:45 (**pull request 1 open, D-035**: the core's divergence test leaves out a machine-zero first row, fixing "diverged" on zero-thickness bodies; tested on Linux only, the T7 build and test and `solve status` on the P14 runs are pending; earlier, 2026-12-10 (**a cloud session, branch `claude/project-thread-88b1ke`, draft PR #2 into `develop`: P14 Part A's independent recheck written, 289 of 289 figures agree from report.json, its evidence mode runs on the T7; Part B's tool `Validation/tools/p14_wing.py` written and tested against a fake CLI, its readings in spec section 10 before any wing run; the wing runs on the T7 after the advisor confirms section 10**; NEXT_SESSION section 7 item P14); earlier, 2026-12-09 19:25: **P14 Part A done, V-10 ⚠️ in VALIDATION.md (independent check pending)**; 19:10: verdict ⚠️ by the registered rules (L3 Cf within 0.32 % RMS of Blasius, but 3 of 4 stations without a valid mesh order); the limiter default costs no accuracy on the plate; V-10 and Part B wait for the weekly reset**; NEXT_SESSION section 7 item P14; earlier, 14:16 (**P14 in progress**: specification `Documentation/reports/validation-p14.md` registered, reviewed and amended before any run; the flat plate's seven runs started 14:15; the wing registered, not run; NEXT_SESSION section 7 item P14; earlier, 11:45 (the app uses the Icon Composer icon, `Source/App/AeroTrace/AeroTrace.icon`; the main checkout's core rebuilt, self-test 26/26; earlier, 09:45: P13's side session: V-7's 15° assessment extended with the 15° mesh study, all three levels passing P13's criterion; the tilt build's side session: the tilt conversion complete, steps 1-6, V-9 ✅; earlier: D-033, the limiter stays 0.05; D-034, the T7 copy is the workspace again, with a private GitHub copy))._

**P13 done (2026-12-08): V-7 ✅** in `Documentation/VALIDATION.md`. The specification is
`Documentation/reports/validation-naca0012.md`: section 4.2 has every run's outcome, and 4.5 the error figures with the
later additions, dated.
- **The result**, variant (b) (D-031), against CFL3D:
  - **At 10° on L3** (323,470 cells): CL −1.37 % and CD −1.9 counts. Extrapolated, CL is about −1.3 % and CD 4-6
    counts low. The mesh study is monotone, but its observed orders, 3.7 and 2.6, are above the formal 2.
  - **At 0° (L2):** CD −5.8 counts (−7.1 %), all of it pressure drag.
  - **At 15°:** on L2, CL −2.7 % and CD +41 counts (+19 %), all of it pressure drag. On L3 (the 15° mesh study,
    2026-12-09) the differences are −2.1 % and +14 counts. Extrapolated, CL is about 1.6-1.7 % low and CD 2-7 counts
    low, so most of L2's excess is discretization error.
  - **Friction** is within about 1 % at 0° and 10°. At 15° it moves with the mesh: −7.4 %, −1.1 % and +1.5 % on L1,
    L2 and L3. Cf is within 1.3 % between x/c 0.05 and 0.9 at 0° and 10°; at 15° it is 4.9 % low on L2 and 0.7 %
    high on L3.
  - **The seven codes:** the result lies outside their range at every angle.
- **Not converged, so no error figures:** both 40,000-iteration 15° runs and `L2-a10-xcheck`. The 15° cap was raised
  to 60,000 before any 15° comparison; the criterion is unchanged.
- **Diagnostics, not evidence.**
  - On one mesh the answer depends on the angle between the flow and the mesh axes (D4).
  - With the flow along a mesh axis, the limiter coefficient 1.0 closes most of the pressure-drag gap (D2, D3).
- **The user's answers (2026-12-08, D-032):**
  - tilt in placement becomes a flow angle (specification first);
  - the limiter default is the session's choice, quality before speed, decided by a study registered in advance;
  - the 15° mesh study runs after the limiter decision, at the chosen coefficient.
  The work is in progress in P13's side session (NEXT_SESSION item 0):
  - **the limiter study is done: K stays 0.05 (D-033, V-8).**
    - It was registered before any run (`limiter-default.md`), amended blind after two reviewers and the advisor, and
      its choice is coded in `p13_naca0012.py select`, tested on fabricated runs.
    - K 0.1 enlarges the frame difference; K 0.3 and 1.0 overshoot total pressure (cost gate C2).
    - No K removes the frame difference: at 45° CD is still 55 % off at 1.0. Quarter turns are exact.
  - **the 15° mesh study at 0.05 is done** (L1, L2, L3; caps 60,000, 60,000 and 120,000; `stage2.sh 0.05 15`,
    2026-12-08 13:30 to 23:14; L3 took 9.7 hours). All three levels pass P13's criterion at their caps. CL is
    1.48166, 1.50492 and 1.51409 and CD 0.032671, 0.025365 and 0.022663 on L1, L2 and L3: monotone, with observed
    orders 2.3 and 2.5 (`Documentation/reports/limiter-default/study.md`, `wall.md`). V-7's 15° assessment is
    extended (2026-12-09): most of L2's +41 counts at 15° is discretization error;
  - **G4 at 0.05, for information:** the app's default physics (3-D inviscid, draft wing, α 5°) shows the frame
    dependence too: the flow turned 5° and the mesh turned 5° differ by 1.26 % in CL. SA and SST miss P13's residual
    test (−3.75);
  - **the tilt conversion** (`Documentation/reports/tilt-as-flow-angle.md`, amended `470d6ca`; the user: "Yes, build
    it"). It makes a tilt and the same α agree, not right (V-8). **The conversion is complete (steps 1-6)**: step 4 (`Scripts/tilt-e2e.sh`,
    real SU2 on one kept mesh, 54 of 54 checks) is **V-9** ✅; step 5 (`e92fae1`) draws kept-mesh walls with W in the app
    and adds the self-test's pitch pair (26 of 26); its package test waits for item 20. Steps 1-3: step 3
    (`a6b9bb0`) turns results by W and R at open, draws the box with W and adds `aero_case_mesh_to_wind_matrix`; the
    refusal is gone; the build review's four findings are fixed (`dee15fc`, section 14 of the specification). Step 2
    (`babadff`): forces, history and status report CL, CD and CSF on the case's wind axes; SU2's values pass through
    bit for bit only without `meshToWind` and with α or β exactly 0 (`src/model/run_frame.*`). Step 1 (`8a4dbd4`, the
    tilt build's side session): meshing in the model frame M = T·A·S through one domain helper
    (`src/api/model_domain.hpp`), W = T·R·T⁻¹ and d_m (`case.cpp`), the four checks of section 3, `meshFrame` and
    `momentOriginModel`, the frame check and D-025 in the model frame, the mesh-frame config and `meshToWind` in
    `run-inputs.json`. **`aero_solver_prepare` refuses a rotation** (AERO_ERR_UNSUPPORTED) until step 3 turns forces,
    history, status and results to wind axes. At R = I nothing SU2 or Gmsh reads changed; two key-list tests gained
    the documented keys; steps 2-3 rewrote three sideslip-note tests. Steps 4-6 (CLI end-to-end, app, documents) are next; step 6's
    `ARCHITECTURE.md` frames and the new `Documentation/CFD_METHODS.md` are written, its V-entry waits for step 4.
- **2-D in the core.** It refuses 2-D output in `solve forces` and `results` (no CSF; "not supported"), so P13 reads
  SU2's own files. Its Cp and Cf self-checks reproduce SU2's pressure force and friction drag.
- **Internal disk:** 13 GB free (2026-12-09 10:15). The P13 temp folder holds the limiter study's `s1-*` and `s2-*`
  (682 MB), the only second copy of its evidence. V-7's 25 working folders (902 MB, evidence copied out) were moved
  to the Trash on 2026-12-09 with the user's agreement. Emptying it frees the space and makes the deletion permanent.

**The workspace is the T7 copy again (D-034, 2026-12-08; reverses D-029).** The user deleted
`/Users/theodor/Documents/aerotrace` at about 17:33. The workspace and repository is
`/Volumes/Samsung T7 SSD/aerotrace` on `develop`; the private GitHub repository `tedde1000/aerotrace` (remote `origin`,
default branch `develop`) gets every commit. `Scripts/sync-t7.sh` is retired.
- **Nothing committed was lost** (the T7 had `16e82f7`). The 15° study's evidence was rebuilt from the temp
  folders by `p13_naca0012.py collect`: L1 and L2 on 2026-12-08, and L3 on 2026-12-09 at 08:24, after it ended.
- **DeepGuard on the T7:** `xctest` is blocked (NEXT_SESSION item 20), so the package tests cannot run until the user
  adds a rule; the staged app and its self-test are allowed here (D-023).

**P11, M6 slice 3 (session 23's fork): built and tested headless; not drawn on screen.** `app-results.md` section 13:
the Analysis section reads a run from its folder (its own loader, so failed runs keep their history): SU2's
coefficients with their pressure, friction and momentum parts beside the core's own integration and the difference
(drag marked "not reliable" inline), forces, reference values, every note and the saved history's charts; nothing is
rerun. `results.realAnalysis` checks the app's rows against `forces.json` and a direct integration (within 4.4e-7) and a
fresh model reopening the project. **Package tests blocked since the crash** (DeepGuard and `xctest`): the user's
decision.

**P10, M6 slice 2 (session 23): built and tested headless; not drawn on screen.** `Documentation/reports/app-results.md`
section 12: the results handle kept with the shown run (`CoreResults`, a lock, released with its document); slices
normal to X, Y or Z; "Colour by" over every field the core reports with one range over the shown objects (objects
without the field drawn grey and named); the point probe by a click on the wall or the slice or a typed point (values at
the point and at the nearest node); streamlines from the core's default seeds. `results.realVolume` judges the real
wing run: the slice against the core's ray cast (0 of about 4,000 samples disagree), the probe through the app's click
path against the slice (within 1.3e-6), the streamlines by hue (1 of 1,827 segments).

**P9, M6 specification and slice 1 (session 23): specified, reviewed by the advisor, built and tested headless; not looked
at on screen.** `Documentation/reports/app-results.md` (M6 for P9-P11, slice 1 in detail): the Results section opens a
run of the project through the core and colours its wall in the 3D view by any field the core reads from SU2's files,
with Cool to warm (Moreland), Viridis, Grey or Rainbow (Turbo, the user's request, D-028), an automatic range (the wall's own minimum and maximum, never the info's)
or a manual one per field, a legend beside the view from the same table as the GPU, and the run's D-014 labels, the
core's verdict, which iteration the files hold and the core's results issues always visible. The self-test judges the
colouring pixel by pixel against the core's own ray cast on the pinned real SU2 fixture (0 of 600 samples disagree,
exact colours within 0.78/255) and colours the real wing run of `run.realSU2` through the app model.

**P8, M5 slice 4 (session 22): built, reviewed (five fixes) and tested headless; not looked at on screen.** `Documentation/reports/app-solving.md`: the Run
button meshes (or reuses the kept mesh) and runs SU2 in the temp folder, monitors residuals, coefficients and the log,
cancels, and moves the run into the case's runs folder with the core's verdict and D-014 labels; SU2 left by a crash
can be stopped or moved. The self-test runs the wing with real Gmsh and real SU2 (converged in 38 iterations, CL within
D-020's band) and a real cancel. Laminar and RANS-SA were run in SU2 for the first time (5 iterations each).

**P7, M5 slice 3 (session 22): specified; model and app model built.** `Documentation/reports/app-flow-solver.md`:
Flow, Fluid and Solver groups in the Simulation section, one typed `CaseSettingsChange`, the core's derived values as
read-outs, viscous physics offered with the core's own under-resolved warning. Built: (b) `ca98492` the model, (c)
`02b7526` the bridge's `aero_case_derived_json` and the app model's edits (171 package tests, self-test 17/17). (d) the groups
in the window and the self-test check (self-test 18/18). **P7 built and tested headless**; not looked at on screen.

**The look at the app (session 21, `Documentation/reports/app-meshing.md` section 10):** at the user's request the
session drove the staged app on the Mac (computer use) through NEXT_SESSION item 17: the six P6 steps passed (import,
Mesh, the wall preview, reuse without Gmsh, growth rate 3 refused, a real ⌘Q while Gmsh ran asked "Stop it and quit?"
and left no Gmsh), and so did Close Project during Gmsh, Manual mode's second mesh, much of the M3/M4/M5-slice-1 lists
and the Metal view on screen. Six findings: number fields committed every keystroke that changes the number, three
times each, and the layout of small windows (900 × 572; the app allows 820 × 520) broke: **both fixed in `0677edd`**
(`CaseNumberField` writes once per entry, Mesh writes typed values first, `NumberEntry` parses in the user's locale;
lower minimum heights and a compact 3D toolbar) and checked in the app at 820 × 572. Open: zoom anchored at the view
centre; six-digit read-outs with ambiguous decimal commas; the quality histogram drawn as floating bars; Advanced
ignoring an accessibility press; Geometry's status line without text at 820 × 572. M3, M4 and M5 are not marked done in `ROADMAP.md`:
the look was the session's, and it found things.

## Stage

**M0 Foundations: done. M1 Tracer bullet: done (first real simulation ran). M2 AeroCore: in progress
(10 modules: common, physics, model, render, geometry, domain, meshing, volmesh, solver, results; and the
`aerotrace` CLI, stages A and B). The whole chain (geometry → Gmsh → SU2 → forces) has run through the C API
(session 10).**
**M3 Application shell: built and tested headless (session 12); not yet looked at on the Mac.** The app
(`Source/App`) runs only from a copy staged on the internal disk (D-021); a DeepGuard rule lets that copy use the T7
workspace (D-023).
**M4 Geometry in the app: slice 1 built and tested headless (session 13, `Documentation/reports/app-geometry.md`, D-024):**
File ▸ Import Geometry…, the core's check in the Geometry section, each case's model, units, scale and axes, the
core's placed size, glTF with external buffers. Reviewed (8 findings, 7 fixed). Not looked at on the Mac.
**M4 close-out (P2, session 15, `Documentation/reports/m4-closeout.md`):** the Geometry section edits each case's
rotation and translation (per component, validated by the core; the view refits). Item 13 fixed for STL/OBJ/PLY (glTF/GLB
still leak through vtkLogger); item 14 fixed (`gmsh-output.log`); item 11 decided as D-025, code in P5. M4 is not marked
done: the user has not looked at the app yet (item 17).

**M4 slice 2, the Metal 3D view: built and tested headless (session 14, `Documentation/reports/app-viewport.md`):** the
core's render mesh placed by a case's matrix, orbit, pan, zoom, Fit and four standard views, wireframe, the core's
defect edges, picking through the core's ray cast; an offscreen self-test with PNGs. On screen for the first time in
session 21 (the session's look): it draws untouched and after a resize; orbit, zoom, Fit, the four views, wireframe
and picking work; pan, pinch and defect edges not tried.
**M5 Simulation in the app: specified (P3, session 16, `Documentation/reports/app-simulation.md`, advisor-reviewed, D-026).**
The engine probe (`AeroTrace --probe-engines`, headless, staged app) answered **yes**: the app runs Gmsh (Apple's Python)
and a temp-folder copy of SU2 as the launcher does and brings mesh and run into a project on the T7; no new DeepGuard
rule is needed (P4 not needed). Gmsh may even work in the project; SU2 may not (DeepGuard refuses its read on the T7).
**M5 slice 2 (P6, sessions 18-20, `Documentation/reports/app-meshing.md`): built and tested headless; looked at on the Mac by the session (session 21, section 10).**
Engine probe rerun on the current build: passed (CL 0.2812, converged in 38 iterations); SU2 in the project now also
passes with no DeepGuard block (cause unknown; D-026 unchanged). D-027: the mesh key gains the case's reference mode
(the check D-026 named held). Built: (b) mesh model (`41a70ae`: `MeshKey` schema 2, kept mesh needs
`mesh-inputs.json`, mesh presets/settings/changes, report and estimate parsers on real core output); (c) engine runner
(`6a5c335`: job spec, `ProcessEngineRunner` with SIGTERM then SIGKILL after 5 s, `job.json` by PID plus kernel start
time). (d1) (`c8fb604`, review fixes `669e525`, session 19): core events and log lines, `MeshingCore`, `MeshingTools` (wrapper, version, tools
JSON, mesher string), `CaseMesher` (prepare, reuse or run, cancel, `job.json`, live log, report, commit), tested
with real `/bin/sh` jobs through `ProcessEngineRunner`. (d2) (`c5ebed2`, `7ee186c`, session 20): the bridge's meshing
calls and the core's estimate (with its own failure), the app model's meshing state (Gmsh looked for once per
workspace, the reasons Mesh cannot run, one engine job at a time, cancel, stop-and-wait before close/open/remove,
Gmsh of an earlier session with Stop, mesh edits, kept meshes with their reports and the wall preview). (e)
(`0e7b1ef`, after the report fix `aefc6e0`): the Mesh group and Kept meshes in the Simulation section, the wall in the
3D view, the questions before Gmsh stops (close, open, new, quit, remove case). (f) (`fa5e818`): the self-test meshes
the draft wing with real Gmsh through the app model in a T7 project (`mesh.realGmsh`: 91,753 cells, acceptable, 0.8 s,
reuse without Gmsh, a new mesh in manual mode, the wall drawn) and checks mesh settings through the real core.

**M5 slice 1 (P5, session 17, `Documentation/reports/app-domain.md`): built and tested headless.** D-025 in the core
(`aero_solver_prepare` refuses auto reference values that differ from `mesh-inputs.json`); the Simulation section edits
one case's domain distances and reference values (auto values written into the case by the app), with the core's
domain box in the 3D view. Not looked at on the Mac.
**Remaining work, prompt by prompt: `Documentation/PROMPT_PLAN.md`.**

## Environment (audited 2026-11-10)

| Item | Value |
|---|---|
| Machine | Mac mini, Apple M4 (4 performance + 6 efficiency cores), 24 GB |
| OS | macOS 27.2.1, arm64 |
| Xcode | 27.2 at `/Applications/Xcode.app`, Swift 6.4.2, Apple clang 21.0.0 |
| Python | system 3.9.6 (Apple-signed `/usr/bin/python3`) |
| Internal disk | 5.4 GB free (2026-12-08); only temporary and staged files (D-034): the staged CLI and SU2, runs in the temp folder |
| Samsung T7 | APFS, ~92 GB free; the workspace `/Volumes/Samsung T7 SSD/aerotrace` (D-034), alias `~/T7/aerotrace` |
| GitHub | `tedde1000/aerotrace`, private, remote `origin`; what git tracks only (D-034) |
| Code-signing identities | none (`security find-identity` reports 0) |

## Toolchain on the T7

| Tool | Version | Location | State |
|---|---|---|---|
| CMake | 4.4.4 | `Dependencies/toolchain-venv` | works (Developer-ID signed). Generator: Unix Makefiles |
| Ninja | 1.13.2 | same venv | **unusable on the T7** (blocked by DeepGuard, see below) |
| VTK | 9.7.2, static, headless, 39 modules | `Libraries/vtk` | built, smoke-tested, linked by the core |
| Gmsh | 4.15.2 official SDK | `MeshingTools/gmsh` | works through `MeshingTools/gmsh-run.py` (Apple Python host); its tracked master is `Scripts/gmsh-run.py` |
| SU2 | 8.6.0, arm64, serial, built from source | `Solvers/su2/bin/SU2_CFD` | built 2026-11-11; runs (on internal-disk files only, see below) |
| Graphify | 0.9.106 | user tool (`~/.local/bin`) | code graph in `graphify-out/` (git-ignored). **Works again (2026-11-16)**: `graphify query` reads the graph, and the commit hook's rebuild completed (1,731 nodes). It does not index `Scripts/workflows/*.js`. Git hooks, `## graphify` section in `CLAUDE.md`, PreToolUse hook in `.claude/settings.json`. **Session 13 (2026-11-17 23:50):** `graphify query` fails with EPERM reading `graph.json` (Apple's `head` reads it); `graphify update .` was killed (exit 137); the commit hook's rebuild logged "no topology changes"; a second `graphify update .` after the code changes: exit 137 again |

## The file-access restriction that shapes everything (F-Secure DeepGuard, D-023)

F-Secure Mac Protection's DeepGuard (daemon `fscxfenced`) blocks programs it has no reputation for (anything built
locally, plus Gmsh's and Ninja's shipped binaries): no reading or writing on the T7, no changing or removing files in
the home folder; creating a file is allowed. Apple's programs, CMake (why was not looked up) and the user's `uv`
Python (DeepGuard: `known_clean`) pass. The temp folder (`getconf DARWIN_USER_TEMP_DIR`) is not watched. The system log shows each block
(`log show --last 1h --style compact --predicate 'process == "fscxfenced"' | grep "Got block"`). Signing with the
user's free Apple Development certificate (in the keychain since 2026-11-17, team Z3735KU4X3) did not help. Until
2026-11-17 this was blamed on macOS (D-012). Since 2026-11-17 19:27 a DeepGuard rule the user added lets the staged
app (and only it) use the T7 workspace (D-023, confirmed with a rebuild).

Interim measures in force:
- Gmsh runs inside `/usr/bin/python3` via `MeshingTools/gmsh-run.py` (the installed copy of `Scripts/gmsh-run.py`).
- Core unit tests stage temp files and `tests/data` on the internal disk (`build-core.sh`).
- SU2 was built in, and runs in, a scratch directory on the internal disk; results are copied
  to the T7 with Apple's `cp`. A 195k-cell run needs ~10 MB of scratch.
- The CLI and the app run from copies in the temp folder (D-018, D-021).
- The fix is a rule per program in "F-Secure DeepGuard Configuration" (D-023). The app has one (the user's,
  2026-11-17, confirmed); the engines, the CLI and the core tests do not. **The user's decision and action.** Sessions
  never change DeepGuard themselves.

## First real simulation (tracer bullet, 2026-11-11)

Rectangular NACA 0012 wing, chord 1 m, span 4 m, sea-level air, 30 m/s, α = 5°, inviscid
(`INC_EULER`), Gmsh mesh 195,436 tetrahedra / 38,048 nodes, far field 10–20 chords.

| Quantity | Value | Assessment |
|---|---|---|
| Convergence | 4.1 orders of pressure residual in 40 iterations, 8.9 s, 503 MB | converged; forces steady to 5 digits |
| CL | 0.3052 | plausible (Helmbold estimate 0.339; −10 %) |
| CD | −0.0072 | **unphysical sign**: true inviscid induced drag ≈ +0.007. Discretisation error on the draft mesh |
| CMy (¼ chord) | −0.0167 | — |

Mesh refinement study, 196k to 3.45M cells (`Documentation/VALIDATION.md`, V-1): CL stays
within 0.308–0.318 (converged to about 3 %); CD rises monotonically from −0.0071 to +0.0081
without levelling off, so drag is **not** mesh-converged. Consequence for the product: draft
meshes give an indicative lift and **no usable drag**; the UI must label this.
Solver cost: ~1.1 µs per cell per iteration; memory ≈ 160 MB + 1.5 MB per thousand cells.

Observed SU2 facts: `.vtu` point arrays are `Density`, `Pressure`, `Pressure_Coefficient`,
`Velocity` (3-component), all **non-dimensional** (`Pressure` = Cp/2 gauge, `Velocity` = V/V∞, `Density` = 1;
V-3); near-wall velocities of the inviscid runs break Bernoulli (V-3); no vorticity/Q for inviscid runs; `history.csv` header fields are
quoted and space-padded with a duplicated `"Time(sec)"`; `forces_breakdown.dat` gives
total / pressure / friction / momentum per coefficient; `SIGTERM` is handled, `SIGINT` is not.

## Completed functionality

- Workspace, repository (`develop`), recovery documents, architecture, decisions, roadmap.
- AeroCore foundation: C API (`aerocore.h`), modules `common`, `physics`, `model`, `render`,
  glue for those; `libAeroCore.dylib` installs to `Build/core/install`.
- Module `solver` (session 6, 2026-11-12): SU2 8.6.0 configuration for all four physics models
  (golden-tested option by option against the configuration that ran), run preparation (mesh
  link, case snapshot, run inputs), `history.csv` parsing for live plots, the run verdict
  (`notStarted|running|converged|diverged|maxIterations|failed`), forces with pressure/friction
  parts and dimensional values, C glue `aero_solver_prepare/_history_json/_status_json/_forces_json`.
  40 doctest cases (3888 assertions) against the real tiny SU2 run, reviewed by a four-lens
  workflow and corrected. Report and deviations: `Documentation/reports/core-solver.md`.
- Module `volmesh` (session 7, 2026-11-12): SU2 mesh reader (8.8 MB / 196k tetrahedra in 0.05 s,
  every malformed line reported with its number, lines SU2 would misread flagged), cell quality
  (radius ratio; Verdict-normalised scaled Jacobian), inverted cells per SU2's conventions, the mesh
  report and verdict, boundary and crinkle-cut slice render meshes, C glue `aero_meshing_report_json`,
  `aero_volume_mesh_*`. 32 doctest cases (15,524 assertions); checked on four large real Gmsh meshes
  (the leaky mesh is unusable, the tracer mesh acceptable, 220k prisms with 0 inverted). Reviewed by
  two agents and corrected. Report: `Documentation/reports/core-volmesh.md`.
- Modules `domain` + `meshing` (session 8, 2026-11-12, not reviewed): domain box, reference values and
  blockage; mesh plan from the case's relative sizes; the tested Gmsh recipe generated with every number
  inline (`domain.geo`); cost estimate (calibrated on the size sweep, 0.84–1.13x on all seven rows; it
  ignores the wake and the domain distances); Gmsh log events; job preparation (`mesh-inputs.json`,
  earlier outputs removed, foreign files refused). 46 doctest cases (2,060 assertions) on real Gmsh logs.
  One manual Gmsh run of the generated script: 189k tetrahedra, volmesh verdict acceptable. C glue linked
  since session 9. Report: `Documentation/reports/core-meshing.md`.
- Module `geometry` (session 9, 2026-11-16, not reviewed): STL/OBJ/PLY/glTF/GLB loading through VTK readers,
  welding with a visible tolerance, validation (open, non-manifold, inconsistent edges, degenerate and duplicate
  triangles, components, signed volume, orientation, meshable), surface and defect-edge render meshes, placed
  bounds, silhouette areas by rasterisation, STL export with feature patches bounded by sharp edges, C glue
  `aero_geometry_*`. 37 doctest cases (872 assertions) on shapes generated in code. Through the C API on the
  real tracer wing: 4 patches found from the single-solid STL; Gmsh meshed the prepared job (91,622 cells,
  volmesh acceptable) and kept the trailing edge exactly. Report: `Documentation/reports/core-geometry.md`.
- Integration through the C API (session 10, 2026-11-17, no core changes): `Validation/tools/smoke_solver.py` runs
  the tracer wing from STL to forces with `ctypes`, Gmsh and SU2 started from the job specs as a host would; SU2
  converged in 37 iterations, CL 0.2975 (tracer bullet 0.3052); history and status polled live without errors;
  39 error-path checks (28 documented codes, all right). Report: `Documentation/reports/core-integration.md`.
- Module `results`, stage A (session 11, 2026-11-17, one read-only review, fixes applied): opens a run's `flow.vtu`, `surface_flow.vtu` and
  `case.snapshot.json` (VTK errors caught on reader, executive and XML parser: nothing reaches stderr), converts SU2's
  non-dimensional arrays to SI fields with the run's free stream (F3 check, NaN counted, total-pressure warning,
  wall quantities from the wall file only, unknown arrays as `su2:*`), orients the wall per component (directed-edge
  closedness, SU2's dual faces), integrates forces (SU2's nine totals reproduced within 2e-6 on tiny and the pinned
  wing), info JSON, surface render mesh, C glue (slice, streamlines, isosurface, probe: `AERO_ERR_UNSUPPORTED` until
  stage B). 34 doctest cases (25,826 assertions). Report: `Documentation/reports/core-results.md`.
- Module `results`, stage B (session 11, second part, advisor only, no review agent): the core's vorticity and
  Q-criterion (`vtkGradientFilter`, analytic tests), slice, isosurface, probe and streamlines (`vtkStreamTracer`;
  default, line, grid and point seeds; `integrationTime`, `seedIndex`), all wired into the C glue and checked
  through the dylib. A line ends at its last point inside the volume, up to half a cell short of the boundary
  (deviation 11, accepted by the user for now: D-017). On about a million tetrahedra: open 0.38 s, slice and isosurface 5-6 ms,
  40 streamlines 0.11 s, 100 probes 0.10 s (warm cache). 50 doctest cases run (43,691 assertions) plus one
  opt-in timing case.
- CLI `aerotrace`, stage A (session 11, third part; `Documentation/reports/core-cli.md`): every command that starts
  no engine, JSON on stdout, exit codes 0-4, `test_cli` (static core, 6 cases). Runs only through
  `Scripts/aerotrace.sh`, which stages it on the internal disk (D-018); inputs must be on the internal disk.
  Stage B (session 11, fourth and fifth parts): `run_job` (`cli/process.cpp`) and `mesh run`, `solve run`, `run`
  (`cli/pipelines.cpp`); `Scripts/cli-e2e.sh` runs the tracer wing through the launcher (16 checks).
- M3 application shell (session 12; `Documentation/reports/app-shell.md`, D-021, D-022): `AeroTrace.xcodeproj` with
  the Swift package `AeroTraceKit` (AeroModel, AeroServices, AeroApp: manifest, settings registry and overrides, recents,
  storage monitor with a read-based access check, app log file, content-addressed mesh store, AppModel) and SwiftUI
  views; the core embedded and reached through a bridging header. `Scripts/build-app.sh`: 47 package tests hostless
  from the T7, app build, `AeroTrace --self-test` 8/8 on the staged copy. `Scripts/run-app.sh` opens the staged copy.
- M4 slice 1 (session 13; `Documentation/reports/app-geometry.md`, D-024): the bridge's `checkGeometry` (one core load:
  info, validation, placed bounds per case), `GeometryImporter` (copy under a free name, hidden copy then one rename,
  listing, DeepGuard hint), `CaseGeometry` (the case's geometry keys edited only after the core's validation), the
  Geometry section and File ▸ Import Geometry… (⇧⌘I); glTF buffers copied with the model. 76 package tests;
  self-test 11/11 (10/10 inside the workspace before step d).
- M4 slice 2 (session 14): `Source/App/AeroTrace/Viewport/` (MetalSupport, ViewportRenderer, ViewportView,
  ViewportCheck) and `AeroApp/ViewGeometry.swift`; 89 package tests; self-test 13/13 (Metal probe, offscreen render).
- M5 slice 1 (session 17; `Documentation/reports/app-domain.md`): core D-025 (`solver/run.cpp`, 7 test cases);
  AeroModel `CaseDomain`, `CaseReference`, `DomainReport`, `CaseDomainChange`, `CaseReferenceChange`, `CaseJSONEdit`;
  AeroApp domain per case in `checkGeometry`, grouped case edits, auto write-back, `simulationCase`; `SimulationView`
  with Domain and Reference values groups; the domain box in the renderer. 100 package tests; self-test 14/14.
- M5 slice 3, P7 (session 22; `Documentation/reports/app-flow-solver.md`): the Flow, Fluid and Solver groups
  (`CaseSetting`, `CaseSettingsChange`, the core's derived values, viscous physics with the core's warning); 171 package
  tests, self-test 18/18 (`simulation.flowFluidSolver`).
- M5 slice 4, P8 (session 22; `Documentation/reports/app-solving.md`): the Run action (mesh stage, then SU2 in the temp
  folder, the move into the project), the monitor with Swift Charts, cancel, runs per case with D-014 labels, SU2 left
  by a crash; reviewed (five fixes) and checked by the advisor (one fix). 197 package tests, self-test 20/20 with real
  SU2.
- M6 slice 1, P9 (session 23; `Documentation/reports/app-results.md`): AeroModel `ResultsInfo`, `ColorMap`, `ColorRange`,
  `ScalarColoring`, `ResultsProvenance`; AeroApp `AppResults.swift` (`ResultsDocument`, the results state, per-field
  ranges), `SurfaceHit`; `CoreBridge.resultsSurface`; the renderer's field pipeline; `ResultsView` and `ResultsLegend`;
  `ResultsCheck` (`results.fixtureColour`, `results.noValue`, `results.legendImage`) and `results.realRun`. 204 package
  tests, self-test 24/24.
- `Scripts/doctor.sh` (session 13): the start-of-session check of drive, space, toolchain and built pieces.
- Tested Gmsh recipes (3-D wing, 2-D NACA 0012 with boundary layer), wing STL generator.
- Real solver test data for unit tests: `Source/Core/tests/data/su2-tiny/` (456 KB).

## Active tasks

P14 (2026-12-10, a cloud session; draft PR #2 into `develop`): Part A's independent recheck and Part B's tool are
written and tested in the cloud; both run on the T7 (NEXT_SESSION section 7 item P14). Weekly allowance 99 % at the
start (the user's cap 97 %; the user chose to continue in the cloud).
2026-12-15: the advisor's review of PR #2 (2026-12-14) is taken: Part A's recheck was sound (two notes fixed); Part
B's tool was not ready for `all` and is fixed before any wing run (Gmsh pinned to 4 threads, only the engine's exits
count, Ctrl-C, a pause at an inviscid run's cap, the mesher's record checked; spec section 10 items 13-16). The
advisor re-checks the fixes on the T7 before the first wing run; then `run D1-inv`, `run H1-inv` alone, `all`.
2026-12-15, later (a cloud session, Opus 5.5 at max effort in place of the advisor, which has no credits): that
re-check is done (spec section 10's notes of 2026-12-15; draft PR from `claude/project-thread-4q6wrl` into `develop`).
The reading stands (D-036's 0.1-order limit is not taken). Fixed before any wing run: a SIGTERM that SU2 catches (it
exits 0) was recorded as a result; `solve status` went unchecked; nothing held the batch to one staged core (now
`binaries.json`); `run NAME` reran at once at its cap. Found for the user: the core's CL/CD window (D-015) still holds
the start-up transient when SU2 stops after 100-200 rows, so the app calls such a run NOT converged (a real 10-order
su2-tiny run, 100 rows: "maxIterations"); a core change, the user's decision.

Earlier: None running. P9 (M6 specification and slice 1) done headless in session 23 (2026-12-02 08:05); next the user's look at
the Results section (and at P7/P8's groups), then P10 in a fresh session. Weekly allowance about 59 %, 5-hour window
about 60 % (2026-12-02 08:05).

Earlier: P7 and P8 done headless in session 22 (2026-12-02 01:12). Weekly allowance 50 %, 5-hour window 64 % (01:09).

Earlier: P6 (M5 slice 2) done in session 20. Weekly allowance 27 % (2026-12-01 14:45).

None running. Weekly allowance at 76 % after session 17 (resets Monday 2026-11-23 20:00 CET). M4 and M5 slice 1
built and tested headless. Waits for the user to look at the app (P1, `NEXT_SESSION.md` section 4, item 17); next P6
(`Documentation/PROMPT_PLAN.md`).

## Outstanding problems / risks

- DeepGuard (above): blocks the engines, the CLI and the core tests on T7 files; the app has a rule (D-023).
- Drag accuracy: needs finer meshes, leading-edge refinement and, for viscous drag, prism layers.
- The app (M3) may use the T7 workspace since the user's DeepGuard rule (D-023); it still cannot change files in the
  home folder; its windows have not been looked at. Opening the build on the T7 fails at launch ("Library missing"); use `Scripts/run-app.sh`. Gmsh cannot be made to repeat a mesh (V-2 troubleshooting): meshes are kept and reused, and
  the CLI's end-to-end check allows a fresh mesh's CL 10 % (D-020; 29 draft values 0.2744–0.3080). `results` reads no viscous SU2 output yet: its viscous conversions are
  tested on generated grids only; its probe and tracer are tested on tetrahedra only (boundary-layer meshes have
  prisms). Streamlines stop up to half a cell short of the boundary (`core-results.md`, deviation 11;
  accepted for now, D-017).
- Usage budget: weekly allowance is the pacing constraint (see `NEXT_SESSION.md`); Ultracode
  review workflows can exhaust a 5-hour window in under 20 minutes.
- Solver questions (`Documentation/reports/core-solver.md`): answered by the user 2026-12-15 (D-037): D-015
  confirmed; no `stalled` state; status takes the iteration limit from the run's snapshot, the targets from the
  caller. Sideslip: settled by D-032's projection onto the case's wind axes.
- Volmesh questions (`Documentation/reports/core-volmesh.md`): answered (D-037): a remeshed wall volume more than
  2 % off is a warning (`wall_volume_differs`, poor), more than 10 % unusable (`leaky_wall` if smaller,
  `wall_larger_than_surface` if larger; tiny coarse mesh: -2.49 %, now poor; real leak: -100 %); with the triangles
  kept (`remeshSurface` off) more than 2 % stays unusable; the specification's text says what the parser does;
  mirrored meshes stay unusable. The 2D wall name: settled by P13 (`wall_name`).
- Geometry (`Documentation/reports/core-geometry.md`): the user's answers are D-016 (exact row silhouettes,
  full-precision ASCII export only, reader warnings shown). A glTF with a missing texture image now loads (images are never read).
- Domain + meshing questions (`Documentation/reports/core-meshing.md`): answered (D-037): the estimate stays
  until P12; the default distances (a box 7x the recipe's for the tracer wing) are decided after V-6; the in-script
  `AbortOnError` stays; "Re-mesh the surface" off gets a caution line in the app. Open for P12: the results views do
  not carry the mesh verdict.
- Integration findings (`Documentation/reports/core-integration.md`): in "auto" reference mode the host must copy
  `aero_domain_json`'s reference into the case and the core does not check (a skipped copy gave CL 4x too high,
  unflagged); Gmsh meshes differ on every run of the same script and no option fixes it, so draft CL varies about ±6 % (V-2, D-020); a VTK
  executive error reaches stderr; the Gmsh job captures into Gmsh's own `-log` file.
- Graphify graph is dominated by vendored headers. The exit-137 kills of sessions 5-8 did not recur on
  2026-11-16 (hook rebuild completed). `graphify claude install` gets `EPERM` on `CLAUDE.md` (D-012).

## Known bugs

- SU2 8.6.0 build fails unless the build directory is inside the source root
  (`CFlowTractionInterface.cpp` line 34: an include one `../` short). `Scripts/build-su2.sh` was rewritten for
  it in P16 (2026-12-10) and run to the end on Linux; its first run on the Mac (`--build-only`) is open
  (`Documentation/reports/housekeeping-p16.md`, NEXT_SESSION section 4 item 3).
- `Scripts/gmsh-run.py` is the tracked master of `MeshingTools/gmsh-run.py` since P16 and finds the SDK from
  both places (checked with a stand-in SDK on Linux). The installed copy on the T7 is still the old one until a
  Mac session compares and copies them (NEXT_SESSION section 4 item 4).

## Build status

2026-12-15 (a cloud session on Linux, D-037, **not yet built on the T7**): the core's eight non-VTK suites pass
(`test_solver` with the new D-037 case, `test_volmesh` 32 cases); the changed core files and tests compile without
warnings under clang `-Wall -Wextra -Wpedantic` (the two `-Wc++20-extensions` warnings at `test_status.cpp:570` that
the T7 saw are fixed). Not built there: geometry, results, the CLI (`pipelines.cpp`'s new stderr lines: only a
syntax check with clang and GCC), `test_cli` and the app (`MeshViews.swift` gets the caution line, `SolverRun.swift`
a comment; uncompiled).
2026-12-15 (T7, SESSION_LOG "Local T7 verification of the five open pull requests"): PRs 1-5 merged; core 11/11 with
no duplicate-library warning, cli-e2e 19/19 (second run), staging 14/14, app build and self-test 26/26.
2026-12-10 (a cloud session on Linux, draft PR 3, **not yet built on the T7**): the core's eight non-VTK suites pass
(`test_solver` 55 cases, two new for 2-D breakdowns); `Scripts/test-aerotrace-staging.sh` 14 of 14. Not built there:
geometry, results, the CLI, `test_cli` and the app (one line of `MeshViews.swift` changed, uncompiled).
2026-12-02 (session 23's fork, P11 at 17:44): app build and staged self-test 26/26; package tests 212 at 17:32, blocked by
DeepGuard (`xctest` on the T7) since the Mac's crash at about 17:38.
2026-12-02 (session 23, P10 done at 14:31): 210 package tests (79 services, 60 model, 71 app), self-test 25/25, no warnings.
2026-12-02 (session 23, P10 at 08:34): 207 package tests (79 services, 59 model, 69 app), self-test 25/25, no warnings.
2026-12-02 (session 23): start checks clean (doctor, core 11/11, cli-e2e 19/19, 197 package tests, self-test 20/20);
after P9 204 package tests (79 services, 59 model, 66 app), self-test 24/24 with real Gmsh and real SU2, no warnings.
2026-12-02 (session 22): start checks clean (core 11/11, cli-e2e 19/19); after P7 171 package tests, self-test
18/18; after P8 197 package tests (79 services, 55 model, 63 app), self-test 20/20 with real Gmsh and real SU2 (01:08), no
warnings.
2026-12-01 (session 20): start checks clean (core 11/11, cli-e2e 19/19, 140 package tests, self-test 14/14); after
(d2) `build-app.sh`: 153 package tests (66 services, 38 model, 49 app), self-test 15/15 (14:36), no warnings; after
(e) and (f): 153 package tests, self-test 17/17 with one real Gmsh run (14:43), no warnings; after the review fixes
(`0d63321`): 155 package tests, self-test 17/17 (14:53).
2026-11-30 (session 19): start checks clean (core 11/11, cli-e2e 19/19, 118 package tests, self-test 14/14); after
(d1) and its review fixes `build-app.sh`: 140 package tests (66 services, 38 model, 36 app), self-test 14/14.
2026-11-30 (session 18): `build-core.sh` 11/11 (20:34); `cli-e2e.sh` 19/19 (20:35); `build-app.sh` 118 package tests, self-test 14/14 (20:54).

`Scripts/build-core.sh` → build ok, 100 % of 11 test suites pass (2026-11-18 07:55, session 17, with D-025). One linker
warning (`ignoring duplicate libraries`), present since session 1; no compiler warnings. P16 (2026-12-10) set CMake's
policies CMP0156 and CMP0179 against it; gone on the T7 since (2026-12-15, 11/11).
2026-12-10 (P16, a cloud session on Linux, no VTK): the eight non-VTK modules build and pass 8 of 8 suites with CMake
3.28.3 + GCC + GNU ld and with CMake 4.5.1 + clang + LLD; the CLI and `test_cli` are skipped without VTK.

## Last successful test

- App (2026-12-02 08:03, session 23): `Scripts/build-app.sh`: 204 package tests, self-test 24/24: `results.fixtureColour`
  (the pinned real SU2 fixture coloured through the window's draw path: Cp and velocityX stepped at their visible medians
  agree with the core's ray cast at all 600 and 617 counted samples; exact colours at 545 samples, worst 0.78/255),
  `results.noValue`, `results.legendImage` and `results.realRun` (the converged and the cancelled wing run opened
  through the app model; velocityMagnitude's range the wall's own, 30.27 against the info's 34.46 m/s; SU2's "Exit
  Success" in both logs). `Logs/build-app/results-*.png` looked at.
- App (2026-12-02 01:08, session 22): `Scripts/build-app.sh`: 197 package tests, self-test 20/20: `run.realSU2` (the
  draft wing at α 5° through the app model: SU2 8.6.0 converged in 38 iterations, CL 0.2882; a real cancel answered
  SIGTERM in 0.2 s) and `run.realSU2.clBand` (−3.1 %, D-020).
- App (2026-12-01 14:53, session 20): `Scripts/build-app.sh`: 155 package tests pass, self-test 17/17: `mesh.bridge`
  (the real core's estimate, prepare, parse, a mesh wall), `mesh.settingsAndReport` (presets and edits through the real
  core), `mesh.realGmsh` (the draft wing meshed by real Gmsh through the app model in a T7 project;
  `Logs/build-app/viewport-mesh-wall.png`).
- App (2026-11-30 20:54, session 18): `Scripts/build-app.sh`: 118 package tests pass (48 services, 34 model, 36 app), self-test 14/14. Engine probe (staged app, 20:35): all steps ok.

- App (2026-11-18 08:02, session 17): `Scripts/build-app.sh`: 100 package tests pass, self-test 14/14
  (`simulation.domainPreview`: box 160 × 110 × 110 m around the 10 m cube, 12 of 12 edges drawn). Core 11/11 suites;
  `Scripts/cli-e2e.sh` 19/19 (a first run 18/19: a fresh mesh's CL 0.2676, D-020). Engine probe not rerun.
- App (2026-11-18 07:25, session 16): `Scripts/build-app.sh`: 91 package tests pass, self-test 13/13. Engine probe
  (`--probe-engines`, under `env -i`): Gmsh in the temp folder and in the project, SU2 in the temp folder (converged, 37
  iterations, CL 0.2887), the kept-mesh chain C; results read back in the project. Core 11/11 suites (start).
- App (2026-11-18 01:10, session 15): `Scripts/build-app.sh`: 91 package tests pass, self-test 13/13. Core: 11/11
  suites; `Scripts/cli-e2e.sh` 19/19 (two new checks on the Gmsh capture log).
- App (2026-11-18 00:45, session 14): `Scripts/build-app.sh`: 89 package tests pass, no warnings, staged self-test
  13/13: `viewport.metalProbe` (Apple M4, no window) and `viewport.offscreenRender` (L body from the front, box equal to
  the core's placed bounds, core ray cast on the projected point; open cube with wireframe, defect edges, marker).
- App (2026-11-17 23:50, session 13): `Scripts/build-app.sh`: 76 package tests pass, no warnings, staged self-test
  11/11 (`geometry.coreCheck`, `geometry.importAndPlace` with the real core); the same binary's self-test 11/11 with
  DIR inside `Temporary/m4-selftest/` on the T7, no DeepGuard block. Core 11/11 suites and `Scripts/cli-e2e.sh` 17/17
  at the session's start.

- DeepGuard rule (2026-11-17 19:30): the staged app's self-test inside the T7 workspace 8/8, workspace "Ready",
  also with a different (Release) binary at the same path; no DeepGuard block (D-023).
- App (2026-11-17 19:58): `Scripts/build-app.sh`: 50 package tests pass, app builds without warnings, staged
  `--self-test` 8/8; the T7 root is reported not accessible, naming F-Secure DeepGuard (D-023).

- Core unit tests: 10/10 suites (common, physics, model, render, geometry, domain, meshing, volmesh, solver, results).
- Through the C API (`ctypes`, 2026-11-17, stage B): on su2-tiny, slice (530 vertices), Q-criterion isosurface
  (1667), default streamlines (1676 line vertices, 15 fields), an option error with its key, probe inside.
- Through the C API (`ctypes`, 2026-11-17): `aero_results_open` / `_info_json` / `_integrate_forces_json` on the
  pinned wing-draft surface: CL 0.297477, CD −0.013366, CMy −0.021295, equal to SU2's `forces_breakdown.dat`.
- Through the C API (`ctypes`, 2026-11-17): tracer wing STL → Gmsh job → SU2 job → status `converged`, forces
  equal to SU2's own files; CL 0.2975 (`Validation/tools/smoke_solver.py`, `core-integration.md`).
- Through the C API (`ctypes`, 2026-11-16): tracer wing STL → validate → domain → estimate → `aero_meshing_prepare`
  → Gmsh (wrapper) → `aero_meshing_report_json`: acceptable, trailing edge kept (`core-geometry.md`).
- Manual: the meshing module's generated script for the tracer wing → Gmsh (wrapper) → volmesh report
  acceptable (`Validation/runs/meshing-check/`, 2026-11-12).
- End-to-end by hand: wing STL → Gmsh → SU2 → `flow.vtu`, `surface_flow.vtu`, forces.

## Immediate next actions

See `NEXT_SESSION.md`.
