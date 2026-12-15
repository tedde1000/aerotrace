# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-12-10 14:45 (pull request 1, D-035: the false "diverged" on zero-thickness bodies, to be tested on the T7 before merging; earlier, 2026-12-10 (**a cloud session, branch `claude/project-thread-88b1ke`, draft PR #2 into `develop`: P14 Part A's independent recheck written (`Validation/tools/p14_recheck_a.py`); its `derived` mode agrees with report.json on 289 of 289 figures; its `evidence` mode runs on the T7. P14 Part B's tool written (`Validation/tools/p14_wing.py`, tested here against a fake CLI) with its readings in spec section 10, before any wing run; the wing runs on the T7 after the advisor confirms section 10**, section 7 item P14; earlier, 2026-12-09 19:25: **P14 Part A done: V-10 ⚠️ written (8a26a48), its independent check pending; Part B not run; stopped at 99 % weekly**; see section 7 item P14; earlier, 14:16: its specification `Documentation/reports/validation-p14.md` registered, reviewed by two independent reviewers and amended before any run; Part A's seven flat-plate runs started 14:15 in the background; Part B, the wing, registered and not run; the user's cap is 97 % weekly; section 7 item P14; earlier, 11:45 (the app uses the Icon Composer icon, `Source/App/AeroTrace/AeroTrace.icon`; the main checkout's core rebuilt, self-test 26/26; earlier, 09:45: P13's side session: **P13 done**, V-7 ✅, its 15°
assessment extended with the 15° mesh study: most of L2's +41 counts at 15° is discretization error; the limiter
study is done, D-033; the tilt conversion is complete (steps 1-6; V-9 ✅; the app's package test waits for item
20), section 7 item 0. **The workspace is the T7 copy again (D-034)**: the user deleted the internal-disk copy;
GitHub keeps a private copy. The DeepGuard rule for `xctest` on the T7 is still the user's, item 20)._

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
- A session here starts at about **175k tokens** before any work (plugins, connectors, skills; measured
  2026-11-17), and resuming a long conversation after a limit reset is costly. **Keep sessions short and start
  fresh ones**; the documents in this repository carry the context.
- M4 slice 1 (session 13, implemented directly, two advisor calls, one read-only Sonnet review agent of about 161k
  tokens): about **31 %** of a 5-hour window (3 % to 34 %) for everything, steps (a)-(d) and the fixes; weekly 58 % to 62 %. The conversation's
  context reached 79 % first: **the context, not the window, ends a session of this size**; start fresh sessions.
- P6 steps (d2)-(f) (session 20, directly, the advisor once, in the compacted conversation of session 18 with a 1M
  context window): 5-hour window **29 % to 53 %** for the start checks, reading the code (context 21 % to 38 %), the
  plan and (d2) in two commits (14:16-14:38 CET); **53 % to 65 %** for (e), (f) and the report fix (to 14:45, measured);
  then the advisor, one review agent and its fixes **65 % to 77 %** (to 14:54); weekly 22 % to 29 %; context 21 % to 63 %. With 1M of context the 5-hour window, not the context, sets the size.
- The look at the app through computer use (session 21, directly, the advisor twice, no agents): 5-hour window **7 %
  to 39 %** (19:09-19:45 CET) for the start checks, driving the app (about 75 screenshots and zooms; four full-screen
  approvals and two access grants by the user) and the write-up with its corrections; weekly 30 % to 34 %; context
  22 % to 48 % of 1M.
- The fixes for findings 1 and 2 in the same conversation (session 21, the advisor twice, no agents): 5-hour window
  **39 % to about 66 %** (19:50-20:15 CET), weekly 34 % to 37 %, context 48 % to about 65 %; the user had guessed 43-45 %.
  The cost was the conversation's size (every step re-read 500-630k tokens) and the in-app check (about 40 screenshots
  and zooms). **Do new P-steps in a fresh session**; a long conversation makes each step dear even with 1M of context. Screenshots are the cost:
  batch actions, zoom only where the result is read, and use the app's file log as the evidence.
- P7's specification (session 22, a fresh session started by session 21, the advisor once, no agents): 5-hour window
  **69 % to 82 %** (20:10-20:28 CET) for the start checks, reading the case model and the app's edit path (about 10 %
  on its own), the real core's outputs and the specification; weekly 38 % to 40 %; context 19 % to 34 % of 1M. The
  window stood at 69 % when the session started; the user chose to start anyway and stop new work at about 90 %.
  Then steps (b) (model, 7 tests) **82 % to 85 %** and (c) (bridge and app model, 4 tests, one compile fix) **85 % to
  89 %** (20:28-20:36 CET), weekly to 41 %, context to 40 %: about 3-4 % per build step once the code has been read.
- P8 (session 22, after the reset, in the same conversation; the advisor three times, one review agent): 5-hour window
  **11 % to 64 %** (00:09-01:09 CET): start checks, reading the solver side, the specification and its checks on the
  real core (11-28 %), steps (b)-(g) (28-41 %), then the review agent (about 268k subagent tokens, 17 minutes, max
  effort), its five fixes, the advisor's check and its one fix (41-64 %); weekly 43 % to 50 %; context 44 % to about
  78 % of 1M. The review was the dearest part and found one medium defect; the advisor's last check found another.
- P9 (session 23, a fresh session; the advisor three times, no agents): 5-hour window **21 % to 58 %** (07:27-08:05
  CET): start checks and reading the results, viewport and solving code and the core's real outputs (21-30 %), the
  specification and the advisor's two rounds (30-36 %), steps (b)-(f) with seven builds (36-58 %); weekly 53 % to 58 %;
  context 16 % to 57 % of 1M. About 4-5 % per build step once the code had been read.
- P6 step (d1) (session 19, directly, the advisor once): 5-hour window **35 % to 49 %** for the start checks, the
  plan and (d1) with its tests (about 21:00-21:40 CET), weekly 5 % to 7 %; context **36 % to 69 %**, of which reading
  the code for (d) alone took 36 % to 53 % before any code. (d) did not fit one session, so it was split (d1/d2).
  Then a review **workflow of two read-only Sonnet reviewers** (high effort, capped at about 25 tool calls and 6
  findings each; about 350k subagent tokens, 3 minutes) plus its eight fixes: **52 % to 65 %** of the 5-hour window,
  weekly 7 % to 9 %, context 73 % to 83 %. It found two real test gaps and six small defects: worth it for code that
  runs processes.
  `OPUS_GUIDE.md`'s "above about 250k tokens: finish nothing new" predates these measurements (sessions start at about
  175-180k of a 500k window); the working limit for new work is about 65 % of the window.
- P6 steps (a)-(c) (session 18, directly, the advisor once, no review agent): **11 % to 30 %** of the 5-hour window
  (20:33-20:58 CET), weekly 2 % to 4 %; context 36 % at the start to 71 % (measured). The context set the size again: specification, probe,
  key check, model and runner; the flow, UI and self-test did not fit.
- P5, M5 slice 1 (session 17, directly, the advisor twice, no review agent): **31 % to 59 %** of the 5-hour (one review agent included)
  window, weekly 72 % to 76 %; context 35 % at the start (before any work) to about 77 %: the context, again, set the size.
- P3, M5 specification and engine probe (session 16, scheduled run, the advisor three times, no review agent): **3 %
  to 27 %** of the 5-hour window, weekly 69 % to 72 %; context reached about 60 %, so D-025's optional code was skipped.
- P2, M4 close-out (session 15, directly, the advisor on the specification, no review agent): **66 % to about 80 %** of
  the 5-hour window, weekly 66 % to 68 %. Started with only 34 % left, so item 11's code moved to P5 at the review's
  threshold.
- M4 slice 2 (session 14, directly, the advisor on the specification, no review agent): about **20 %** of a 5-hour
  window (42 % to 62 %), weekly 63 % to 65 %, in a conversation resumed after one compaction.
- Weekly allowance on 2026-11-17 01:50 CET: all models **19 %**, Fable 9 % (resets 2026-11-23 20:00 CET).
- CLI (session 11): stage A about 61 % to 78 % of a 5-hour window; stage B item 7 82 % to 88 % (after a
  compaction); weekly 28 % to 32 %.
- `results` stage A (session 11, implemented directly, advisor before coding, no workflow): about **20 %** of a
  5-hour window (7 % to 27 %, including start-of-session reading); one read-only Sonnet review plus fixes another
  10 % (to 37 %); weekly 21 % to 25 %. The estimate was a full window. The conversation reached about 420k tokens
  (sessions start at about 160-175k): start stage B in a fresh session.
- integration, solver half (session 10, no review, no workflow): about 10 % of a 5-hour window (83 % to 93 %),
  weekly 11 % to 12 %, inside the 15-25 % estimate.
- `results` specification (session 10, after the 01:00 reset): writing it about 10 %; a two-agent review workflow
  (Fable design + Sonnet fact check, 390k subagent tokens, 15 minutes) **about 40 %** of a 5-hour window (10 % to
  50 %), weekly 14 % to 19 %, Fable 0 % to 9 %. It found 21 real problems: worth it for a specification, too dear
  for routine work.
- geometry (session 9, no review): about 33 % of a 5-hour window including the C API run and one Gmsh run.
- domain + meshing (session 8, no review): about 56 % of a 5-hour window including a manual Gmsh check.
- volmesh (session 7): implementation 27 %; a two-agent review (about 40 tool calls each) 23 %; fixes 15 %.
- The user's chosen setup: Opus 5.5, max effort, Ultracode on, Fable 5.2 as advisor. The user
  switches the advisor on with `/advisor fable` (`/advisor Fable 5.2` is refused; a session cannot
  do it; inside pasted text it is not run). In session 10 `/advisor fable`, sent as a message of its own, made the advisor tool available, backed by Opus 5.5
  until the next compaction or /clear (the command's own output); Fable advises after that.

Rules that follow:
1. Call the usage tool before launching anything. Never run more than one or two agents at once
   unless the window has room for all of them (see the measurement above).
2. Prefer Sonnet/Opus for implementation agents and for routine lead work; spend Fable only on
   design questions and reviews.
3. Agents must write code to disk early and write a report file before returning.
4. If a workflow stalls on a limit, stop it explicitly. Do not leave it to retry.

## 1. What AEROTRACE currently contains

- Workspace + git repository on the T7 (`develop`), recovery documents, architecture,
  decisions (D-001…D-020), roadmap, validation record (V-0, V-1, V-2).
- Toolchain on the T7: CMake (venv), VTK 9.7.2 static headless (`Libraries/vtk`), Gmsh 4.15.2
  SDK (`MeshingTools/gmsh`), **SU2 8.6.0 arm64 serial** (`Solvers/su2/bin/SU2_CFD`).
- AeroCore (`Source/Core`): `aerocore.h` (full C API contract), modules `common`, `physics`,
  `model`, `render`, `solver`, `volmesh`, `domain` + `meshing`, `geometry`, `results` (stages A and B), all with C glue
  and tests.
- **The whole chain has run through the C API** (session 10): STL → validate → domain → mesh job (Gmsh) →
  mesh report → solver job (SU2, polled live) → status → forces. Script: `Validation/tools/smoke_solver.py`.
- Real solver output for unit tests: `Source/Core/tests/data/su2-tiny/` and `tests/data/solver/`; a real 3-D
  wing run (`flow.vtu`, `surface_flow.vtu`, 91k cells) in `Validation/runs/solver-check/evidence/run/`
  (git-ignored).
- Complete written specifications for the built modules: `Scripts/workflows/core-modules.workflow.js`.

The application shell exists (M3, session 12; `Source/App`, `Documentation/reports/app-shell.md`). The CLI is complete (stages A and B): every command, including `mesh run`, `solve run` and
`run`, which start Gmsh and SU2 (`Documentation/reports/core-cli.md`).

## 2. Most recently done

P13's side session (2026-12-07 22:52 to 2026-12-08 04:15, started by session 23; the advisor several times, no review
workflow): **P13 done, V-7 ✅.**
- Every evidence run was judged by P13's criterion. L3 at 10° and both 60,000-iteration 15° reruns converged.
- The report gained Cf against CFL3D, with a friction self-check.
- V-7 has the mesh study, 15° and Cf (`4652afb`, `898e679` and the final commit).
- Section 7 item 0 has the figures and the user's open decisions.

Session 23's fork (2026-12-02 17:20-17:50 CET, the user: "Continue now in a new fork"; a new 5-hour window, 15 % at the
start, weekly 80 %): **P11, M6 slice 3**: the core's forces and history captured (13.1: SU2's forces and the core's
integration agree within 5e-7 on the inviscid wing; without `forces_breakdown.dat` the parts are null; a real laminar
run's friction parts agree to about 1e-6), the advisor on the plan, specification section 13 (`fc06af2`), (b) model
(`e72f8c7`: force parts optional, the comparison rows), (c) Analysis's own loader (`762c5cf`), (d)-(e) the Analysis
section and `results.realAnalysis` with a reopen check (`fc3285e`). The Mac froze during the (c)-(e) commit: nothing
was lost (no file truncated, the commit redone). After the restart DeepGuard blocks `xctest` on the T7 (item 20).

Session 23, continued again (2026-12-02 14:24-14:32 CET, the user: "Continue now with P10."; a new 5-hour window, 69 %
at the start because of other work): (c) the point probe `1d63cae` (118 clicks through the app's click path on the
real slice match the slice's Cp within 1.3e-6), (d) streamlines `df1752c` (1 of 1,827 segment midpoints disagrees by
hue). 210 package tests, self-test 25/25. **P10 done headless** after the advisor's check (`app-results.md` 12.8).

Session 23, continued (2026-12-02 08:20-08:35 CET, the user: "Make a rainbow map avaliable sure, while the app runs for
2" and "Start it here. Use and follow graphify to save usage while not cheating out on work"): "Rainbow (Turbo)" added
and the two answers recorded (D-028, `213b719`); **P10 started in this conversation**: the core's slice, streamline and
probe outputs captured (`app-results.md` 12.1), the advisor on the plan, specification section 12 (`ac99164`), step (b)
in two commits: the kept results handle, `showSlice` and the scene's range (`2d59e10`), then the slice drawn with the
wall, "Colour by" over every field, the slice row and `results.realSlice` (`1b16122`: 0 of 4,030 samples disagree with
the core's ray cast on the real slice). 207 package tests, self-test 25/25. Stopped at the 5-hour window's 82 %
(resets 11:50 CET).

Session 23 (2026-12-02 07:25-08:05 CET): **P9, the M6 specification and slice 1**, in a fresh session started at the
user's request. Start checks clean (core 11/11, cli-e2e 19/19, 197 package tests, self-test 20/20). The real core's
`results info|surface` captured on the CLI check's wing run and on a copy of the pinned fixture: the info's ranges span
both grids (velocityMagnitude 34.08 m/s in the info, 30.19 on the wall), the wall is in wind axes, density is a
zero-width range, and SU2 writes its result files once more when it stops (one "File Writing Summary" after the last
iteration in four runs, then "Exit Success"). The advisor before writing and on the written specification
(`Documentation/reports/app-results.md`, `12214e3`, review `954ac53`): twelve points, all applied. Built: model
`161d906`, bridge and app model `41a96d7`, the field pipeline with `results.fixtureColour` and `results.noValue`
`61c69a2` (0 of 600 samples disagree with the core's ray cast; exact colours within 0.78/255), `results.realRun`
`3684e2e` (the app's own converged and cancelled wing runs), the Results section and legend `1d7c848`. 204 package
tests, self-test 24/24. Not drawn on screen yet.

Session 22, continued (2026-12-02 from 00:05 CET, after the usage reset): P7 step (d) (`010fcec`, self-test 18/18), so
**P7 is done** headless. At the user's request CLAUDE.md gained the effort table, the advisor rule and when a review
workflow is worth it. Then **P8** (the user: "start with P8 now"), in this session: start checks clean (core 11/11,
cli-e2e 19/19); the specification `app-solving.md` (`6363a93`), reviewed by the advisor (six gaps closed: a moved run
reads with its mesh path dead; the owner's PID in `run.json`; SU2's own 30 s kill grace; the Run's mesh stage sets
`meshingJob`; laminar and RANS-SA run in SU2, the first viscous runs here; hard self-test invariants with D-020's band
on its own line). Then built (b)-(g): see section 7.

Session 22 (started by session 21 for P7; the user chose to start at 69 % of the 5-hour window): start checks clean
(doctor, core 11/11, cli-e2e 19/19, 160 package tests, self-test 17/17). P7's specification
`Documentation/reports/app-flow-solver.md` (`6a2007b`, then the review), advisor-reviewed: Flow, Fluid and Solver
groups in the Simulation section; one typed `CaseSettingsChange` for their keys; the core's derived values
(`aero_case_derived_json`: Mach, Reynolds, the fluid in effect) as read-outs; Manual fluid starts from the values in
effect; viscous physics offered with the core's own `boundary_layer_unresolved` warning (item 18's default). Facts
checked on the real core: the Mach limit is reported at `case.flow.speed` also when a fluid edit crosses it, so flow and
fluid edits are refused by errors at either path; a fractional iteration count makes `aero_case_validate_json` fail.
Built: **(b)** `ca98492` `AeroModel/CaseSettings.swift` (`CaseSetting`, `CaseSettings`, `CaseSettingsChange`,
`FlowConditions`, `SolverCapabilities`) with 7 tests; **(c)** `02b7526` `CoreAccess.derivedCaseJSON`, the summary's
settings and derived conditions, `AppModel.changeCaseSettings` and `setFluidMode`, with 4 tests. 171 package tests,
self-test 17/17. **(d)** (after the usage reset) the Flow, Fluid and Solver groups (`UI/SolverViews.swift`) and the
self-test check `simulation.flowFluidSolver` with the real core: 171 package tests, self-test 18/18. **P7 is built**;
not yet looked at on screen.

Session 21, continued (the user: "Yes, fix them first", then P7, one P at a time; 19:50-20:15 CET): findings 1 and 2
fixed in `0677edd` after the advisor reviewed the design: `CaseNumberField` writes once per entry (Return, focus loss,
going away; Mesh writes typed values first through `FieldEdits`), Geometry's Scale/Rotation/Translation use it,
`NumberEntry` (AeroModel, five tests) parses in the user's locale; lower minimum heights and a compact 3D toolbar.
160 package tests, self-test 17/17. Checked in the rebuilt app at the real minimum window (820 × 572): one log line
per edit, a refused value reverts, a typed growth rate is written before Mesh starts, Scale 0 gives one alert, Rotation
Z 90 works; both sections fit. Left: Geometry's status line shows no text at that size. `app-meshing.md` section 10.

Session 21 (the user: "I rather let you do it, run the commands and stuff"; 2026-12-01 19:09-19:45 CET): start checks
clean (doctor, core 11/11, cli-e2e 19/19, 155 package tests, self-test 17/17 with real Gmsh). The session did item
17's look itself with computer use on the staged app (`Scripts/run-app.sh`), in a new project `Projects/Mesh
check.aerotrace`: the user's six steps passed (import, Mesh, the wall, reuse, growth rate 3 refused, a real ⌘Q while
Gmsh ran asking "Stop it and quit?", Gmsh gone with the app); also Close Project while Gmsh ran, Manual mode's second
mesh and Auto's reuse, no orphan row after relaunch, Downstream 20 and 0, orbit, zoom, the view buttons, Wireframe and
picking, all on screen. Six findings, none fixed (the user decides): number fields commit every keystroke that
changes the number, three times each; the layout of small windows (900 × 572; the app allows 820 × 520); zoom
anchored at the view centre; six-digit read-outs with ambiguous commas; the quality histogram drawn as floating bars;
Advanced ignoring an accessibility press. Report: `app-meshing.md` section 10;
evidence `Logs/app-look-20261201/`. No code changed; docs commit only.

Session 20 (the user: "continue with P6 now same chat but bigger context window"; 2026-12-01 from 14:16 CET): start
checks clean (doctor, core 11/11, cli-e2e 19/19, 140 package tests, self-test 14/14). The advisor reviewed the (d2)
plan (decisions: `app-meshing.md` section 9, "Step (d2)"). Built **(d2)** in two commits: `c5ebed2` the bridge
(`meshingPrepare(file:)`, `meshingParseOutput`, `meshWall`, the estimate in `checkGeometry` with its own failure) and
the test core's meshing; new self-test check `mesh.bridge`; a session-18 runner test's race fixed (log kept). `7ee186c`
the app model's meshing state (`AppMeshing.swift`) with 11 model tests. 153 package tests, self-test 15/15. Then
**(e)** `0e7b1ef` (the Mesh group, kept meshes with reports and the wall preview, the questions before Gmsh stops),
after `aefc6e0` (the mesh report's nulls, a defect of (b)), and **(f)** `fa5e818`: `mesh.realGmsh` meshes the draft
wing with real Gmsh through the app model in a T7 project (91,753 cells, acceptable, 0.8 s; reuse without Gmsh;
manual mode a new mesh; the wall drawn, `Logs/build-app/viewport-mesh-wall.png`) and `mesh.settingsAndReport`.
153 package tests, self-test 17/17. One read-only review agent: seven findings, fixed in `0d63321` (Mesh reads a case
changed on disk in first; Remove Case waits for a Stop in progress; `app-meshing.md` section 9). 155 package tests,
self-test 17/17. **P6 is done.**

Session 19 (the user pasted the handover with Ultracode and the workflow skill; 2026-11-30 from 21:00 CET): start checks
clean (doctor, core 11/11, cli-e2e 19/19, 118 package tests, self-test 14/14). Step (d) did not fit (context 53 % after
reading the code), so it was split. The advisor reviewed the plan: no fake runner (the fake core returns `/bin/sh` jobs
for the real runner), four `CaseMesher` cases (cancel before the start, a live `job.json` in staging, the poll ends on
exit, lines split at newline bytes), commit and docs before any review. Built **(d1)** `c8fb604`: `MeshingEvent`,
`MeshingProgress`, `LogLines` (AeroModel); `MeshingCore`, `MeshingTools`, `CaseMesher` (AeroServices); 16 new tests,
parse-output fixtures captured from the real core through ctypes. 134 package tests; `build-app.sh` 134 and self-test
14/14 (21:42). Decisions: `app-meshing.md` section 9. Then the review workflow (two Sonnet reviewers): eight findings,
all fixed in `669e525` (the log read during the run and `job.json` now tested, with a mutation check; cancel after
`decide`; one action per case; accurate failure texts; `readVersion` timeout vs signal). 140 package tests,
`build-app.sh` self-test 14/14. Not done: (d2), the bridge and the app model.

Session 18 (the user's prompt P6; 2026-11-30 evening): start checks clean (doctor, core 11/11, cli-e2e 19/19, 100
package tests, self-test 14/14). **Engine probe rerun** on the current build (the user's one exception): all steps ok,
SU2 converged in 38 iterations, CL 0.2812 (−5.5 %); **new: SU2 with its run folder in the project passed and DeepGuard
logged no block** (refused in session 16; cause unknown; D-026 unchanged). D-026's mesh-key check holds → **D-027**
(the key gains the reference mode). Specification `Documentation/reports/app-meshing.md`, advisor-reviewed. Built:
(b) `41a70ae` mesh model (`MeshKey` schema 2, kept mesh needs `mesh-inputs.json`, presets, settings, changes, report,
estimate); (c) `6a5c335` engine runner (`ProcessEngineRunner`, SIGTERM then SIGKILL, `job.json` by PID + start time).
118 package tests, self-test 14/14. `graphify query` and `graphify update .` work again.

Session 17 (the user's prompt P5): D-025 in the core (`222f9b2`; 11/11, cli-e2e 19/19 after one 18/19 from a fresh
mesh's CL, D-020). M5 slice 1 (`Documentation/reports/app-domain.md`, advisor-reviewed): model types (`5ab0f64`), app
model with auto write-back of reference values (`6935e02`), the Simulation section with Domain and Reference values
groups and the core's domain box in the 3D view (`c935c0c`). 100 package tests, self-test 14/14
(`Logs/build-app/viewport-domain.png`). Engine probe not rerun (permission refused outside `run-app.sh`).

Session 16 (scheduled run "aerotrace-p3-m5-spec-engine-probe" at 04:20; nobody at the Mac; the run paused about three
hours after its first tool calls and was continued at 07:15): PROMPT_PLAN step P3. Start steps clean (doctor, core
11/11, app 91 tests and 13/13). **Engine probe** `AeroTrace --probe-engines WORKSPACE PARENT` (`5f04300`, `cd0d81e`):
headless from the staged app, with the app's own project model: **yes**, Gmsh (Apple's Python) and a temp-folder SU2
run as the launcher does, mesh kept through `CaseMeshStore`, run copied into the project and read back (CL 0.2966,
then 0.2887 under `env -i`); Gmsh also works in the project; SU2 in the project is refused (one DeepGuard block, read of
`config.cfg`). **P4 not needed.** Specification `Documentation/reports/app-simulation.md` (P5-P8), advisor-reviewed: the
core must prepare against the kept mesh (D-025 reads `mesh-inputs.json` beside `mesh_path`), so probe step C ran that
chain; mesh key gains the reference mode; `job.json` for orphaned engines. D-026 recorded. D-025's code not done
(context limit); still P5's first task.

Session 15 (PROMPT_PLAN step P2; the prompt's placeholders were unfilled, so the session asked): the user's answers:
findings none yet (the answer was session 14's closing report, read as "not looked at the app yet"; correct this if
wrong), item 11 (a), items 13 and 14 fix. Specification `Documentation/reports/m4-closeout.md`, reviewed by the advisor
(order rotation/translation → 13 → 14 → 11; per-component merge in `apply`; item 11 design: mode at meshing, area by
the current area kind). Built: rotation and translation in the Geometry section (`8339456`); item 13 for STL/OBJ/PLY
(`73a1ab0`); item 14, `gmsh-output.log` (`fd18459`); D-025 written (`30ded13`), its code is P5's first task. 91 package
tests, self-test 13/13, core 11/11, cli-e2e 19/19. Report: `m4-closeout.md` section 7.

Session 14 (the user: "continue with the metal 3D view", then a prompt-by-prompt plan; no workflow): graphify
diagnosed (section 4, item 2). Specification `Documentation/reports/app-viewport.md`, reviewed by the advisor (probe
first, an asymmetric check body, one draw path). Built: (a) the Metal probe (`8b67111`); (b)+(c) view data, camera,
renderer and the offscreen self-test (`136a61a`); (d) the 3D view in the Geometry section (`8723295`). 89 package tests;
self-test 13/13; PNGs in `Logs/build-app/`. Report: `app-viewport.md` section 10. Plan: `Documentation/PROMPT_PLAN.md`.

Session 13 (the user's task "start M4"; no workflow, as asked): `Scripts/doctor.sh` written (item 5). Specification
`Documentation/reports/app-geometry.md`, reviewed by the advisor (no Remove in this slice; build order (a)-(d); D-024).
Built and committed: (a) the bridge's `checkGeometry` (`73b8c6b`); (b)+(c) File ▸ Import Geometry… (⇧⌘I), copy into
`geometry/` under a free name, the core's check in the Geometry section, each case's model, units, scale, forward/up
and the core's placed size (`64d4891`). 71 package tests; self-test 10/10, also inside the workspace on the T7.
(d) glTF external buffers (`b307421`); one read-only review, 7 of 8 findings fixed (76 package tests, self-test 11/11).
Report: `app-geometry.md` section 12.

Session 12 (scheduled run "aerotrace-m3-start", then the user live; 5-hour window 0 % → about 40 %, weekly 47 % → 52 %):
M3. A throwaway Xcode probe decided the layout (D-021): logic in the Swift package `AeroTraceKit`, tested hostless from
the T7; the app embeds the core and runs only from a copy staged on the internal disk. The specification
(`app-shell.md`) was reviewed by the advisor before coding. Built: the Xcode project, AeroModel, AeroServices (including
the content-addressed mesh store of D-022: one mesh serves an α or β polar, which corrects D-020's consequence), AeroApp
(AppModel), SwiftUI views, `--self-test`, `Scripts/build-app.sh`, `Scripts/run-app.sh`. The user reported that the app would
not open; not diagnosed (the only crash report was the session's own test of the T7 build). Ask how it was opened. No workflow was
used (the task said to write the code directly); one read-only review agent at the end.
Later, with the user: the file-access restriction behind D-012, D-018 and D-021 is **F-Secure DeepGuard**, not macOS
(D-023, from the system log and F-Secure's rule files). The user's free Apple Development certificate (now in the
keychain, team Z3735KU4X3) did not change it. The app now names DeepGuard when it refuses a folder. The user then
added a DeepGuard rule for the staged app: its self-test passes inside the T7 workspace, also after a rebuild.
Then, at the user's request: a Theme setting, a question before closing or quitting with changes that could not be
written, Show in Finder items and ⌘1-⌘7 section shortcuts (`app-shell.md`, end of section 13). The user wants M4
next (import a geometry from the File menu, look at it, check it).

Session 11, sixth part (60 % to 88 % of the 5-hour window, weekly 42 % to 45 %; about 45 Gmsh and 20 SU2 runs and
one advisor call): the user asked to solve item 12. Gmsh 4.15.2 was
tested setting by setting (V-2, "Troubleshooting"; tools in `Validation/tools/gmsh-repeat/`): no option makes a mesh
repeatable (Frontal-Delaunay, Delaunay, HXT, classic 3-D Delaunay, 1 or 4 threads, `Mesh.Reproducible`,
`Mesh.Optimize = 0`); MeshAdapt surfaces repeat only sometimes; surface and volume both move CL by percent; SU2 on
one mesh always repeats. The user chose D-020: meshes are kept and reused; `Scripts/cli-e2e.sh` checks a second
`solve run` on one mesh for identical coefficients and a fresh mesh's CL within 10 % (17/17).
Session 11, fifth part (after the 5-hour window reset; same conversation): CLI stage B item 8 (`6402cb7`):
`cli/pipelines.cpp` with `mesh run`, `solve run` and `run`; `Scripts/cli-e2e.sh` runs them through the launcher on
the tracer wing plus a SIGINT stop. Five attempts: 16/16, 15/16, 16/16, 14/16, 16/16 (the failures: CL more than 5 % low,
from the meshes). The advisor reviewed `run_job` and the plan before coding; one review agent then found 5 issues, 4 fixed
in `cd21d7a` (`core-cli.md`, "Review").
Session 11, fourth part (after a compaction; 82 % to 88 % of the 5-hour window): CLI stage B item 7, the job runner
`cli/process.cpp` (`83d97ef`): fork/exec with the engine in its own process group, stdout and stderr into the log,
200 ms polling, SIGINT/SIGTERM forwarded, start failures exit 3; 4 `/bin/sh` test cases; 11/11 suites. Stopped with
less than 15 % left, as agreed.
Session 11, third part: the CLI specification (`CLI` in `core-modules.workflow.js`, advisor-reviewed) and
CLI stage A (`Documentation/reports/core-cli.md`): every command that starts no engine, `test_cli` (6 cases, static
core), launcher `Scripts/aerotrace.sh` staging the CLI, the dylib and SU2 on the internal disk (D-018: an unsigned
binary cannot even load the dylib from the T7). 11/11 suites.
Session 11, second part: `results` stage B (`core-results.md`, deviations 11-15): the core's vorticity and
Q-criterion, slice, isosurface, probe and streamlines, all in the C glue and checked through the dylib; opt-in
timings (1M tetrahedra: open 0.38 s, 40 streamlines 0.11 s). 50 cases run (43,691 assertions); 10/10 suites.
Commits `c84104b`, `e31b743`, `1c5d71f`, `c3aaaa8` and the docs commits. No review agent this time. The user
accepted deviation 11 (where a streamline ends) for now: D-017.
Session 11: `results` stage A (`Documentation/reports/core-results.md`): open (VTK messages caught on reader, executive
and XML parser), SI fields with the F3 check and the total-pressure warning, wall orientation per component with SU2's
dual faces, force integration equal to SU2's nine totals within 2e-6 on tiny and the pinned wing, info JSON, surface
render mesh, all C glue (slice, streamlines, isosurface, probe: `AERO_ERR_UNSUPPORTED`). 34 cases, 25,826 assertions; one read-only review (no physics bug, fixes applied);
10/10 suites; checked through the dylib with `ctypes`. Commits `0f63b61`, `e34dbdd`, `6c89047`, `b669ee6`.
Session 10, second part: the `results` specification (`RESULTS`), reviewed by two agents and rewritten in two
stages. Facts F1–F5 were checked on real output: SU2 writes non-dimensional values; integrating the nodal Cp
reproduces SU2's nine force totals exactly; near-wall velocities of the inviscid runs break Bernoulli (V-3). The
3-D wing surface is pinned as a test fixture (`tests/data/results/wing-draft/`); `aerocore.h` comments now match
the forces layouts and list the group `solver`.
Session 10: the solver half of the integration, no core code changed. The script runs Gmsh and SU2 from the job
specs exactly as `aerocore.h` describes and checks the glue's numbers against SU2's own files: converged in
37 iterations, CL 0.2975 (tracer bullet 0.3052, −2.5 %), live polling clean, 39 error-path checks, every documented code right.
Four findings need the lead (section 4, items 11–14). Details: `Documentation/reports/core-integration.md`;
repeatability: V-2 in `Documentation/VALIDATION.md`.
Session 9: the `geometry` module and the front half of the integration (`core-geometry.md`).
Sessions 6–8: `solver`, `volmesh`, `domain` + `meshing` (`core-solver.md`, `core-volmesh.md`, `core-meshing.md`).

## 3. What currently works

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace" && Scripts/build-core.sh   # 100% tests passed out of 11
Scripts/doctor.sh         # drive, space, toolchain, built pieces (read-only)
Scripts/build-app.sh      # 212 package tests (blocked on the T7 since 2026-12-02 17:40: run them from the internal disk, item 20, then --no-test), app build, staged self-test 26/26 (real Gmsh ~1 s; real SU2 run + cancel ~5 s), Logs/build-app/viewport-*.png and results-*.png
Scripts/run-app.sh        # opens the staged app (a window: only when someone is at the Mac)
```
- Gmsh: `/usr/bin/python3 -I MeshingTools/gmsh-run.py <script.geo> -nt 8 -log <log> -`
- SU2: only against files on the internal disk (see 4.1). Copy the binary to a scratch directory there and
  prepare the run there; results can be read by the core in place and copied back to the T7.
- The whole chain (WORK must be on the internal disk; about 10 s):
  `/usr/bin/python3 -I Validation/tools/smoke_solver.py <WORK> <evidence dir> 5`

## 4. Broken, blocked or waiting for the user

1. **F-Secure DeepGuard blocks our programs' file access** (D-023; blamed on macOS in D-012): reading and writing on
   the T7, changing or removing files in the home folder. A signing identity does not help (tried 2026-11-17 with the
   user's free Apple Development certificate). The fix is a rule per program in "F-Secure DeepGuard Configuration".
   **The app has one** (the user's, 2026-11-17; confirmed, also after a rebuild): the staged app may use the T7
   workspace. Gmsh, core tests, SU2 and the CLI have none and keep their workarounds; more rules are the user's
   decision. **P3 (session 16): the app needs no rule for the engines** (D-026): Gmsh runs in Apple's Python, SU2 from a
   temp-folder copy with its run folder there. Optional, not recommended: a rule for SU2 in place
   (`app-simulation.md` section 2). **Only the user may change DeepGuard; never edit its files, run its tools or drive its app.**
2. **Graphify: 2026-11-30 (session 18) `graphify query` read the graph without EPERM** (and the commit hook's rebuild
   ran), and `graphify update .` exited 0 twice; whether the user added a DeepGuard rule is not known. Earlier text:
   **Graphify (2026-11-18, diagnosed):** graphify's own Python (`~/.local/share/uv/tools/graphifyy/bin/python3`,
   uv's build) is refused **every** file on the T7 (EPERM), also outside Claude's command sandbox, while Apple's
   `/usr/bin/python3` reads the same files: DeepGuard's pattern for programs it does not know. **Correction
   (session 16):** "Got block" lines **are** logged, for the hook's Python
   `/Users/theodor/.local/share/uv/python/cpython-3.12.14-macos-aarch64-none/bin/python3.12` (parent: Claude Code),
   operations 1 and 2 on `graphify-out/graph.json` and `graphify-out/cache/hook_sessions/*.tmp`. A rule for graphify
   would name that Python (and probably `~/.local/share/uv/tools/graphifyy/bin/python3`). The fix is a DeepGuard rule for that Python on the workspace, like the app's (D-023): **the user's decision
   and action**. Until then sessions grep.
   Earlier: **Session 13: `graphify query` fails with EPERM reading `graphify-out/graph.json`** (Apple's `head` reads it; no
   DeepGuard block was logged), and `graphify update .` was killed (exit 137); the commit hook's rebuild still runs.
   Not chased (advisor). Earlier: graphify worked (`graphify query`; the commit hook rebuilds the graph). It does not index
   `Scripts/workflows/*.js` (grep the spec constants there). `graphify claude install` gets `EPERM` on `CLAUDE.md`.
3. **`Scripts/build-su2.sh`: rewritten (P16, 2026-12-10, a cloud session; `Documentation/reports/housekeeping-p16.md`).**
   It builds in a scratch folder in the temp folder, with the build folder inside the source root, and never
   replaces an installed `SU2_CFD` unless called with `--replace`. Run to the end on Linux only (the solver it
   built reproduces the `su2-tiny` fixture's history to the printed digits). **For the Mac:** run
   `Scripts/build-su2.sh --build-only` once (it installs nothing; network for one submodule, about 0.4 GB in the
   temp folder for some minutes), record the outcome and correct the script's STATUS lines. Replacing the
   installed solver is the user's decision.
4. **`Scripts/gmsh-run.py`: now the tracked master of the wrapper (P16).** It finds the SDK from `Scripts/` and
   from `MeshingTools/`; engines still start `MeshingTools/gmsh-run.py`, which is not versioned.
   `Scripts/setup-workspace.sh` installs the master where no wrapper is installed; `Scripts/doctor.sh` compares
   the two. Checked on Linux with a stand-in SDK only. **For the Mac:** `diff MeshingTools/gmsh-run.py
   Scripts/gmsh-run.py` (expected: the docstring's new paragraph and the lookup block), copy the master over the
   installed one, then `Scripts/cli-e2e.sh` and `Scripts/build-app.sh --no-test` run real Gmsh through it. If the
   installed copy differs in anything else, bring that into `Scripts/` first.
5. `Scripts/doctor.sh` exists since session 13 (drive, space, toolchain, built pieces, DeepGuard). Done.
6. **The linker warning `ignoring duplicate libraries`: fixed in `Source/Core/CMakeLists.txt` (P16), not yet seen
   gone.** CMake's policies CMP0156 and CMP0179 drop the repeated module libraries for linkers that do not need
   them; checked on Linux with LLD (no repeats left, 8 of 8 suites) and with GNU ld (unchanged). **For the Mac:**
   `Scripts/build-core.sh` must show no linker warning and 11 of 11, then `Scripts/cli-e2e.sh` and
   `Scripts/build-app.sh --no-test`. If the warning is still there: `housekeeping-p16.md` section 3 names the
   fallback. The same change lets a core without VTK configure without the CLI and `test_cli`.
7. Solver questions (`core-solver.md`; what each needs from the user: `housekeeping-p16.md` section 5): confirm or
   revert D-015; the `stalled` state has no definition; status judges with the caller's iteration limit, not the
   run's snapshot. Settled since: the sideslip question, by D-032's projection onto the case's wind axes
   (`CFD_METHODS.md` section 2).
8. Volmesh questions (`core-volmesh.md`; `housekeeping-p16.md` section 5): the 2 % leak tolerance calls the correct
   coarse tiny mesh leaky; drop the parser leniency SU2 lacks; a consistently mirrored mesh is called unusable.
   Settled in practice since P13: `naca0012_2d.geo` takes `wall_name` and the validation tool passes `wall`.
9. Domain + meshing questions (`core-meshing.md`; `housekeeping-p16.md` section 5): estimate calibrated at the
   recipe's box and wake; default distances are multiples of the largest extent (tracer wing box 7x the recipe's
   volume); the in-script `General.AbortOnError = 3` overrides `AEROTRACE_GMSH_KEEPGOING`; `remeshSurface = false`
   meshed poorly and the app offers it without a caution.
10. Geometry: no open questions (D-016).
11. **Reference values in "auto" mode: decided (a), D-025; implemented in the core (session 17, P5 step a).** Was: Hosts must copy `aero_domain_json`'s `reference` into
   the case before `aero_solver_prepare`; the core does not check, and a skipped copy gave CL 1.2189 instead of
   0.30 with nothing flagging it. `mesh-inputs.json` next to the mesh already holds the derived values. Options:
   (a) `aero_solver_prepare` compares them in "auto" mode and fails or notes a mismatch; (b) hosts switch to
   "manual" when copying and the core refuses "auto"; (c) document it at `aero_solver_prepare` and leave it.
12. Gmsh is not repeatable: decided (D-020). No option tried fixes it (V-2, troubleshooting); meshes are kept and
   reused, the end-to-end check allows 10 % for a fresh mesh and checks that SU2 repeats on one mesh.
13. **Fixed for STL, OBJ and PLY (session 15):** the loader watches each algorithm's executive; a test checks fd 2 stays
   empty. **Still open: glTF/GLB** write their JSON parse error through `vtkLogger` (loguru) to stderr; the fix is
   process-wide (`vtkLogger::SetStderrVerbosity(VERBOSITY_OFF)` once), so it needs a decision (`m4-closeout.md` s. 7).
14. Fixed (session 15): the job's capture is `gmsh-output.log`, Gmsh's `-log` stays `gmsh.log`; cli-e2e checks both.
16. The CLI's end-to-end CL criterion: decided. The launcher meshes with 4 Gmsh threads (D-019); a fresh mesh's CL
   may be off by 10 % and SU2 must repeat exactly on one mesh (D-020).
17. **The app on the Mac.** **Looked at by the session (session 21, at the user's request, computer use on the staged
   app; `Documentation/reports/app-meshing.md` section 10, evidence `Logs/app-look-20261201/`).** Passed: every P6
   check that used to be listed here except two below (import, Mesh with progress and "Kept a new mesh", the report and
   its histogram, the wall preview matching `Logs/build-app/viewport-mesh-wall.png`, reuse without Gmsh, Manual mode's
   second mesh, growth rate 3 refused, "Stop it and close?" and a real ⌘Q's "Stop it and quit?" with no Gmsh left), and from the older
   lists below: the project created in `Projects/` on the T7 and reopened at launch, the import's check numbers, the
   Metal view drawing on screen untouched and after a resize, orbit, scroll zoom, Fit, the four views, Wireframe,
   picking, the teal domain box, Downstream 20 (box grows, view refits) and 0 (refused, the field shows 20 again),
   Auto values "Written to the case", Manual making the three editable. **Findings ((1) and (2) fixed in `0677edd`
   and checked in the app; (3)-(6) open):** (1) number fields commit every keystroke that changes the number, three
   times each (typing "20" wrote 2 then 20, "10" wrote 1 then 10); (2) the layout of small windows: at 900 × 572 (the
   app allows 820 × 520) the Geometry section's content runs under the title bar and the toolbar labels wrap; (3) zoom keeps the
   view's centre, so the wing leaves the frame in the Simulation view; (4) six-digit read-outs, and comma-separated
   triples that the decimal comma makes ambiguous; (5) low: the quality histogram draws floating bars, not columns;
   (6) low: Advanced does not open on an accessibility press. **Left for the user (optional):** Cancel during a Mesh,
   the contents of "Gmsh's output", pan by shift-drag or right-drag, pinch,
   Defect edges on `wing_leaky.stl`, a file-unit change, Rotation Z 90, Area Frontal, two cases (Case and Placed-by
   pickers), an import from outside the workspace (the DeepGuard message), Settings and Theme; whether the session's
   look counts as theirs for marking M4 and M5 done in `ROADMAP.md`. Question still open: Side view from starboard
   (flow right to left, confirmed on screen) or from port?
   The older instructions, kept for the unchecked parts:
   **M5 slice 1 (session 17):** Simulation section (⌘ shortcut as listed in
   the sidebar): with the wing imported, the 3D view shows the wing inside a teal box; change Downstream to 20 and press
   Return: the box grows behind the wing and the view refits; type 0: refused, red message under Domain, file unchanged (does the field show the old value again?);
   Reference values in Auto show the core's length, area, moment origin and "Written to the case"; switch Area to
   Frontal: the values change and are written; Manual: the three become editable. With two cases, the Case picker.
   Expected picture: `Logs/build-app/viewport-domain.png`. M4 slice 2 (session 14), the 3D view above the check in the Geometry
   section, and since session 15 the Rotation and Translation rows (type 90 in Rotation Z: the view should refit and
   Placed size swap X and Y). Its on-screen draw path (ViewportController, the MTKView) has never run: first, does the model appear
   without touching anything, and after resizing the window? Then select a model; drag to orbit, shift-drag or right-drag to pan, scroll or pinch to zoom; Fit and
   Front/Side/Top/Isometric; Wireframe; Defect edges (`wing_leaky.stl`: red open edges); click the model to read
   "Point: x, y, z m (wind axes)"; change File units and watch the view refit; with two cases on one model, the
   "Placed by" picker. Question: Side view looks from starboard, flow right to left; keep or switch to port? What it
   should look like: `Logs/build-app/viewport-front.png`, `viewport-open-cube.png`.
   M4 slice 1 (session 13): open a project, File ▸ Import Geometry… (⇧⌘I),
   import `Validation/runs/gmsh-dev/wing.stl` (the core: meshable, 13,116 triangles, 1 × 4 × 0.12 file units) and
   `wing_leaky.stl` (not meshable, 5 open edges), set the
   case's units, scale and axes in the Geometry section and read the placed size; try a file from the T7 outside the
   workspace (expected: refused, naming DeepGuard). M3 items: Since the user's DeepGuard rule (item 1) the staged app may use the T7
   workspace; it still cannot change files in the home folder. At the user's request the session set the app's stored
   workspace (`storage.workspaceRoot`, was `/Users/theodor`) to the T7 workspace. To check: run
   `Scripts/run-app.sh`, look at Home, Projects, New Project, Settings, and create a project in `Projects/` on the T7.
   The user's failed open (session 12, about 17:40-17:50): a dialog said it could not open the app, with an error
   code, and an OK button. No crash report, nothing about it in the launcher logs (runningboardd, launchservicesd,
   Finder, Dock). Until 17:52 Finder and Spotlight knew only the T7 build, which cannot start; since then only the
   staged copy. At about 18:25 the user ran `Scripts/run-app.sh`: the staged app started (no error output, no crash
   report, the process kept running) and showed the T7 workspace "not accessible", as expected. The user then chose
   `/Users/theodor` as workspace: also refused. Checked from the shell with the staged app's `--self-test`: the unsigned
   app cannot remove files it created in the home folder or in a subfolder of it either (EPERM), only in its temp
   folder (`getconf DARWIN_USER_TEMP_DIR`). Cause: DeepGuard (D-023); signing does not lift it. DeepGuard logged no
   block from a Finder launch in 17:40-17:50, so the app's process probably never started then (inference).
18. **M5 questions (session 16, `app-simulation.md` section 9; defaults apply until answered, none blocks P5):**
   viscous physics in P7: offer laminar/RANS labelled "under-resolved near the wall" (default) or hide until boundary
   layers and P13; shortcuts ⌘M / ⌘R (default none); P15: engines inside the app bundle (would probably ride on the
   app's DeepGuard rule) or beside it. **D-026** (Gmsh in the project, SU2 in the temp folder) was decided in this
   unattended run: the user may veto it. **Session 18:** the probe's SU2 ran in the project without a DeepGuard block
   (refused on 2026-11-18). Did the user add a rule for SU2 (or graphify's Python, item 2)? D-026 stays either way.
   **Answered by the user 2026-11-30 (session 18): yes**, the self-test (`build-app.sh`, headless, the staged app)
   meshes the draft wing with real Gmsh (about 1-2 s) as step (f)'s `mesh.realGmsh`; this replaces
   `app-simulation.md` 5.6's engine-free self-test. The user's P6 answers: no ⌘M, one engine job at a time. D-027 (mesh key + reference mode) was decided by the
   session on the check D-026 named.
   **Session 22 (P8), the session's decisions, open to veto:** the self-test runs real SU2 on every `build-app.sh`
   (`run.realSU2`, about 5 s, as the user approved for Gmsh); viscous drag is labelled "not reliable" with the core's
   warning. A red `run.realSU2.clBand` alone is a fresh mesh's variation (D-020): rerun. The Run group and its charts
   have been compiled and tested headless, never drawn on screen.
   **P9 (session 23), to look at:** the Results section (sidebar) has been compiled and judged headless (pixels against
   the core's ray cast; `Logs/build-app/results-*.png`), never drawn on screen: does the view draw at once and after a
   resize; do the legend's colours match the wall; are the labels above the view readable, or does their box need
   scrolling to show every line; does Manual range take typed numbers on Return and on leaving the field; the layout
   at 820 × 572. The view's layer is sRGB now (`9c27ec4` and earlier `61c69a2`), which also applies to the Geometry
   and Simulation views: glance at their colours too. **P9 questions (`app-results.md` section
   9): answered by the user 2026-12-02 (D-028):** "Rainbow (Turbo)" is offered (not the default); the field, map and
   range are kept only while the app runs.
21. **DeepGuard and the primary workspace (D-029, 2026-12-02 19:00): waits for the user's rule.**
   - **What is blocked.** In `~/Documents/aerotrace` DeepGuard stops the staged app removing files (operation 2 on
     `.aerotrace-access`), so the app cannot use the workspace or projects in it. `Scripts/build-app.sh` gives 20/22
     with 4 skipped: `mesh.realGmsh` and `run.realSU2` fail, and the real-run results checks are skipped. graphify's
     Python is stopped too: `graphify update .` exits 137 (operation 16).
   - **The user's fix**, the same rule as the T7's (D-023) for the new folder. In "F-Secure DeepGuard Configuration":
     policy Allow; application `/private/var/folders/4x/jm8rhmgs4nv82tthz4xn3vkc0000gn/T/aerotrace-app/AeroTrace.app/`;
     path prefix `/Users/theodor/Documents/aerotrace/`; read, write, create. In the rule file's form:
     `allow prefix "/Users/theodor/Documents/aerotrace/" "/private/var/folders/4x/jm8rhmgs4nv82tthz4xn3vkc0000gn/T/aerotrace-app/AeroTrace.app/" rwc "" "" "0"`
     Sessions never edit F-Secure's files.
   - **The check afterwards.** Run `Scripts/build-app.sh`; 26/26 makes D-029 accepted. Gmsh or SU2 writing into a
     project under `/Users/` may show a further block:
     `/usr/bin/log show --last 10m --style compact --predicate 'process == "fscxfenced"' | grep "Got block"`.
   - **graphify.** The right rule is not known (operation 16 is on its own interpreter); `graphify query` works.
   - **Until then,** the user's look at the app and real runs in it use projects in the T7 copy.
20. **DeepGuard blocks `xctest` on the T7 (2026-12-02, after the Mac's crash and restart at about 17:38).** `xcodebuild
   test` of AeroTraceKit fails: "Failed to load the test bundle … file system sandbox blocked open()", and the system log
   shows F-Secure's "Got block message" for `/Applications/Xcode.app/…/Agents/xctest` (105 in five minutes). Until then
   Apple's test runner could load the bundles from the T7 (every earlier `build-app.sh`). Nothing in the project
   changed: the same bundles loaded at 17:32. `Scripts/build-app.sh --no-test` (app build and staged self-test)
   works. A run of the tests from a copy on the internal disk was refused by the session's permission check as working
   around a security control, so the fix is **the user's**: a DeepGuard rule for `xctest` on the workspace (like the
   app's, D-023), or permission to run the package tests from the internal disk. Until then `build-app.sh` stops at the
   package tests; the last passing run is 212 tests at 17:32 on the code now committed.
   **Update 18:02: the rule could not be made** (F-Secure's New Rule and Edit dialogs were greyed out after the
   restart). **The user then allowed running the package tests from a temporary copy on the internal disk, all data
   staying on the T7** ("kör testerna från internminnet … all data behåll den på T7"): 212 tests passed (79 + 61 + 72,
   28 s); the copy (sources and build products, under 1 GB) was deleted at once and the log kept in
   `Logs/build-app/kit-test.log`. Until DeepGuard accepts a rule, run the package tests so, then `Scripts/build-app.sh
   --no-test` for the app and the self-test:
   `T="$(getconf DARWIN_USER_TEMP_DIR)aerotrace-kit-test"; rm -rf "$T"; mkdir -p "$T"; rsync -a --exclude .build --exclude .swiftpm Source/App/Packages/AeroTraceKit/ "$T/AeroTraceKit/"; (cd "$T/AeroTraceKit" && xcodebuild -scheme AeroTraceKit-Package -destination 'platform=macOS,arch=arm64' -derivedDataPath "$T/dd" test > "$T/kit-test.log" 2>&1); cp "$T/kit-test.log" Logs/build-app/kit-test.log; rm -rf "$T"`
   (a script for it, or `build-app.sh` doing it when `xctest` is blocked, is a possible follow-up).
   Earlier: **decided by the user (2026-12-02 17:55): they add a DeepGuard rule** for the program DeepGuard names in its blocks,
   `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Xcode/Agents/xctest`, on the
   workspace (like the app's rule). The next session first runs `Scripts/build-app.sh` in full: the three "Test run with
   … passed" lines (212 tests) close this item; if it still fails, read the blocks with
   `/usr/bin/log show --last 10m --style compact --predicate 'process == "fscxfenced"' | grep "Got block"`.
   **Update 19:10 (D-029).** In the primary `~/Documents/aerotrace`, `xctest` is not blocked: `Scripts/build-app.sh`
   runs the package tests in place (212 pass), so the temp-copy command is not needed there. Line 3 of the user's rule
   file is an `xctest` rule for the T7 prefix, stamped 17:55. Whether it works on the T7 was not checked: the T7 is a
   mirror now.
19. **Flaky package tests (session 17):** one `build-app.sh` run failed `reopenLastFollowsTheSetting` and
   `aCaseWrittenWithAFailedManifestOffersSaveAgain` at `newProject` (then an index-out-of-range crash); the next two
   runs passed. Next time keep `Logs/build-app/kit-test.log` and capture the alert text; check free space on the
   internal disk (8.7 GB at the start) against `newProject`'s low-space threshold.
15. Where a streamline ends: no open question (D-017, accepted for now). Lines stop at the last point inside
   the volume, up to half a cell length short of the boundary (`core-results.md`, deviation 11; `aerocore.h`).

## 5. Most relevant files

- `Source/Core/include/aerocore.h` — the contract
- `Source/Core/src/model/case.hpp`, `src/model/tools.hpp`, `src/geometry/trimesh.hpp`
- `Source/Core/src/solver/` and `tests/solver/` — the module pattern
- `Source/Core/CMakeLists.txt` — modules appear automatically (`src/<module>/*.cpp`,
  `tests/<module>/*.cpp`, `src/api/api_<module>.cpp`)
- `Scripts/build-core.sh` — `--target test_<module>` for one module
- `Scripts/workflows/core-modules.workflow.js` — the module specifications (`PRE` preamble)
- `Documentation/reports/core-*.md` — what each module does and where it deviates; `core-integration.md`
- `Validation/tools/smoke_solver.py` — the chain through the C API, as a host runs it
- `Source/Core/src/results/`, `tests/results/results_test_support.hpp` (generated grids, SU2-format writer) and
  `Documentation/reports/core-results.md` (state of every item, deviations 1-15, what is not checked)

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"  # the workspace (D-034)
git status && git log --oneline -8
Scripts/doctor.sh
Scripts/build-core.sh
Scripts/cli-e2e.sh              # the whole chain through the CLI, about 13 s
Scripts/build-app.sh --no-test  # app and staged self-test; the package tests wait for item 20
git push origin develop         # after each commit (D-034; Scripts/sync-t7.sh is retired)
```

## 7. Exact next task

**All remaining work, prompt by prompt: `Documentation/PROMPT_PLAN.md`** (2026-11-18). Do the step the user's prompt
names; the plan says what each step covers and what it needs from the user first.

P14. **In progress (2026-12-09, in P13's side-session conversation, at the user's request "Do it here").**
   - **Specification:** `Documentation/reports/validation-p14.md`, registered at 13:58 (`3911192`), reviewed by two
     read-only reviewers (eleven findings, all taken) and amended at 14:15 (`47b332b`), before any run. Section 9 lists
     the changes; the main one moved the plate's trailing edge to 3 m.
   - **The user's decisions:** P14 may use the weekly window up to **97 %**; V-5 (the wing in RANS-SA on tetrahedra)
     is **in, minimal** (one Draft and one Balanced run, spec 4.6).
   - **Part A, the laminar flat plate against Blasius:** seven runs started 14:15:18 (L1/L2 group) and 14:15:39 (L3 pair),
     from the main checkout: `/usr/bin/python3 -I Validation/tools/p14_validation.py run NAME --level L --limiter
     default|none [--domain2] --cap N` for A-L1, N-L1 (cap 20,000), A-L2, N-L2, D-L2 (40,000), A-L3, N-L3 (80,000).
     Evidence: `Validation/runs/p14-2026-12-09/NAME/`; working folders `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14/`.
     When all have finished: `/usr/bin/python3 -I Validation/tools/p14_validation.py report` (main checkout) writes
     `report.json`/`report.md` to the evidence folder and `Documentation/reports/validation-p14/`; then VALIDATION.md's
     V-10, the checkpoint and the push. A run that misses its cap is rerun once with the cap doubled (spec 3.4); an L3
     rerun that cannot finish before the budget stop waits here with its command.
   - **Part A's outcome (all seven runs done 19:02; `report` run at 19:02, `Documentation/reports/validation-p14/`):**
     every run converged (3.5) and passed every self-check (sides, symmetry exact, Cf-to-CD quadrature within 4e-9).
     **Verdict ⚠️** by 3.6: L3's Cf error over 0.1-0.8 m is 0.316 % RMS and 0.411 % at most (both pass), the profile
     error 0.0023 (passes), but only 1 of 4 stations has a valid Richardson order (station 49: p 0.79, extrapolated
     +0.39 %); at stations 60, 68 and 74 the L2-L3 change is larger than the L1-L2 change. The station errors rise with
     refinement on every level (L1 0.09-0.37 %, L3 0.29-0.40 %): the solution approaches a value about 0.3 % above
     Blasius, inside the estimated finite-plate offset (+0.14 to +0.39 %, spec 3.3). **The limiter default does not cost
     accuracy on the plate** (3.7): P_K 0.48 % on L1, 0.075 % on L2, 0.011 % on L3, fading about 6.5 times per level.
     The doubled domain changes Cf by 0.015 % RMS. Total CD (reported only): 1.0032 times Blasius' integral on L3.
   - **Next, in this order** (after the weekly reset on Mon 14 Dec 19:00, or now if the user raises the cap):
     1. one independent agent recomputes Part A's numbers from the evidence (its own Blasius, Cf, stations, P_K), and
        the advisor reads the outcome adversarially. **Written on 2026-12-10 in a cloud session** (which cannot reach
        the evidence, SU2 or Gmsh): `Validation/tools/p14_recheck_a.py`, from the specification alone (the tool's
        computing code unread), with Toepfer's Blasius (f''(0) within 5e-16 of Boyd), its own VTU reader (tested on
        `Source/Core/tests/data/su2-tiny`) and its own reading of 3.5. Tests: `test_p14_recheck_a.py SCRATCH` (89 checks,
        fabricated evidence included). The advisor read it on 2026-12-14 (PR #2): sound, ready for `evidence`; its two
        notes were taken (the cap branch computes the drift from window means, as `p13_criterion` does, and the
        docstring says the branch goes by SU2's log alone). Its `derived` mode, from the tracked report.json alone, agrees on **289 of 289**
        figures (`Documentation/reports/validation-p14/recheck-derived.md`); it found only that the specification leaves
        the L1-L3 spread's normalization open (the report divides by Blasius; nothing is judged on it). **To do on the
        T7**, main checkout, after pulling: `/usr/bin/python3 -I Validation/tools/p14_recheck_a.py evidence` (minutes;
        writes `recheck.json`/`.md` beside the report; exit 0 when every figure agrees), then the advisor's adversarial
        read, then step 2 with its outcome. A disagreement is investigated in both codes before anything is changed;
     2. **V-10 is written** (8a26a48, 19:20, with the user's yes to go past the cap): it says "independent check:
        pending"; replace that line with the recomputation's outcome (and fix anything it finds), then push;
     3. Part B (spec section 4: the wing's mesh, far-field and limiter studies and V-5), then V-4, V-5, V-6 and the
        summary (spec section 5). **Its tool was written on 2026-12-10 in the same cloud session:**
        `Validation/tools/p14_wing.py` (`plan`, `status`, `all`, `mesh NAME`, `run NAME`, `report`, `selftest`), with
        its readings recorded in spec **section 10** before any wing run. The main reading: a run SU2 ended at its
        target counts as converged although the core may say "maxIterations" (it read only the history's last row,
        section 9 item 10's case, until D-036 in pull request 5; section 10's note of 2026-12-14 lists where it still
        differs); the literal 4.1 test is reported beside it. Tests: `p14_wing.py
        selftest SCRATCH` (54 checks: t quantiles, Celik et al.'s published example, the far-field fit, the studies
        and the report on fabricated evidence, SU2's own VTU files) and `test_p14_wing.py SCRATCH` (34 checks: the
        whole plan against a fake CLI: evidence and its SHA-256 records, cleanup, a failed mesh, reruns, STOP, the
        free-space guard, the lock). **The advisor reviewed it on 2026-12-14** (PR #2): the readings stand; the tool was
        fixed before any wing run (spec section 10's notes of that date and items 14-16): Gmsh pinned to 4 threads
        after `env.sh` (it would have run on 8), only the engine's own exits count as results (anything else is set
        aside and halts the batch), Ctrl-C and SIGTERM stop cleanly, `all` pauses when an inviscid default-limiter run
        reaches its cap, and each mesh's own record is checked against the plan. **The re-check of those fixes was
        done on 2026-12-15 by an independent audit** (Opus 5.5 at max effort, a cloud session; the advisor has no
        credits until 1 January 2027): spec section 10's notes of 2026-12-15, draft PR from branch
        `claude/project-thread-4q6wrl` into `develop`. The reading stands (D-036's 0.1-order limit is not taken: item
        2's note). Fixed: a SIGTERM that SU2 catches (it exits 0) is no longer recorded as a result; `solve status`
        must exit 0 with its JSON; one staged core for the whole batch (`Validation/runs/p14-wing/binaries.json`;
        `AEROTRACE_CLI_STAGE` refused); `run NAME` pauses at its own cap; every `run.json` has the residual's floor
        (`relrms_p`); the report names why the literal test differs (`classification_differs_by_cause`). Tests now:
        selftest 113 checks, `test_p14_wing.py` 104 (Python 3.13 and 3.9.25). A mesh whose wall volume is more than
        2 % off the wing's counts as failed whatever the core calls it (item 16 (f); D-037 in PR 6 makes it "poor"). **To do on the T7**, after that PR is
        merged into `develop` (the user's yes) and pulled:
        - `cd "/Volumes/Samsung T7 SSD/aerotrace"`, then
          `/usr/bin/python3 -I Validation/tools/p14_wing.py selftest "$(mktemp -d)"` and
          `/usr/bin/python3 -I Validation/tools/test_p14_wing.py "$(mktemp -d)"` (seconds; both exit 0; the second runs
          the repo's own `Scripts/env.sh` and `Scripts/aerotrace.sh` on a stub binary, never the staged CLI);
        - `unset AEROTRACE_TOOLS AEROTRACE_CLI_STAGE` (the tool refuses either). No core or SU2 build or install
          until the batch is done: the first step records the staged binaries in
          `Validation/runs/p14-wing/binaries.json`, and a later step that finds others is not started (spec section 10
          item 16 (e));
        - one run first: `/usr/bin/python3 -I Validation/tools/p14_wing.py run D1-inv`, then `... p14_wing.py status`
          and a look at `Validation/runs/p14-wing/meshes/D1/mesh.json` (`threads` 4, every `mesh_inputs_checks` true,
          `report_verdict`, `wall_relative_difference` within ±0.02),
          `Validation/runs/p14-wing/runs/D1-inv/run.json` (`snapshot_checks` all true, `su2_target_reached`,
          `relrms_p`, `binaries_before` equal to `binaries_after`) and `Validation/runs/p14-wing/binaries.json`;
        - then `... p14_wing.py run H1-inv` alone and a look at its history: the rows to the 10-order target and the
          residual's floor, not CL (section 10 item 15). If it reaches its cap without the target, it stops there
          before the rerun and prints the floor (`relrms_p` in its run.json); `run H1-inv` again makes the rerun. If it
          stalls above 10 orders, stop and ask the user: no other wing run until they decide, and the decision goes
          into section 10, dated, before the next run;
        - the rest: `nohup /usr/bin/python3 -I Validation/tools/p14_wing.py all --workers 2 >
          "$(getconf DARWIN_USER_TEMP_DIR)p14-wing-all.log" 2>&1 &` (**2 workers**: a Fine run is about 3.4 M cells
          and 5.3 GB; 5-6 hours if the runs reach their targets, about 33 hours in the review's worst case). It pauses
          (exit 1, "waits for a person") when an inviscid default-limiter run reaches its cap: look at that run's
          history, then `p14_wing.py run NAME` makes its rerun and `all` again goes on (`--no-pause-at-cap` lets every
          rerun go on). `status` any time; it resumes where it stopped. To stop it:
          `touch "$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14-wing/STOP"` (after the running steps; delete the file
          to go on), Ctrl-C on a foreground run, or `kill -TERM` on the tool's own PID. **Never kill an aerotrace, Gmsh
          or SU2 process**: a killed CLI leaves its engine running. A step that did not end with the engine's verdict
          is set aside in `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14-wing/abandoned/` (`status` lists them; the
          next attempt's record names them; `p14_wing.py clean-abandoned` deletes them). A folder under
          `Validation/runs/p14-wing/` without its `mesh.json` or `run.json` (an interrupted copy) stops that mesh's
          chain until someone looks at it;
        - `/usr/bin/python3 -I Validation/tools/p14_wing.py report` writes `wing-report.json`/`.md` to the evidence and
          to `Documentation/reports/validation-p14/`; then VALIDATION.md's V-4, V-5, V-6 and the summary (spec
          section 5), with V-5's flat-plate friction estimate from sources fetched then (4.6).
   - **What is left after P14 (the user asked for this list):**
     - P14 itself: the independent recomputation and V-10 (Part A), then Part B and V-4, V-5, V-6 and the summary;
     - P12, the user's pass through the whole app; P15 packaging (the user decides on the Apple Developer Program
       first); P16 housekeeping;
     - item 20, the user's DeepGuard rule for `xctest` on the T7 (the app's package tests wait for it);
     - a second copy of `Validation/runs` (git-ignored, so only on the T7) and emptying the Trash (902 MB of V-7's
       working folders), both the user's;
     - **draft PR 3 (2026-12-10, a cloud session; branch `claude/project-thread-06v09b`), to be checked on the T7
       before merging:** the launcher's recopy and the 2-D force reader's message (both named below) and session
       21's finding 5 (the quality histogram, not compiled). `solve run` still exits 1 on 2-D runs: reading 2-D
       forces is the user's decision. SESSION_LOG 2026-12-10 has the T7 checks and what was left alone. Once it is
       merged, drop the launcher line below and reword the 2-D one;
     - `Scripts/aerotrace.sh` recopies SU2_CFD on every call (a 28 ns mtime difference; byte-identical);
     - found by P14: the core's verdict misreads a run whose first residual is machine zero (the slit plate). Pull
       request 1 (D-035) leaves that first row out of the divergence test. Before merging: build and test it on the T7;
       run `solve status` on the probe and V-10's seven runs; add the probe's first `history.csv` rows as a fixture;
       write the outcome here, in V-10 and in D-035. V-10's wrong "maxIterations" (A-L1, N-L1) is pull request 5
       (D-036; stacked on 1, so merging 5 brings 1; its T7 checklist is in its description);
       and `solve run` exits 1 on 2-D runs because the force reader expects a 3-D breakdown (known since P13).
   - **Part B, the wing (spec section 4):** registered, not run; its tool is written (step 3 above, spec section 10).
     Then VALIDATION.md's V-4, V-5 and V-6 and the summary (spec section 5).
   - **Known:** the core's verdict says "diverged" on the slit plate (its first residual is 1e-17 because the free
     stream already satisfies the equations); the plate is judged on SU2's own history (spec fact 3). A core fix is in
     pull request 1 (D-035), not merged; see the list above.

0. **P13 done (2026-12-08, P13's side session): V-7 ✅ in `Documentation/VALIDATION.md`.** The specification is
   `Documentation/reports/validation-naca0012.md`: section 4.2 has every run's outcome, and 4.5 the error figures with
   the later additions, dated.
   - **The result**, variant (b) (D-031), against CFL3D:
     - **At 10° on L3:** CL −1.37 % and CD −1.9 counts. Extrapolated, CL is about −1.3 % and CD 4-6 counts low; the
       observed orders, 3.7 and 2.6, are above the formal 2, so the levels are not yet asymptotic.
     - **At 0° (L2):** CD −5.8 counts, all of it pressure drag.
     - **At 15°:** CL −2.7 % and CD +41 counts on L2, all of it pressure drag. On L3 (the 15° mesh study,
       2026-12-09) they are −2.1 % and +14 counts. Extrapolated, CL is about 1.6-1.7 % low and CD 2-7 counts low, so
       most of L2's excess is discretization error.
     - **Friction** is within about 1 % at 0° and 10°; at 15° it moves with the mesh (+1.5 % on L3).
     - **The seven codes:** the result lies outside their range at every angle.
   - **Not converged, so no error figures:** both 40,000-iteration 15° runs and `L2-a10-xcheck`. The 15° cap was
     raised to 60,000 before any 15° comparison (the leading session's decision); the criterion is unchanged.
   - **The review.** 40 % of the 5-hour window was left, so no review workflow ran (CLAUDE.md). The advisor reviewed
     the results; its changes are listed in the specification's section 6.
   - **The user answered these on 2026-12-08 (D-032)**: tilt in placement becomes a flow angle (specification
     first); the limiter default is the session's choice, by a study registered in advance; the 15° mesh study runs
     after it, at the chosen coefficient. Order: limiter study, 15° study, tilt conversion.
     **State at 18:00:**
     - **The workspace moved back to the T7 (D-034).** The user deleted `/Users/theodor/Documents/aerotrace` at about
       17:33. Work in `/Volumes/Samsung T7 SSD/aerotrace` on `develop` and push to `origin` (GitHub
       `tedde1000/aerotrace`, private) after each commit.
     - **The limiter study is done: K stays 0.05** (D-033; V-8; `limiter-default.md` section 9 has the outcome). G4 at
       0.05 is information only: the app's default physics shows the frame dependence (1.26 % in CL at 5°).
     - **The 15° mesh study at 0.05 is done** (`stage2.sh 0.05 15`, 2026-12-08 13:30 to 23:14). L1 and L2 ended at
       their cap, as the run rule intends (the core's verdict "maxIterations"); `collect` rebuilt their evidence after
       the deletion. **L3** (cap 120,000) ended at 23:14 with Exit Success, and its driver failed at its evidence step,
       as expected; the placeholder file kept the deleted folder from being recreated and is removed. `collect` rebuilt
       L3's evidence on 2026-12-09 at 08:24, before any L3 coefficient was read:
       - seconds 35039.1, from file times;
       - 14 of 14 copies match the temp folder;
       - the staged CLI's three hashes are unchanged.

       `study` (`9d5214a`): **all three levels pass P13's criterion at their caps**, so the rerun rule does not apply.
       CL is 1.48166, 1.50492 and 1.51409 on L1, L2 and L3, and CD 0.032671, 0.025365 and 0.022663. Both change
       monotonically, with observed orders 2.3 and 2.5. **V-7's 15° assessment is extended** (2026-12-09) in
       `VALIDATION.md`, the specification's 4.2 and 4.5, and the limiter report's section 9. Every new number comes
       from `study` or `wall`:
       - `study` gained additions only: the order-2 extrapolation and the figures against CFL3D;
       - `wall` is a new read-only subcommand, which reproduces `report.json` exactly on V-7's runs (`wallcheck`).

       **No review workflow, by the user's choice.** CLAUDE.md allows one for validation results, and its 5-hour
       condition was met at 09:45. The advisor recommended skipping it to save the weekly budget (79 %), and the user
       answered "Do what you recommend." (2026-12-09).
     - **The tilt conversion** (`tilt-as-flow-angle.md`, amended `470d6ca`). The user said "Yes, build it" after
       hearing that it buys agreement, not correctness (V-8). The two-reviewer review found 12 problems, all adopted;
       the advisor chose CL, CD and CSF on the case's wind axes for every run (section 7).
       - **Steps 1-4 are built** (the tilt build's side session, worktree `focused-elgamal-133f30`): `8a4dbd4` model
         frame and checks, `babadff` forces/history/status on the case's wind axes, `a6b9bb0` results and display
         frames, `dee15fc` the review's four fixes (specification section 14), and step 4: `Scripts/tilt-e2e.sh`
         with real SU2 on one kept mesh, 54 of 54 checks, **V-9** ✅ (evidence `Validation/runs/tilt-e2e-2026-12-09`).
         The zero-rotation regression `Scripts/cli-e2e.sh` passes 19 of 19. Step 6's `ARCHITECTURE.md` frames, the new
         `Documentation/CFD_METHODS.md` and V-9 are written.
       - **Step 5 is built** (`e92fae1`): kept-mesh walls drawn with W (per kept mesh, recomputed at each case refresh,
         never stored with the cached wall), the Rotation help and the area labels, the self-test's pitch pair on one kept
         mesh (within 1e-7; self-test 26 of 26). **The tilt conversion is complete (steps 1-6).** Open: the package tests
         (one new, compiled) wait for item 20; the user's look should include a rotated case (Rotation help, the box and
         a kept mesh's wall drawn tilted). The shared CLI is staged from this worktree's install; the main checkout's
         install predates the tilt, so run `Scripts/build-core.sh` there before `build-app.sh`.
       - Cost: steps 1-2 about 22 % of a window; step 3 about 10 %; the review workflow used 1.47 M subagent tokens
         (its share of the window unknown: the user's own work shared it); step 4 and the documents about 15 % of a
         window; step 5 in the same long conversation, weekly 78 % to 82 % (other sessions ran too).
       - **Building:** use a worktree and `Scripts/build-core.sh --tree NAME` (CLAUDE.md's recipe, tested). Since
         L3's collection (2026-12-09 08:24), an install and `Scripts/aerotrace.sh` are allowed again; both restage the
         shared CLI.
     The questions were:
     - **The frame dependence.** A body pitched through its placement, instead of by α, gets (a)'s answer: about 3 %
       less CL and 35 % less CD, at 10° and 15° (D4: one mesh, a different answer).
     - **The limiter coefficient.** With the flow along a mesh axis (0°, and (a)), the default 0.05 costs pressure
       drag: with 1.0, 0° comes within 1 count (D3). For (b) at an angle it is untested.
     - **A 15° mesh study** (L1 and L3 at 15°) before the 15° figures are relied on. L3 at 10° took about 5 hours.
   - **Evidence.** `Validation/runs/p13-naca0012-2026-12-07/` (430 MB) is git-ignored and mirrored to the T7 as data.
     Its `attempts/` holds the three diverged no-limiter runs and `diagnostics/` holds D1-D4.
   - **Temp folders.** `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p13/` holds the limiter study's `s1-*` (424 MB) and
     `s2-*` (258 MB) folders. Keep them: the study's evidence is on the T7 alone, and they are its only second copy.
     - **V-7's 25 working folders (902 MB) are in the Trash** (2026-12-09, the user: "Do what you recommend.").
       Emptying the Trash frees the space and makes the deletion permanent.
     - **What only they held:** the volume files (`flow.vtu`) of V-7's runs other than the four in the study's
       `v7-volume/`, of the diagnostics and of the probes, and the stopped L3 (a) run. None is registered evidence;
       the runs can be repeated.
     - The internal disk had 13 GB free on 2026-12-09 at 10:15.
   **Also: item 20** (the user's DeepGuard rule for `xctest` on the T7). Item 21 lapsed with D-034.
   - Then come the user's look at Results and Analysis (P12) and P14 (validation 2), in a fresh session in the T7
     copy.
   - Weekly usage was 22 % at 04:07 on 2026-12-08 (it resets 2026-12-14 at 19:00 CET).
   - **With D-034 the T7 paths are right again:** `Validation/tools/smoke_solver.py` (line 16, `~/T7/aerotrace`),
     `Scripts/build-su2.sh`, `Scripts/workflows/core-modules.workflow.js`, and `PROMPT_PLAN.md`, `ROADMAP.md` and
     `ARCHITECTURE.md`, which describe the T7 as the workspace. Xcode's own settings keep its compilation cache on the
     T7.
     The PreToolUse hook leaves `.gfy-*.tmp` files in `graphify-out/cache/hook_sessions/`.
1. Items 11, 13 and 14 of section 4 are still open (the user has not answered them; 12 is D-020). Apply answers first if they arrive
   (`Documentation/DECISIONS.md`, D-017 onward). A rerun of `Validation/tools/smoke_solver.py` must write to a NEW
   evidence directory: Gmsh gives a new mesh on every run (V-2), and the pinned fixture
   `Source/Core/tests/data/results/wing-draft/` (md5 of its VTU in `RESULTS` item 11) must stay as it is.
2. **P6 done (sessions 18-20; `Documentation/reports/app-meshing.md`, section 9 lists every step, commit and decision).**
   (a) specification, D-027, probe record (`672c724`); (b) mesh model (`41a70ae`); (c) engine runner and `job.json`
   (`6a5c335`); (d1) meshing flow (`c8fb604`, review fixes `669e525`); (d2) bridge and app model (`c5ebed2`,
   `7ee186c`); (e) the Mesh group UI (`aefc6e0`, `0e7b1ef`); (f) self-test with real Gmsh (`fa5e818`, `a5af039`); review fixes
   (`0d63321`).
   **P7 in progress (session 22).** Specification and review: `Documentation/reports/app-flow-solver.md` (sections
   1-8; section 9 lists what is built: (a) spec, (b) model `ca98492`, (c) bridge and app model `02b7526`).
   **P7 done (headless).** The user's look at the three groups is optional.
   **P8 done headless (session 22)**, `Documentation/reports/app-solving.md` section 10: model (`d1f1ed2`), `CaseSolver`
   and the move (`abaa804`), the Run action and one engine slot (`7ef4ba0`), the Run and Runs groups (`b7a2597`), the
   self-test with real SU2 (`a3b6eef`), SU2 orphans (`f1395b3`), the review's five fixes (`8a233b3`) and the advisor's
   fix (`c092ac9`). 197 package tests,
   self-test 20/20 (`run.realSU2`: converged in 38 iterations, CL within D-020's band; a real cancel answered in 0.1 s).
   **P9 done headless (session 23)**, `Documentation/reports/app-results.md` (section 11): specification `12214e3`
   (reviewed `954ac53`), model `161d906`, bridge and app model `41a96d7`, field pipeline and self-test `61c69a2`, the real
   run's results `3684e2e`, the Results section `1d7c848`. 204 package tests, self-test 24/24.
   **P11 done headless (session 23's fork)**, `app-results.md` section 13 (13.7 lists every step): (a) `fc06af2`, (b)
   `e72f8c7`, (c) `762c5cf`, (d)-(e) `fc3285e`. The Analysis section shows a run's coefficients (SU2's with their
   pressure, friction and momentum parts beside the core's own integration and the difference), forces, reference
   values, notes and the saved history; `results.realAnalysis` checks it against `forces.json` and the core, and a fresh
   model reopening the project. **M6 is built headless (P9-P11); it is marked done in `ROADMAP.md` only after the user's
   look.** A review workflow at the end of M6 is allowed by CLAUDE.md: the user's choice (weekly usage 80 %).
   **Next:** the user's decision on item 20 (DeepGuard and `xctest`), the user's look at Results and Analysis (below),
   then P12 (the user's whole-workflow run, PROMPT_PLAN) or P13 (validation).
   **P10 done headless (session 23)**, `app-results.md` section 12 (12.8 lists every step): (a) `ac99164`, (b) `2d59e10`
   and `1b16122` (slices), (c) `1d63cae` (the probe), (d) `df1752c` (streamlines); `results.realVolume` judges the
   real run's slice, probe and streamlines against the core. Not built: the optional typed seed line.
   **Next:** the user's look at the Results section (below), then **P11** (M6 slice 3: forces with the
   pressure/friction split beside the core's own integration, convergence plots of saved runs; view settings stay in
   memory, D-028) in a fresh session: its detailed section in `app-results.md` first, reviewed by the advisor.
   **What to look at (P9 and P10):** `Scripts/run-app.sh`, a project with a run (or import
   `Validation/runs/gmsh-dev/wing.stl`, α 5°, Run), Results in the sidebar: the labels; Colour by (Pressure
   coefficient, Velocity magnitude, Q-criterion: the wall then turns grey and the legend names it); Colours (Viridis,
   Grey, Rainbow (Turbo)); Range (Manual −1 and 1, ± largest, Automatic); Slice: normal to Y, slider and a typed 0,
   then normal to X at 1.5 (the wake); Streamlines on, Direction Forward; click the slice and the wall (the probe table
   and the yellow marker), type a probe point 100, 0, 0 (outside); orbit, Fit, Top, Side. Then **Analysis** in the
   sidebar: the run picker; the labels; the coefficients table (SU2's total and its pressure, friction and momentum
   parts, the core's integration, the difference; CD marked "not reliable"); the disclosure with CFx-CFz; forces in N
   with L/D; the reference values and notes; the convergence charts; pick the cancelled run ("Cancelled after …").
   Never drawn on screen so far.
   **Earlier next (P10):** step (c), the point probe (12.2 item 5, 12.4, 12.5): `ProbeResult` parsed from the real outputs of
   12.1 fact 3 (inside, inside the body, beyond the domain), `ResultsVolume.probe`, the click path in wind axes (rays at
   the wall's and the slice's `raycaster`, the nearer hit; not the Geometry view's `pick`), the typed point, the table
   and the marker; the self-test drives the click path at pixels of the real slice and compares the shown value with
   the slice oracle (1e-3 of the range). Then (d) streamlines (`FieldGeometry` already carries `.line`; the core's
   default seeds with a direction; render alone for its check), then (e) documents and the advisor's check before
   calling P10 done. Read `app-results.md` section 12 and the code it names (`AppResults.swift`, `ResultsCheck.swift`,
   `ViewportView.swift`'s `updateResults`, `CoreBridge.swift`'s `CoreResults`) through `graphify query` first.
   **Next (P9):** the user's look at the Results section (`Scripts/run-app.sh`; a project with a run, or import
   `Validation/runs/gmsh-dev/wing.stl`, set α 5° and Run first): Results in the sidebar; the newest run opens coloured
   by the pressure coefficient; read the labels above the view; change Field (Velocity magnitude), Colours (Viridis,
   Grey), Range (Manual: type −1 and 1, then "± largest", then Automatic), Shading; orbit, Fit, Top. Then **P10** (M6
   slice 2: slices, streamlines, point probe; `app-results.md` section 7) in a fresh session: its detailed section
   first, reviewed by the advisor.
   **Earlier next:** the user's look at the Run group (`Scripts/run-app.sh`, a project with the wing): set α 5°, Run, watch the
   charts and SU2's output, Cancel a second run, read the Runs list and its labels, quit during a run ("SU2 is
   solving…"). **P9 in progress (session 23):** specification `Documentation/reports/app-results.md` (reviewed;
   section 6 lists build steps (b)-(g), section 11 what is built). Was: then **P9** (M6 specification and slice 1: results in the 3D view) in a fresh session; the CLAUDE.md
   rules apply (max effort for the specification, the advisor, a review at the end). The real core's outputs used for fixtures are quoted in the specification's section 2 (rerun with
   `Scripts/aerotrace.sh case derived|validate CASE`). P7's number fields use `CaseNumberField`; the switch to Manual
   calls `FieldEdits.shared.writeAll()` first. Findings 3-6 of session 21 and the Geometry status line at 820 × 572
   stay open; none blocks P7.
   P5 done (session 17, `app-domain.md`).
   P3 done (session 16, `app-simulation.md`, D-026; P4 not needed).
   M4 is marked done in `ROADMAP.md` only after the user's look finds nothing left.
   P2 done (session 15, `m4-closeout.md`).
   **M3 (session 12): built and tested headless; waits for the user at the Mac.** Read
   `Documentation/reports/app-shell.md` (probe, specification, report) and D-021, D-022, D-023 (the app has a DeepGuard
   rule; confirmed). Check with
   `Scripts/build-app.sh` (89 package tests, app build, staged self-test 13/13). Open the app only with
   `Scripts/run-app.sh` (the build on the T7 cannot start). Apply the findings of the session-12 review agent if
   they are listed in `app-shell.md` and not yet fixed. Then **M4** (viewport and geometry import): the core bridge
   grows (`aero_geometry_*`, render meshes); write its specification first, like M3's.
   3. Parked from the stage A review (`core-results.md`, "Review"): warn when a closed wall component has near-zero
   enclosed volume; wall points in no cell get a zero normal silently. Not yet checked: the probe and the tracer on
   prism, pyramid and hexahedron cells, and any viscous SU2 run.
4. Optional, if usage allows: one read-only review agent on stage B (`volume_extracts.cpp`, `streamlines.cpp`,
   the vorticity part of `fields.cpp`); stage A's review found real bugs.

## 8. Decisions and lessons that must not be lost

- `Documentation/DECISIONS.md` is binding: Swift/SwiftUI + Metal; C++ core behind the C API;
  Gmsh and SU2 as child processes; VTK headless; T7 first; surface patches along sharp edges
  are produced by the core; draft results are labelled indicative.
- CMake uses Unix Makefiles (DeepGuard blocks Ninja on the T7, D-023).
- Before blaming macOS for an EPERM, read the system log: `log show --last 1h --style compact --predicate
  'process == "fscxfenced"' | grep "Got block"` lists each DeepGuard block (D-023).
- SU2 8.6.0 builds only with the build directory inside the source root.
- Subagents are refused permission to run downloaded binaries and external build scripts;
  the lead session has to run Gmsh and SU2.
- The app on the T7 (session 12): listing a folder works and `isReadableFile` says yes, but opening the user's files
  fails; `.DS_Store` can be readable; creating a file works, removing it does not (DeepGuard's rules, D-023). Xcode registers each build
  with LaunchServices (the T7 copy cannot start); pass DerivedData by its real path, not through `~/T7`.
- Foundation's `URL.resolvingSymlinksInPath()` maps `/private/var/…` to `/var/…`: compare temp paths by their last
  component or `realpath`, not with it (session 18).
- A signal ignored with `trap '' TERM` stays ignored across `exec`, so `sh -c "trap '' TERM; exec sleep 30"` is a
  one-process engine that needs SIGKILL (the runner's grace test).
- Gmsh through `gmsh-run.py` writes its stdout capture (`gmsh-output.log`) while it runs; its own `-log` file
  (`gmsh.log`) arrives in 4 KB blocks. Parse the capture for progress (session 18).
- `gmsh-run.py -version` prints the Gmsh version (`4.15.2`).
- `/usr/bin/python3` **execs** the real Python (Xcode's `Python.app`): the PID `Process` returns becomes Gmsh's process,
  with no children, and SIGTERM to it stops Gmsh (checked 20:58, session 18). Its executable path is not
  `/usr/bin/python3`, so `job.json` names the process by PID + start time.
- Never fake results; lift from draft meshes is indicative (±5 % from meshing alone, V-2), drag is not usable (V-1).
- In "auto" reference mode the host copies `aero_domain_json`'s reference into the case before
  `aero_solver_prepare` (`aerocore.h`); since session 17 the core refuses a mismatch against `mesh-inputs.json` (D-025).
- The mesh job's capture log is `gmsh-output.log`; Gmsh's own log is `gmsh.log` (item 14).
- The app writes the core's derived reference values into auto-mode cases on every refresh that finds them missing
  (`AppModel.writeAutoReferenceValues`, only onto the bytes the domain came from); opening an old project may write.
- Offscreen pixel checks of thin lines: MSAA lightens the colour; test the hue, not the exact bytes (session 17).
- DeepGuard judges each child process by its own executable (P3): the app's rule does not cover SU2; Apple's Python
  may read and write on the T7; a log the app opens and hands to a child is written. `aero_solver_prepare` links
  `mesh.su2` to `mesh_path` (relative `MESH_FILENAME`): for SU2 in the temp folder replace the link by a copy, but keep
  `mesh_path` = the kept mesh (D-025). In zsh, `log` is a builtin: call `/usr/bin/log show`.
- `AeroTrace --probe-engines WORKSPACE PARENT` (staged app) reruns the engine probe in about 15 s; evidence in
  `Logs/engine-probe/`, probe projects in `Temporary/engine-probe/` (git-ignored, about 55 MB).
- Gmsh 4.15.2 does not repeat a mesh between runs, also single-threaded, and no option fixes it (V-2 troubleshooting);
  SU2 8.6.0 serial repeats a run exactly. Keep meshes (D-020).
- SU2's `.vtu` values are non-dimensional (`INC_NONDIM= INITIAL_VALUES`): `Pressure` = Cp/2 (gauge over
  rho_inf V_inf^2), `Velocity` = V/V_inf, `Density` = 1 (V-3). One third of each triangle's area vector per corner,
  times the nodal Cp, reproduces SU2's force totals exactly.
- SU2 facts verified in its source (session 6): `relrms[...]` is measured from the running maximum
  (`COutput.cpp` 1918–1922); the two `Time(sec)` history columns are the time per iteration and its
  running average, not elapsed time (`COutput.cpp` 2198/2200); incompressible runs take AOA and
  sideslip from `INC_VELOCITY_INIT` (`CConfig.cpp` ~3905–3931); vorticity and Q-criterion exist only
  for viscous runs (`CFlowOutput.cpp` 1626).
- Option lists extracted from `config_template.cfg` must accept `NAME = value` as well as `NAME= value`.
- `results` stage B: `vtkStreamTracer` ends lines at the last point inside (D-017); its `SeedIds` is cell data in
  the caller's seed order. doctest's `Approx(v).epsilon(e)` is relative to 1 + |v|: use explicit bounds for small
  values.
- `results` (session 11): VTK 9.7's XML reader reports parse errors on its internal parser (only
  `SetParserErrorObserver` catches them) and pipeline failures on the executive; with all three watched nothing
  reaches stderr. SU2's wall dual face per node is vertex - edge midpoint - cell centroid - edge midpoint (one third
  of a triangle). Glue tests compile the glue source into the test (`tests/results/test_api.cpp`).
- VTK facts verified in session 9 (`tests/geometry/test_load.cpp`): `vtkSTLReader`'s default merging drops
  triangles whose merged corners coincide (the core turns it off and welds itself); STL, OBJ and PLY coordinates
  arrive as float32; `vtkGLTFReader` applies node transforms for .gltf and .glb; reader errors go to an observer
  (executive errors do not yet, item 13).
- SU2 8.6.0 writes its result files and "Exit Success" after SIGTERM: the core's status of such a run is
  `maxIterations` with `finished: true`, so `finished` cannot tell a run that ended by itself from one stopped (session 22).
- `aero_case_validate_json` fails (`INVALID_CASE`, "expected an integer") on a fractional integer key instead of listing
  an issue (session 22).
- Viscous SU2 runs work: laminar and RANS-SA on the draft wing, 5 iterations each through `aerotrace solve run`
  (session 22); none has been converged or validated yet (P13).
- A run folder reads (status, forces, results) without `mesh.su2` and with `run-inputs.json` naming a dead mesh path; the
  core reads `run-inputs.json` only when re-preparing a run folder (session 22).
- A staged copy's modification date keeps less precision than the source's: compare within a second (session 22).
