# M5 slice 4 — run, monitor and cancel a simulation (PROMPT_PLAN step P8)

_Written 2026-12-02 (session 22, after P7) before any P8 code. Refines `app-simulation.md` sections 3 and 7
(advisor-reviewed in session 16). Reviewed by the advisor: section 9. Progress: section 10._

## 1. Inputs and scope

- The prompt (P8): run, monitor and cancel a simulation from the app (residual and coefficient plots, log, unconverged
  runs labelled), per `app-simulation.md`; end with a real run of the wing. The user: "start with P8 now", in this
  session; CLAUDE.md: max effort (P8 runs SU2 and moves run folders), the advisor before code and before done, a review
  workflow at the end of the process code if usage allows.
- Binding: D-014 (labels), D-018/D-021/D-023/D-026 (SU2 from a temp-folder copy, run folder in the temp folder, the app
  moves it into the project), D-020/D-022/D-027 (kept meshes, reused), D-025 (auto reference values checked at
  preparation), the P6 decisions (one engine job at a time, no shortcuts), "show only what the core returns".
- Not in P8: results in the 3D view (M6: P9-P11), deleting runs, queues and polars, parallel SU2, boundary layers.

## 2. Facts checked against the real core (session 22, the CLI's SU2 runs of `Scripts/cli-e2e.sh`)

1. `aero_solver_status_json(case, run)`: `{"state","iterations","residualDrop","coefficients":{"cl","cd","csf","cmx",
   "cmy","cmz","liftToDrag"},"coefficientChange":{"cl","cd","window","judged"},"finished","message"}`. The converged
   wing: state `converged`, 37 iterations, drop 4.17, CL 0.3162, and a full sentence in `message`.
2. **A run stopped by SIGTERM is `maxIterations` to the core** ("The result is NOT converged: SU2 stopped after 7 of
   1000 iterations … Treat the coefficients as indicative only."): the core cannot know it was cancelled, so the app
   records the cancel itself (section 3.4) and shows both.
3. `aero_solver_history_json(run, from)`: `{"rows","from","columns","series"}`; the series include `iteration`,
   `rmsPressure`, `rmsVelocityX/Y/Z` (SU2's log10 values, e.g. −7.86), `relRmsPressure` (the drop from the running
   maximum that the verdict uses, D-015), `cl`, `cd`, `cmy`, `averageIterationTime` (SU2's own running average, s).
4. `aero_solver_forces_json(case, run)`: `coefficients` (total, pressure, friction, momentum for cl, cd, csf, cmx, cmy,
   cmz, cfx, cfy, cfz), `forces` (lift, drag, side, N), `liftToDrag`, `reference`, `source`, `notes`. The notes carry
   the core's own labels ("Inviscid (Euler) flow has no viscous stresses … Pressure drag on coarse meshes is unreliable
   and can even have the wrong sign."). Passed a case other than the run's snapshot, it adds a note and uses the run's
   own values: the app passes the run's `case.snapshot.json`.
5. **A run folder without `mesh.su2` still reads**: status, forces and `aerotrace results info` (18,951 points, 91,065
   cells) on a copy of the converged run with its `mesh.su2` removed **and its `run-inputs.json` naming a dead mesh
   path**. The core reads `run-inputs.json` only when a run folder is prepared again (`mesh_was_copied_before`,
   `solver/run.cpp`), which the app never does (a new run ID each time). `app-simulation.md` section 10's open risk is
   closed: the moved run keeps no mesh copy.
6. Tools JSON: `{"gmsh":[…],"su2":"/path/SU2_CFD","threads":4}`. The run folder of a prepared run holds `config.cfg`,
   `case.snapshot.json`, `run-inputs.json` and `mesh.su2` (a symbolic link to `mesh_path`); SU2 writes `history.csv`,
   `forces_breakdown.dat`, `flow.vtu`, `surface_flow.vtu`, `restart_flow.dat`; the job's log is `solver.log`, whose
   banner names the version ("Release 8.6.0").
7. The CLI's D-014 labels (`cli/pipelines.cpp`): `indicative` = mesh preset `draft`; `dragReliable` = neither inviscid
   nor draft. Since P7 viscous physics can be chosen and the core warns that friction and viscous drag are unreliable
   without prism layers (`boundary_layer_unresolved`), so drag is "not reliable" for viscous runs too until boundary
   layers exist.
8. **Viscous SU2 runs work** (the first here, after the review): laminar and RANS-SA on the draft wing, 5 iterations
   through `aerotrace solve run`: SU2 accepted both configurations (1.0 s and 1.2 s), state `maxIterations` as expected,
   friction parts present (CD friction 1.9e-5 and 2.1e-5), no forces notes, the CLI's labels `dragReliable: false`.
   Run may offer P7's viscous models (item 18's default stands).

## 3. What P8 builds

### 3.1 The Run action (one case, one engine job)

Run is one action with two stages, holding the app's single engine slot (P6 decision) from start to end:
1. **Mesh stage**: P6's `CaseMesher` on the case's stored bytes: the kept mesh for the current inputs is reused (no
   Gmsh), or Gmsh meshes and it is kept. A failure or a cancel ends the Run there.
2. **Solve stage**: `CaseSolver` (3.3) with that kept mesh and the same case bytes.

Before it starts (the view first calls `FieldEdits.shared.writeAll()`): queued edits finish; a case written but not read
in is read in (as Mesh does); the Run button's blocker (Mesh's reasons, plus: SU2 not found in the workspace, any core
error in the case) must be nil. **Between the stages**, once the kept mesh's size is known, the run is refused with the
numbers when the internal disk has less than 3 × the mesh's size plus the low-space margin, or the project's disk less
than 2 × the mesh's size plus the margin (`StorageMonitor.preflight`).

**The slot (review).** A Run holds `runJob` from start to end. Its mesh stage also sets `meshingJob`, marked as part of
the run, so every reader of `meshingJob` sees Gmsh exactly as for Mesh: `refreshOrphans` (the run's own Gmsh is never
"left by an earlier session"), `isMeshing`, `meshBlocker`, `stopMeshingAndWait`, and the questions and stops in
`Actions.swift`, `AeroTraceApp.swift` and `AppModel.swift` (close, open, new, quit, remove case). Mesh's blocker also
names a running Run, and Run's names a running Mesh. Cancel and stop-and-wait end the whole Run (either stage).
While a Run holds the slot, Mesh is disabled and the Mesh group of that case is read-only during its mesh stage, as
during Mesh. Flow, Fluid and Solver stay editable: the
run uses the bytes it started with, recorded in its `case.snapshot.json`.

### 3.2 SU2 for the app (`SolverTools`, AeroServices)

The staged copy: `<DARWIN_USER_TEMP_DIR>aerotrace-app-engines/su2/SU2_CFD`, copied from the workspace's
`Solvers/su2/bin/SU2_CFD` when missing or when size or modification date differ (copy to a hidden name, mode 755,
rename). Missing source: Run is disabled with "SU2 not found at <path>". The version is read from the first run's
`solver.log` banner ("Release 8.6.0"), not by an extra start. Tools JSON: Gmsh's (P6) plus `"su2"`.

### 3.3 One solve (`CaseSolver`, AeroServices, tested hostless like `CaseMesher`)

`run(update:)` once; `cancel()` from any thread at any time.
1. Run ID `run-<UTC yyyyMMddTHHmmssZ>-<4 hex>`; run folder `<temp>/aerotrace-app-engines/runs/<run-id>/` (must not exist).
2. `aero_solver_prepare(case, <kept mesh>/mesh.su2, run folder, tools)` (D-025 checks the kept `mesh-inputs.json`);
   the spec's working folder must be the run folder.
3. Replace the run folder's `mesh.su2` symbolic link (it must point at the kept mesh) by a copy of the mesh, then
   compare sizes (probe C, D-026: SU2 in the temp folder may not read the T7).
4. Write `run.json` (3.4) with outcome `running`, then start SU2 under the lock `cancel` takes (a cancel is never lost)
   and write `job.json` (PID and start time, project and case, as Gmsh's). If it cannot be written, SU2 is stopped and
   the run fails (review, section 10: without it a crash would leave SU2 unseen and its folder movable under it).
5. Every 0.5 s while SU2 runs: new history rows (`from` = rows read so far), the core's status on the run's
   `case.snapshot.json`, the log tail (`solver.log`, last 200 lines, `LogLines`). Numbers only from these calls.
6. At the end (exit, signal or cancel): read the rest, remove `job.json`, write the core's final `status.json` and
   `forces.json` (verbatim) and the core's validation of the run's snapshot as `validation.json` (for the viscous
   label) into the run folder; a call that fails is a note, not a stop.
7. **Move into the project**: copy every file except `mesh.su2` into `cases/<case>/runs/.incoming-<run-id>/`, compare
   each file's size with the source, write the final `run.json` there, rename to `runs/<run-id>/`, then remove the temp
   folder. If any of it fails, the temp folder stays whole (it holds the only copy) and the result says where; the
   orphan step (3.6) offers the move again.
8. Cancel before SU2 starts, or any failure before it starts (prepare, the link, staging, `run.json`): nothing starts,
   the temp folder is removed, no run is kept. Cancel while it runs: SIGTERM, then SIGKILL after the **solver's grace**,
   then steps 6-7 with outcome `cancelled`. Once the move (step 7) has begun, cancel is too late. The grace is
   `CaseSolver`'s parameter, **30 s** by default, not Gmsh's 5 s: SU2 writes its result files after SIGTERM (the stopped
   CLI run has `flow.vtu` and `restart_flow.dat` after 7 iterations with output every 250), and a SIGKILL during that
   would move truncated files as a cancelled run. The self-test's real cancel measures SIGTERM to exit.
9. SU2's exit code ≠ 0 or a signal the app did not send: outcome `failed`, still moved (its log explains), message
   "SU2 ended with exit code N" plus the log's last error line if any.

### 3.4 `run.json` and the labels (AeroModel)

`run.json` (schema 1): run ID, case ID and name, project folder, kept mesh ID, engine ("SU2", version or null, the staged
path), **the owning app's PID and process start time** (section 3.6), started and ended (UTC), exit (code, signalled,
cancelled), outcome (`running`, `finished`, `cancelled`,
`failed`, `interrupted`), the snapshot's SHA-256, its mesh preset and physics. The core's verdict and forces are in
`status.json` and `forces.json` beside it, never copied into `run.json`.

Labels shown with every result (D-014, as the CLI's, section 2 fact 7):
- the outcome: cancelled ("Cancelled after N iterations"), failed (the reason), interrupted;
- convergence: the core's status `message`, verbatim (it says "NOT converged … indicative only" when it is not);
- "Draft mesh: indicative" when the snapshot's preset is `draft`;
- "Drag not reliable" when the physics is inviscid, the preset draft, or the physics viscous without prism layers,
  each with its reason: the core's forces notes (inviscid) or the core's `boundary_layer_unresolved` warning (viscous).

### 3.5 Monitor and results (the window)

Under the Solver group, a **Run** group: Run (or Cancel while it runs), the stage ("Meshing (reused the kept mesh …)",
"Solving"), iteration of the limit, the residual drop of the target, elapsed time, and "at most N more, if it runs to
the limit, at SU2's current pace": (limit − iteration) × `averageIterationTime`, shown once SU2 has written a row (no
estimate before it; the meshing estimate's per-iteration time is not used). Two Swift Charts: residuals (`rmsPressure`, `rmsVelocityX/Y/Z` as
SU2 writes them, log10, against iteration) and coefficients (CL, CD, CMy, each its own small chart). At most 2,000
points per series are drawn (every k-th row; all rows are kept). "SU2's output" disclosure with the log tail. After
the end: outcome, the core's message, CL, CD, CMy and L/D with the labels, and the run's folder (Show in Finder).

**Runs** group: the case's runs from `runs/*/run.json` (newest first): date, outcome, the core's state, CL and CD from
`forces.json`, the labels; a folder without a readable `run.json` is listed as "not a run of this app" with its name.

### 3.6 SU2 left by an earlier session (`job.json`, as Gmsh's in P6)

Whenever a project is open, on every refresh (so at launch once the last project reopens), `<temp>/aerotrace-app-engines/runs/*/`, skipping the run IDs this process holds: a live
`job.json` is SU2 still running (Stop: SIGTERM, SIGKILL after the solver's grace, while the PID has its recorded start
time); a folder is an interrupted run only when **no SU2 runs in it and its owner** (`run.json`'s app PID and start
time) **is not alive either**, so the app's own run between its steps (no `job.json` yet or any more) is never one
(review). A run this app ended but could not move is offered at once (its owner is this app; the run in progress is
held out). Runs of the open project are shown in its case's Run group with "Move into the project" (step 7; an
interrupted one is always recorded `interrupted`: the core's `finished` is true for a run stopped by SIGTERM too, so it
cannot tell whether SU2 ended by itself, and the core's verdict beside it says how far SU2 got); runs of other projects
go to the log only. Move refuses an interrupted folder whose `solver.log` changed in the last 30 s. While SU2 of an
earlier session runs, the folders are looked at every second, so Run follows when it ends. Nothing is deleted
silently.

### 3.7 Quit, close, open, remove

The questions of P6 name SU2 as well: "SU2 is solving <case>. Stop it and quit?" ("SU2 is stopped; the run is kept in
the project as cancelled, with what SU2 had written."). Stop and wait covers both engines, including the move. Remove
Case first stops SU2 of an earlier session in the case and moves its left runs into it, so they go to the Trash with
it; one that cannot be stopped or moved keeps the case.

## 4. Model and services (tested hostless)

- AeroModel: `SolverHistory` (incremental rows; the residual and coefficient series), `SolverStatus`, `SolverForces`,
  `RunRecord` (`run.json`), `RunID`, `RunLabels`; all parsed from the real outputs of section 2.
- AeroServices: `SolverCore` protocol (prepare, history, status, forces; `CoreAccess` refines it), `SolverTools`
  (staging), `CaseSolver`, `RunMover`.
- AeroApp: the run job (`RunJob`: stage, meshing status, solving status, cancelling), `runCase`, `cancelRun`,
  `stopEnginesAndWait`, runs per case, SU2 orphans.

## 5. Tests

- Model: parse each real output (status converged and stopped, history from a row, forces with notes); `run.json`
  round trip; the labels for inviscid draft, viscous balanced, cancelled, failed.
- `CaseSolver` with the real `ProcessEngineRunner` and `/bin/sh` jobs (as `CaseMesher`'s tests): a fake core whose job
  appends history rows and whose status and history read them; success moves the run with `run.json`, `status.json`,
  `forces.json` and no `mesh.su2`, and removes the temp folder; the job finds `mesh.su2` a copy, not a link; `job.json`
  exists while it runs and is gone after; cancel before the start (nothing kept, no temp folder), cancel while it runs
  (moved as cancelled); a failing exit (moved as failed); a move that cannot write keeps the temp folder whole; staging
  copies when missing and again when the size differs.
- App model with fakes: Run reuses a kept mesh then solves; one slot (Mesh refused while Run runs and the reverse);
  stop-and-wait before close; runs listed from `run.json`; an orphan found and moved.
- **Self-test, the real thing** (as `mesh.realGmsh`, the P8 prompt's "end with a real run of the wing"; read
  `RealMeshCheck.swift` first: it switches to manual mode and removes its project): in the self-test's T7 project, α 5°
  through `changeCaseSettings`, Run. Hard checks (review: CL alone would make `build-app.sh` flaky, a fresh draft mesh
  once gave 0.2676): the kept mesh reused, SU2 converged, the forces' CL equal to the status' CL, the run in the
  project with `run.json`, `status.json`, `forces.json`, `validation.json` and without `mesh.su2`, the temp folder gone.
  D-020's band (CL within 10 % of 0.2975) is its own check line. Then a run with residual reduction 14 cancelled after
  three history rows: moved as cancelled, no SU2 left, SIGTERM to exit measured. About 10 s.

## 6. Build steps, one commit each

- (a) This specification and the advisor's review.
- (b) Model: history, status, forces, `run.json`, labels.
- (c) Services: `SolverCore`, `SolverTools`, `CaseSolver` with the move.
- (d) Bridge and app model: the Run action, one slot, stop and wait, runs per case.
- (e) Window: the Run and Runs groups with the charts; the quit and close questions.
- (f) Self-test: the real run and the real cancel.
- (g) SU2 left by an earlier session.
- (h) One read-only review workflow on (c), (d), (g), the fixes, docs. Required (CLAUDE.md: process code gets a review
  at the end of its step): with less than half the 5-hour window left it runs first after the reset, and P8 is not done
  before it.

## 7. Not in P8

Results in the 3D view (M6), deleting runs, run queues and polars, parallel SU2, boundary layers, a Run shortcut.

## 8. Questions for the user

None blocks P8. Item 18 (viscous physics offered) stands; P8 labels viscous drag "not reliable" with the core's warning.

## 9. Review (advisor, session 22)

The spec is a sound plan; six gaps, closed: (1) fact 5 rested on a live mesh path: repeated with the path dead, and
the core's only reader of `run-inputs.json` found (re-preparing); (2) the orphan rule would have called the app's own
run interrupted between its steps: `run.json` records the owner's PID and start time (3.4, 3.6); (3) Gmsh's 5 s grace
could truncate SU2's result files: the solver's own grace, 30 s, measured in the real cancel (3.3); (4) every reader of
`meshingJob` was blind to a Run driving `CaseMesher`: the mesh stage sets `meshingJob` too (3.1); (5) no viscous SU2 run
had ever been made: laminar and RANS-SA run (fact 8); (6) the 10 % CL band would make the build flaky: hard invariants,
the band its own line (5). Folded in: the free-space check between the stages, no run kept for a failure before the
start, cancel too late once the move begins, `validation.json` for the viscous label, the remaining time "at most, if it
runs to the limit". (h) is required. No separate review workflow for this specification.

## 10. Progress

- (a) Specification `6363a93`; the advisor's review and the checks it asked for `5b5aa09` (session 22).
- (b) Model: `AeroModel/SolverRun.swift` (`SolverHistory` read in parts, `SolverStatus`, `SolverForces`, `CoreIssue`,
  `RunID`, `RunRecord` with the owner and the SU2 version from the log banner, `RunLabels`) and `SolverRunTests.swift`,
  5 tests on the real outputs of section 2 (one fix: `ended` rounded as stored). 176 package tests, self-test 18/18.
- (c) Services: `AeroServices/CaseSolver.swift`: `SolverCore`, `SolverTools` (staging when missing or when size or date
  differ; the date compared within a second, as the copy keeps less precision), `CaseSolver` (prepare, the link replaced
  by a copy, `run.json` with the owner, start under the cancel lock, `job.json`, polling, the core's three files, the
  outcome, the move), `RunMover`. `CaseSolverTests.swift`, 8 tests with real `/bin/sh` jobs: moved with the core's files
  and no `mesh.su2`; cancel while running (answered SIGTERM, moved as cancelled); SIGKILL after the grace; cancel before
  the start; a failing SU2 moved as failed with its log; failures before the start keep nothing; a move that cannot
  write keeps the temp folder whole and can be done later; staging. 184 package tests, self-test 18/18.
- (d) Bridge and app model: `CoreAccess` refines `SolverCore` (`CoreBridge`: the kept mesh as `mesh_path`,
  `aero_solver_history_json`); `AppSolving.swift` (`SolvingSetup` with SU2's 30 s grace, `RunJob`, `RunEntry`,
  `runCase`: stage 1 through `CaseMesher` with `meshingJob.forRun`, the free-space check between the stages, SU2 staged,
  stage 2 through `CaseSolver`; `cancelRun`, `runBlocker`, `isRunning`, `engineJobRunning`); Mesh's blocker names a
  running Run; `stopMeshingAndWait` ends a Run too; close and Remove Case stop it; `CaseSummary.runEntries` read in every
  refresh. `RunModelTests.swift`, 3 tests (reuse then solve, the one slot until stopped, no SU2). 187 package tests,
  self-test 18/18.
- (e) Window: `AeroTrace/UI/RunViews.swift` (Run group: Run or Cancel, the stage, iteration of the limit and residual
  drop of the target the run started with, the core's message, elapsed and "at most … if it runs to the limit",
  `HistoryCharts` with Swift Charts (residuals log10, CL, CD, CMy; at most 2,000 points per series), SU2's output; the
  result with CL, CD, CMy, L/D and the labels; Runs group, newest first); the quit and close questions name SU2 or a
  run's mesh stage; quit waits for any engine job; the Remove Case note. 187 package tests, self-test 18/18, no warnings.
  Not looked at on screen yet.
- (f) Self-test with the real engines: `AeroTrace/App/RealRunCheck.swift`, checks `run.realSU2` (hard: converged,
  forces CL equal to the status' CL, the run in the project with the core's files and without `mesh.su2`, the temporary
  folder gone, listed with labels; then a second run cancelled while SU2 runs: kept as cancelled, no SU2 left) and
  `run.realSU2.clBand` (D-020 on its own line). First result (2026-12-02 00:39): **SU2 8.6.0 converged in 38 iterations,
  CL 0.2997 (+0.8 % from 0.2975), 5.3 s with Gmsh; the cancel: SU2 answered SIGTERM, 0.1 s from cancel to the end.**
  `build-app.sh` prints both details. 187 package tests, self-test 20/20.
- (g) SU2 left by an earlier session: `AeroServices/RunOrphans.swift` (`scan`: a live `job.json` is running; else an
  orphan only when its owner is dead: `interrupted` if it never ended, `unmoved` if it ended; no `run.json`: left alone;
  `recover`: the core's files for an interrupted run, then the move; a run already in the project only loses its
  temporary copy; refused while SU2 runs); the app model's `solverOrphans` (read in every refresh, other projects' runs
  logged once), Stop (30 s grace), Move into the Project, a running orphan blocks Run; the rows in the Run group.
  4 tests. 191 package tests, self-test 20/20 (that run: CL 0.2915, −2.0 %, a fresh mesh, D-020).
- (h) `8a233b3`. One read-only review agent (max effort, 24 tool calls, about 268k tokens, 17 minutes):
  no high-severity defect (cancels reach every stage, the slot is always freed, no folder is deleted while it holds the
  only copy, no main-actor deadlock); one medium and four lows, all fixed: (1, medium) a run whose move failed was
  skipped by the scan (its owner is this live app) until a relaunch: now offered at once; (2) Move recorded every left
  run with a sentence that could be false: truthful now, and the specification no longer upgrades by the core's
  `finished` (true for SIGTERM-stopped runs too); (3) a failed `job.json` write let SU2 run unseen: SU2 is stopped and
  the run fails, and Move refuses a folder whose log changed in the last 30 s; (4) Remove Case left SU2 orphans of the
  case: stopped, their runs moved in first; (5) SU2 orphans were never looked at again: a 1 s watch while one runs.
  4 new tests. 195 package tests, self-test 20/20 (CL 0.2962, −0.4 %). Then the advisor's check before calling it done
  found that the 30 s freshness guard refused a Move right after Stop (SU2 had just written its log), so Remove Case
  failed: the guard now applies only to a folder without a `job.json` (a dead one proves SU2 ended); 2 tests. 197 package
  tests, self-test 20/20 (CL 0.2882, −3.1 %; the cancel 0.2 s). The review, its fixes and the advisor's check took the
  5-hour window from 41 % to 64 %. **P8 built and reviewed**; the Run group and its charts have been compiled, never
  drawn on screen. The self-test now runs real SU2 on every `build-app.sh` (about 5 s): the session's decision, after
  the P8 prompt's "end with a real run of the wing" and as the user approved for Gmsh; the user may veto it. A red
  `run.realSU2.clBand` alone is a fresh mesh's variation (D-020): rerun.
