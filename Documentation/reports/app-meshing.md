# M5 slice 2 — Meshing from the app (PROMPT_PLAN step P6)

_Written 2026-11-30 (session 18) before any P6 code; reviewed by the advisor (section 8). Refines
`app-simulation.md` sections 3 and 5; where the two differ, this document applies._

## 1. Inputs and scope

- The user's prompt P6 and its six decisions: rerun the engine probe first (section 2); every kept `mesh.su2` keeps
  its `mesh-inputs.json` (D-025); D-026's mesh-key check first, D-022 amended only if it holds (section 3); no ⌘M,
  one engine job at a time; keep `kit-test.log` and the alert text if a package test fails at `newProject` again;
  steps committed one by one (section 7).
- Binding: D-019 (4 Gmsh threads), D-020/D-022 (meshes kept, content-addressed, committed by rename, never replaced),
  D-024 (key-by-key case edits, the core validates), D-025 (auto reference values checked against `mesh-inputs.json`),
  D-026 (Gmsh in the case's `meshes/.staging/` on the T7, through Apple's Python).
- Shown only what the core returns: option lists from `aero_capabilities_json`, numbers from core calls on the
  engine's output. No menu items or buttons for anything that does not work yet.

## 2. Engine probe, rerun with the current build (decision 1)

`AeroTrace --probe-engines WORKSPACE WORKSPACE/Temporary/engine-probe` on the staged app, 2026-11-30 20:35:48 CET,
after `build-core.sh` 11/11, `cli-e2e.sh` 19/19, `build-app.sh` (100 package tests, self-test 14/14). Evidence:
`Logs/engine-probe/probe3.json`, `start3.txt`, `blocks3-aerotrace.log` (git-ignored).

| Step | Result |
|---|---|
| A.gmsh (temp folder) | exit 0, 0.8 s, 91,336 cells, verdict acceptable |
| A.su2 (temp folder) | exit 0, 4.4 s, converged in 38 iterations, **CL 0.2812** (0.2975 − 5.5 %, inside D-020's 10 %) |
| A.intoProject | mesh committed with `mesh-inputs.json`; report and CL read back in the project (0.2812) |
| C.su2 (kept mesh as `mesh_path`, D-025) | exit 0, 5 iterations (maxIterations), forces read in the project |
| B.gmsh (project) | exit 0, 0.7 s, 91,730 cells, acceptable |
| **B.su2 (project)** | **exit 0, "Exit Success"** — refused in session 16 |

DeepGuard logged no "Got block" line from 20:35:40 to the end of the run (the log is readable: it shows blocks of
the core's `test_solver` at 20:34:30). So SU2 may now read and write its run folder in the project. Cause unknown:
a rule the user added, or a changed DeepGuard verdict for the staged SU2. **D-026 is not changed**: SU2 in the temp
folder works either way and does not depend on this. Question for the user (NEXT_SESSION item 18).

## 3. The mesh-key check (decision 3) → D-027

D-026 asked two things before the reference mode joins D-022's key:
1. **`domain.geo` byte-identical in manual and auto mode at equal length.** CLI `mesh prepare` on
   `Validation/runs/gmsh-dev/wing.stl` with the default case in auto mode, the same case with the core's values copied
   in, and the same case in manual mode with length 1.0, area 4.0, moment origin (0.25, 0, 0) (the core's derived
   values): `surface.stl` and `domain.geo` identical in all three (md5 of `domain.geo` 9779e846…); only
   `mesh-inputs.json` differs (it embeds the case, `case.reference.mode` included). **Holds.**
2. **A re-commit fails as already kept.** `CaseMeshStore.commit` refuses a complete kept mesh with an equal key
   (`MeshStoreTests.meshOnceThenReuse`, `MeshStoreError.alreadyKept`). **Holds.**

After the review, two variants that differ in length (the default stored length 1.0 equals the wing's derived
length, so the first check could not tell): manual mode with length 2.0 changes `domain.geo` (sizes are relative to
the length); auto mode with a stored length 2.0 leaves it unchanged (the core meshes with its derived length). A case
without a `reference` section is recorded normalised (`mode: "auto"`).

So a mesh made in manual mode would be reused in auto mode and then refused by D-025 rule 2, and "mesh again" could
not make another. **D-027:** the key gains the reference mode. Design:
- `MeshKey` schema 2 adds `referenceMode` ("auto" or "manual"), read by `stagedKey` from the staged
  `mesh-inputs.json` at `case.reference.mode`, the field D-025 rule 2 reads (`run.cpp`, `check_auto_reference`): the
  core's own record of what the mesh was made for, so the store needs no case. A staged folder without a readable
  mode is `MeshStoreError.missingInput("mesh-inputs.json")`.
- **Decision 2 as an invariant:** a kept mesh is complete only with a non-empty `mesh-inputs.json` beside
  `mesh.su2`; one without it is never reused (`isComplete`), and the commit is checked to leave it there.
- The ID hashes a fourth line `reference <mode>` after the three of schema 1. Schema-1 keys (no mode) keep their IDs
  and stay listed; they never equal a schema-2 staged key, so a mesh kept before P6 is not reused (it stays on disk).
- Reference *values* stay out of the key: manual values that leave the length unchanged leave the mesh unchanged.

## 4. What P6 builds

### 4.1 Mesh group (Simulation section, per case)

The core's semantics (`case.cpp` `resolve_presets`): a preset other than `custom` **fixes** `surfaceSize`,
`minSize`, `farSize`, `growthRate`, `curvatureElements` and `wake.size` (stored values are ignored); `wake.enabled`,
`wake.length`, `optimize`, `remeshSurface`, `boundaryLayer` and `threads` stay the case's. Sizes are relative to the
reference length; the wake length is in multiples of the body's X extent (`case.hpp`).

- **Preset picker** from `capabilities.meshPresets` (label; description under the picker), plus "Custom" while the
  case's preset is `custom`. Picking a preset writes `mesh.preset` and its six values from the capabilities, so the
  file says what is in effect.
- **Advanced** (disclosure): surface size, far-field size, growth rate, wake size (all "× reference length"), wake
  on/off, wake length ("× body length"), optimise, surface re-meshing (only while `capabilities.surfaceRemeshing`).
  Editing one of the four preset-fixed numbers writes `preset: "custom"` and all six fixed values in effect (from the
  normalised case) with the edit, so nothing jumps. A field commits on Return or focus loss, as in P5.
- **Not shown:** `minSize` and `curvatureElements` (the core's meshing plan lists both under unused settings: the
  tested recipe ignores them, `mesh_plan.cpp`), boundary layer (`boundaryLayers: false`), threads (D-019: the tools
  give 4).
- Model: `CaseMeshSettings` (parsed from the normalised case), `CaseMeshChange` (`.preset(id, values)`,
  `.numbers([field: value], inEffect:)`, `.wake(enabled:length:)`, `.flags(optimize:remeshSurface:)`), merged key by
  key into the stored JSON (D-024), validated by the core with path prefix `case.mesh`; a refusal is kept for the new
  `CaseEditGroup.mesh` and shown under the group, never an alert.

### 4.2 Estimate

`aero_meshing_estimate_json` per case inside `checkGeometry` (the model is loaded there once; the domain is already
computed per case): `DomainOutput` gains the unparsed estimate or its failure. Shown: cells, nodes, memory (MB),
meshing time, seconds per solver iteration, labelled "rough estimate" (the core's `confidence`). It refreshes with
every accepted edit, because each edit triggers the model check.

### 4.3 Engine runner (AeroServices, hostless tests)

- `EngineJob`: the core's job spec decoded (`tool`, `executable`, `arguments`, `workingDirectory`, `environment`,
  `log`, `outputs`); a relative log is inside the working folder.
- `EngineRunner` protocol: `start(_ job: EngineJob) throws -> RunningEngine`; `RunningEngine`: `pid`, `cancel()`,
  `wait() async -> EngineExit` (`exitCode`, `signalled`, `cancelled`, `seconds`).
- `ProcessEngineRunner` (Foundation `Process`): the app creates the log and passes one handle as stdout and stderr;
  environment = the app's plus the spec's; stdin `/dev/null`. **Cancel:** SIGTERM, SIGKILL after a grace period
  (5 s; shorter in tests). Gmsh runs inside one Python process and SU2 serial is one process, so the PID is
  signalled, not a process group. A start failure (`EPERM` included) is thrown with the system's text.
- `job.json` written into the working folder right after start (`tool`, `pid`, the kernel's start time of that PID,
  `executable`, `arguments`, `started`, `project`, `caseID`) and removed when the process has ended, before the
  report and commit. A crash of the app leaves it. A process is "still that engine" when the PID is alive **and** its
  kernel start time equals the recorded one (`sysctl` `KERN_PROC_PID`): the executable path cannot be compared,
  because `/usr/bin/python3` is a shim that runs another binary (review). On project open, a case whose staging holds
  such a live orphan shows it in the Mesh group with a Stop button (SIGTERM, then SIGKILL) and **Mesh stays disabled**
  until it has ended, so a second Gmsh never writes into a folder the first still uses; a dead one is a leftover (the
  next prepare empties staging). Temp-folder runs are P8.
- `FakeEngineRunner` for the model tests: scripted log text, exit code, and a cancellable wait.

### 4.4 Meshing flow (`CaseMesher` in AeroServices, hostless tests)

States: `idle → preparing → reusing(meshID) | meshing(fraction, stage, warnings) → reporting → kept(meshID)`, or
`failed(reason)` / `cancelled`. Steps:
1. **Preconditions**, each a disabled Mesh button with the reason: no model or not meshable (the check's verdict),
   the case invalid, no workspace or `MeshingTools/gmsh-run.py` / `/usr/bin/python3` missing ("Gmsh's wrapper not
   found at …"), the mesher version unknown, another engine job running ("Gmsh is meshing case X").
2. `store.prepareStaging()`; `aero_meshing_prepare(model, case, staging, tools)` with tools
   `{"gmsh": ["/usr/bin/python3", "-I", "<workspace>/MeshingTools/gmsh-run.py"], "threads": 4}`.
3. `store.decide(mesher:)`: **reuse** → discard staging, "Using the kept mesh from <date>"; **mesh** → run.
4. Run: start, `job.json`, every 0.5 s read the new text of `gmsh-output.log`, `aero_meshing_parse_output` on the
   whole lines → fraction and stage from the last progress event, warnings and errors listed; log tail (last 200
   lines) shown as text. Checked: `gmsh-output.log` grows during a run (Balanced wing from the shell: 176, 2,962,
   4,619, 7,561 bytes at 0.25 s steps, 1.75 s in all), while Gmsh's own `gmsh.log` arrives in 4 KB blocks; so the
   capture is parsed, not `gmsh.log`. Until the first progress event the bar is indeterminate.
5. End: exit 0 and no error event → `aero_meshing_report_json(staging)`, written as `mesh-report.json` into staging;
   verdict `unusable` → failed (not kept); else `store.commit(mesher:)`: `mesh.su2`, `mesh-inputs.json` (D-025),
   `mesh-key.json`, `mesh-report.json` and both logs move together by rename. Non-zero exit, a signal or an error
   event → failed with the core's/the log's message. Cancel → `cancelled`. In every failure staging stays for its log
   (the next prepare empties it); nothing is kept.
6. **Mesher string** (part of the key, D-022): `Gmsh <version> (SDK through /usr/bin/python3 gmsh-run.py), 4 threads`,
   the version from `gmsh-run.py -version` (prints `4.15.2`) once per launch; the probe's ad-hoc string is not used.
- Closing the project, removing the meshing case or quitting while Gmsh runs asks first ("Gmsh is meshing case X.
  Stop it and close?"), then cancels and waits.
- `CaseMesher` lives in AeroServices and gets its own small protocol `MeshingCore` (prepare, parse output, report);
  the app's `CoreAccess` (AeroApp) implements it. `tools` without `su2` is accepted by the core (`parse_tools`: a
  missing key is no command).

### 4.5 Report, kept meshes and preview

- `MeshReport` parsed from `mesh-report.json`: verdict, issues, nodes, cells, cell types, quality (measure, minimum,
  mean, histogram, poor and inverted cells), wall volume check. Shown for the selected kept mesh.
- **Kept meshes list** per case (newest first): date, cells, verdict, size; selecting one shows its report and
  preview. After a Mesh action the produced or reused mesh is selected. No delete (D-022).
- **Preview**: the 3D view shows the selected mesh's wall (`aero_volume_mesh_open` + `aero_volume_mesh_boundary`,
  marker `wall`) as edges over the model, drawn like the domain box. The quality slice is not in P6.

### 4.6 Bridge (`CoreAccess`, all callable off the main actor)

`meshingPrepare(file:caseJSON:workDirectory:toolsJSON:) -> Data` (job spec), `meshingParseOutput(_:) -> Data`,
`meshingReport(workDirectory:) -> Data`, `meshWall(meshFile:) -> RenderMeshData`; the estimate rides on
`checkGeometry`. Fakes in the tests.

## 5. Tests

- Model: `MeshKey` schema 2 (mode in the ID, schema-1 IDs unchanged); `stagedKey` reads the mode; **the dead end is
  gone**: auto-mode and manual-mode staging with identical `surface.stl`/`domain.geo` give two meshes, both kept;
  `CaseMeshChange` merges keep unknown keys; editing a fixed number writes `custom` and the six values; picking a
  preset writes its values; `MeshReport` and the estimate parse real core output (fixtures from `aerotrace mesh
  report` / `mesh estimate` on the wing).
- Runner against `/bin/sh -c`: exit codes, log capture of stdout and stderr, environment, start failure, cancel of
  `sleep` (SIGTERM), SIGKILL after the grace period for a shell that traps TERM, `job.json` written and removed.
- `CaseMesher` with a fake core and fake runner: prepare → mesh → report → commit; reuse without a run; cancel keeps
  nothing; exit 1 and an error event keep staging's log; `unusable` not kept; a mode switch meshes anew.
- **Self-test with real Gmsh** (review: otherwise nothing runs the app's path against Gmsh; the probe uses its own
  `JobRun`; **approved by the user on 2026-11-30**): `mesh.realGmsh` meshes the draft wing in a T7 project through `CaseMesher`, the real bridge and
  `ProcessEngineRunner` (about 1-2 s), and asserts `mesh-inputs.json` beside the kept `mesh.su2`, the core's verdict
  (not unusable), reuse on a second Mesh (no Gmsh run), and a new mesh ID after switching the case to manual mode.
  Skipped, with the reason printed, when the workspace or the wrapper is missing. It runs where every self-test
  runs: `Scripts/build-app.sh`, headless, on the staged copy the user's DeepGuard rule names. Plus
  `mesh.settingsAndReport`: a preset pick and a custom edit through the real core's validation.

## 6. Not in P6

Quality slice, boundary layers, curvature refinement, deleting meshes, temp-folder run recovery (P8), ⌘M,
`build-app.sh --engines` (the self-test's real mesh replaces it for meshing; SU2 stays with `--probe-engines`).

## 7. Build steps, one commit each

(a) this specification, D-027, the probe record. (b) model and tests: `MeshKey` schema 2 and the store's
invariant, `CaseMeshSettings`, `CaseMeshChange`, `MeshReport`, estimate. (c) engine runner and `job.json`.
(d) `MeshingCore`, `CaseMesher`, the bridge calls, the app model's meshing state. (e) the Mesh group UI, kept list,
report, preview, close/remove/quit question, orphan Stop. (f) self-test (`mesh.realGmsh`, `mesh.settingsAndReport`),
docs. **This session (18): (a)-(c), (d) only if the context is under about 65 % after (c)**; the rest goes into
`NEXT_SESSION.md` step by step.

## 8. Review (advisor, session 18)

The probe's answer and D-027 accepted. Applied: (1) a real Gmsh mesh in the self-test, through the app's own path;
(2) orphans identified by PID plus kernel start time (the Python shim defeats an executable comparison), and a live
orphan blocks Mesh; (3) the key's mode from `case.reference.mode` in `mesh-inputs.json`, the field D-025 reads, and a
case without `reference` checked (recorded as auto); (4) decision 2 as the store's invariant, tested; (5) the key
check repeated at length 2.0; (6) live progress checked on the capture log; (7) `MeshingCore` in AeroServices, tools
without `su2`, Remove Case guarded; (8) the user is told that SU2 in the project and `graphify query` worked today
(both refused on 18 November). Scope: P6 does not fit this session; (a)-(c) here, UI next session; no review agent.

## 9. Progress

| Step | Commit | State |
|---|---|---|
| (a) specification, D-027, probe record | `7fdbc6e`, `672c724` | done (session 18) |
| (b) mesh model and tests | `41a70ae` | done: 111 package tests, self-test 14/14 |
| (c) engine runner, `job.json` | `6a5c335` | done: 118 package tests, self-test 14/14 |
| (d1) `MeshingCore`, `MeshingTools`, `CaseMesher`, core events and log lines | `c8fb604`, review fixes after it | done (session 19): 140 package tests after the review |
| (d2) bridge calls, estimate in `checkGeometry`, `meshWall`, app model state | `c5ebed2`, `7ee186c` | done (session 20): 153 package tests, self-test 15/15 (new `mesh.bridge`) |
| (e) Mesh group UI, kept list, report, preview, questions, orphan Stop | `aefc6e0` (report fix), `0e7b1ef` | done (session 20) |
| (f) self-test `mesh.realGmsh`, `mesh.settingsAndReport`, docs | `fa5e818` | done (session 20): self-test 17/17 with real Gmsh |

Checked after (c): `/usr/bin/python3` execs the real Python (one PID, Xcode's `Python.app`, no children) and SIGTERM
to that PID stops Gmsh with nothing left, so the runner's cancel reaches Gmsh. Not yet run: the runner with Gmsh
through `CaseMesher`, mesh edits through the real core's validation. The section 5 self-test with real Gmsh was approved by
the user (2026-11-30).

Step (d) was split at the context limit (session 19): (d1) is the package's meshing flow, (d2) the bridge and the
app model. Decisions in (d1), from the advisor's review of the plan:
- **No `FakeEngineRunner`** (deviation from section 4.3): the tests' fake core returns `/bin/sh -c` jobs that the real
  `ProcessEngineRunner` runs, so `CaseMesher` is tested through the runner. (d2)'s app-model tests do the same.
- `CaseMesher` refuses to start when `meshes/.staging/job.json` names a live process (checked before
  `prepareStaging()` would delete the folder); a cancel before the start never starts Gmsh (the start happens under
  the lock `cancel()` takes); the poll interval is injectable (0.5 s in the app) and the poll ends when the engine
  exits, not at its next tick; the capture log is split into lines at newline bytes before decoding; an empty chunk
  makes no core call; `alreadyKept` at commit is treated as reuse (D-022); a `job.json` that cannot be written is a
  note in the status, not a failure. The core's working folder must be the staging folder.
- `MeshingTools`: `gmsh-run.py -version` prints the version on stdout, nothing on stderr (checked, session 19);
  `locate` names what is missing (no workspace, wrapper, Python); the tools JSON has no `su2` key.
- Fixtures: `aero_meshing_parse_output` captured from the real core through ctypes on the probe's
  `gmsh-output.log` (six progress events) and on four lines with a warning and an error.

**Review of (d1)** (session 19; a workflow of two read-only Sonnet reviewers, lifecycle/concurrency and
specification/honesty, about 350k subagent tokens in 3 minutes). Eight findings, all confirmed against the code and fixed:
1. (medium) No test showed the log being read while Gmsh runs: `theLogIsReadWhileGmshRuns` (the script waits until the
   test has seen the first line as progress). Mutation check: with the poll loop disabled exactly this test fails.
2. (medium) `job.json`'s content was untested: the same test reads it during the run (PID, tool, project, case).
3. (low, both reviewers) `readVersion` called every signal death a timeout and read stdout only after the exit: a
   timeout is reported only when the timer fired ("was stopped by signal N" otherwise), stdout is drained while it runs.
4. (low) A cancel during `decide` was lost when the decision was reuse: the cancel check now follows `decide`.
5. (low) Two actions on one case were not excluded below the UI: a process-wide claim per case folder refuses the
   second ("Another Mesh action of this case is still running.").
6. (low) Failure texts named causes that had not occurred: emptying staging, the core's prepare and the job spec now
   fail with their own messages; staging that cannot be removed after a reuse is a note, not a failure.
7. (low) `kept(reused:)` was documented as "no Gmsh ran", wrong for the `alreadyKept` race: comment corrected,
   the race tested (`aMeshKeptMeanwhileIsUsedNotReplaced`).
8. (low) The fake core's arguments, a report failure and a cancel during reporting were untested: all three tested.

Left for (d2): `CoreAccess` refines `MeshingCore` and gains `meshWall(meshFile:)`; `CoreBridge` gains
`meshingPrepare(file:…)` (through `withGeometry`), `meshingParseOutput`, `meshWall` (`aero_volume_mesh_open`,
boundary `wall`, triangles) and the estimate in `domain()`; `DomainOutput` and `CaseDomainState` gain the estimate or
its failure; the AeroAppTests copy of `CoreFixtures.swift` lacks the three fixtures of (b); `CaseSummary` gains the
parsed `CaseMeshSettings`; the app model's meshing state (section 4.4: tools and version once per launch, the
precondition reasons, start and cancel, one job at a time, orphans from `job.json`, `changeCaseMesh` with
`CaseEditGroup.mesh`, a running job cancelled when its project closes or its case is removed).

**Step (d2)** (session 20; the advisor reviewed the plan before any code). Two commits: the bridge (`c5ebed2`) and the
app model (`7ee186c`). Decisions and deviations:
- **The estimate has its own failure** (`DomainOutput.estimate`/`estimateFailure`, parsed apart in `CaseDomainState`): a
  refused estimate must not take the domain box or D-025's auto reference values with it.
- **The Mesh job belongs to the app, not to the open project.** `closeProject()` only cancels; the job's slot is freed
  when its run has returned, and a result whose project was closed meanwhile goes to the log only. `openProject` (so
  also New Project and a Finder open) and `removeCase` call `stopMeshingAndWait()` first; quitting needs
  `.terminateLater` (step e).
- **Mesh reads case.json from disk** after the queued case edits, not the last refresh's copy: the key's reference mode
  must be the file's (D-027).
- **Number edits take the values in effect inside the serialised edit** (`changeCaseMeshNumbers` normalises the stored
  case there), so a second edit queued behind a first never undoes it; `CaseEdit.apply` now runs off the main actor.
- **The running job's case is never an orphan** (its own `job.json` exists before its PID reaches the main actor);
  orphans are read at every content read and polled each second only while one is known (not on the storage timer).
  A live orphan is stopped before its case is removed, like a running job.
- Gmsh is looked for through an injectable `MeshingToolsLocator`, once per workspace (again after the workspace
  setting changes, or with "look again"); tests never start Python. `meshBlocker` gives the disabled Mesh button's
  reason in this order: project, case, running job, orphan, case.json, model (none, checking, unreadable, not
  meshable), case errors, domain, Gmsh.
- Kept meshes: the newest is selected until one is chosen; after Mesh the produced or reused one. Each kept mesh's
  `mesh-report.json` is read once (kept meshes never change, D-022). The wall is loaded only when shown, once per mesh,
  and turned into unique edges off the main actor.
- New self-test check `mesh.bridge` (not in section 5's list): the real core's estimate, prepare (inputs and a job for
  the work folder, no Gmsh run), parse and the wall of a one-tetrahedron SU2 mesh.
- A session-18 runner test (`anEngineThatIgnoresSIGTERMGetsSIGKILL`) lost a race once under the parallel tests' load
  (SIGTERM before the shell's `trap`); it now waits for the shell's ready line. Log kept:
  `Logs/session20-kit-test-fail1.log`.

**Steps (e) and (f)** (session 20):
- **A defect of (b) found in (e):** the core writes `null` for the quality's minimum, mean and maximum when a mesh has
  no cells and for the wall's volumes when it cannot compute them (`mesh_report.cpp`, `judge_wall`); `MeshReport`
  required numbers, so such a report would not parse and `CaseMesher` would have failed a mesh it could keep. Fixed in
  `aefc6e0` (`numberOrNull`; tested).
- (e) `0e7b1ef`: `AeroTrace/UI/MeshViews.swift` (the Mesh group and Kept meshes, section 4.1-4.5) in the Simulation
  section; the case header shows the kept meshes' count only (they are listed with their reports below). The mesh
  settings are disabled while their case meshes (the settings in effect for the running Gmsh). The wall preview draws
  the selected mesh's `wall` edges in wind axes like the domain box (own colour, legend "Mesh wall"); it never changes
  the framing. The questions: "Gmsh is meshing X. Stop it and close?" before New, Open, Close Project and Quit (Quit
  answers `.terminateLater` and replies once Gmsh has stopped); a Finder open goes through `Actions.open`; the Remove
  Case dialog says a running or orphan Gmsh is stopped first. The views were built and type-checked; no window was
  opened (the user's look, NEXT_SESSION item 17).
- (f) `fa5e818`: `build-app.sh` passes `--workspace`; `mesh.realGmsh` (`AeroTrace/App/RealMeshCheck.swift`) meshes the
  draft wing in `Temporary/self-test/` on the T7 through the app model: Gmsh 4.15.2, 91,753 cells, acceptable, 0.8 s;
  `mesh-inputs.json`, `mesh-key.json`, `mesh-report.json` and both logs beside `mesh.su2`; the second Mesh reused it
  without Gmsh; the real wall (18,801 edges) drawn through the window's draw path (`Logs/build-app/viewport-mesh-wall.png`,
  12,037 wall-coloured pixels; the edges lie on the placed model); manual mode kept a second mesh. The project is
  removed when the check passes (kept as evidence when it fails). DeepGuard logged no block. `mesh.settingsAndReport`:
  the real core's Balanced preset picked, a custom surface size keeping the other values, the estimate following it
  (255,973 → 1,023,890 cells for the 10 mm cube), growth rate 3 refused.
- P6 is complete: (a)-(f) built and tested headless; after the review below, 155 package tests, self-test 17/17.

**Review of (d2)-(f)** (session 20; one read-only Sonnet agent, about 168k tokens, 10 tool calls, 2 minutes; the
advisor named its three questions). Seven findings, all checked against the code; fixed in `0d63321`:
1. (medium) `meshCase` read case.json fresh but took the model file, its check and the validation from the last
   refresh: after a model change written but not yet read in, Gmsh would have meshed the old model for the new case
   (the key stays honest about the surface it hashed, but the case would show it as its mesh). Mesh now reads the case
   in first when its bytes differ from those of the model's last check, and refuses ("press Mesh again") if they still
   differ. Test `meshUsesTheModelOfTheCaseOnDisk`.
2. (medium-high) Remove Case right after Stop: `stopOrphan` returned at once while a stop was running, so the case
   folder could go to the Trash with Gmsh still alive (and its `job.json` with it). A second call now waits for the
   stop in progress; `removeCase` reads the orphans first and keeps the case, with an alert, if one survives. Test
   `removingACaseWaitsForAStopInProgress` (a shell that ignores SIGTERM; SIGKILL after 1 s).
3. (medium) A queued case edit could write into a case removed meanwhile (an alert "… was not changed" for a case
   just removed): `removeCase` waits for queued edits, and the edit checks the current project after its awaits.
4. (low) An orphan stop ending after a project switch touched the new project's state: it checks the project first.
5. (low) A removed case's mesh results, selection, reports and walls were kept: dropped now.
6. (low) The stop question said "nothing of this run is kept", which a cancel during the commit can contradict:
   now "a mesh it has not finished is not kept".
7. No defect for late statuses or results on the wrong job or project, nor for a process left running by close,
   open or quit (each waits for the run).
The two tests fail without their fixes by construction; no mutation run was made (usage).

## 10. The look at the app on the Mac (session 21, done by the session at the user's request)

The user asked the session to do NEXT_SESSION item 17's look itself ("run the commands and stuff") and to report only
what is left for them. Done on 2026-12-01, 19:12-19:40 CET, with the staged app (`Scripts/run-app.sh`, the build of
`9307ffb`), driven through computer use: background control where it works, full-screen control for the import panel
(macOS runs its file list in another process), typing into number fields, pop-up menus and a real ⌘Q (the user
approved full-screen control four times, a fifth request found it still granted, and granted the app twice: once
plainly, once with system shortcuts for ⌘Q). A new project `Projects/Mesh check.aerotrace` on the T7. Evidence: screenshots in
`Logs/app-look-20261201/` (git-ignored), the app's own log `Logs/app/aerotrace-20261201.log` (18:14-18:40 UTC) and a
process watcher (`Logs/app-look-20261201/gmsh-watch.log`, the app's and Gmsh's PIDs every 0.5 s). No code changed.

**The user's six steps (item 17), all passed:**

| Step | Result |
|---|---|
| 1. Start the app, import `Validation/runs/gmsh-dev/wing.stl` | The app reopened the last project; New Project… created "Mesh check" in `Projects/`; File ▸ Import Geometry… (Go to Folder in the panel): "Imported wing.stl. Case 1 now uses it.", Meshable, 13,116 triangles, 1 × 4 × 0,119978 file units. The Metal view drew the wing on screen untouched (`01-…jpg`). |
| 2. Simulation, Mesh | Progress bar, Cancel, "Gmsh is starting… (PID 78514)" (`03-…`); about a second later "Kept a new mesh: 91 927 cells, acceptable." and "Gmsh's output (last 136 lines)" (`04-…`). Kept meshes: the report (Gmsh 4.15.2, 4 threads, reference mode auto, 19,072 nodes, all tetrahedra, wall volumes 0,325489 vs 0,32674 m³, one cell below 0.1; the quality histogram, read at the end: radiusRatio min 0,0462446, mean 0,744445, max 0,999899, finding 5). |
| 3. Show its wall in the 3D view | Legend "Mesh wall"; the wing turns brown; zoomed in, the dense wall edges look like `Logs/build-app/viewport-mesh-wall.png` (dark background), the box edge correctly behind the wing (`05-…`). Pass with finding 3 below. |
| 4. Mesh again | "Uses the mesh kept on 1 Dec 2026 at 19:16: it was made from the same inputs, so Gmsh did not run again." (`06-…`); no Gmsh process, still one kept mesh. |
| 5. Growth rate 3 | Red under the Mesh settings: "The case could not be changed: The growth rate must be greater than 1 and at most 2."; the field shows 1,3 again; `case.json` keeps `growthRate: 1.3` (`07-…`). |
| 6. High quality, Mesh, quit while Gmsh runs | Not as written on the first try: High quality meshed in 10.4 s (1,707,727 cells, acceptable; the estimate said 29.7 s), before the quit landed (⌘Q needed a further grant, the menu's Quit came 5 s late), so the app quit without a question, correctly with nothing running (inferred from the log). Redone with surface size 0,006 (Custom, about 4.7 M cells estimated): a real ⌘Q while "Gmsh: Meshing 2D… (PID 81859)" asked "Gmsh is meshing Case 1. Stop it and quit?" (`09-…`); Stop and Quit: the log has "Cancel asked for" and "Mesh cancelled; nothing was kept" 45 ms apart, the watcher saw Gmsh and the app gone together (19:27:17), `pgrep -fl gmsh-run.py` printed nothing, no crash report. |

**Also checked:** Close Project while Gmsh ran asked "Gmsh is meshing Case 1. Stop it and close?" (`08-…`); Stop and
Close stopped Gmsh (cancel 40 ms after the answer) and closed the project; the cancelled run kept nothing and left
`meshes/.staging/` (3.8 MB, no `job.json`) for its log, as section 4.4 says. After the relaunch no "Gmsh from an
earlier session" row. Manual reference mode with Draft kept a second mesh (91,642 cells); back in Auto, Mesh reused
the 19:16 mesh (D-027). The content keys equal the self-test's (`mesh-4ca7d383e6c336b7` auto, `mesh-0ad3b498ce766f39`
manual): same inputs, same key across projects (D-022). M5 slice 1: the teal box (`02-…`); Downstream 20 grew the box
(101 × 44 × 40,12 m) and refit the view; 0 was refused ("The downstream domain distance must be greater than zero.",
`10-…`) and the field showed 20 again; Auto reference values "Written to the case"; Manual made length, area and
moment origin editable. M4 slice 2: orbit by drag, zoom by scroll, Fit, Front, Side, Top, Isometric, Wireframe, and a
click on the wing ("Point: 0,384463, 0,453552, 0,0585403 m (wind axes)", `12-…`), all on screen (Fit checked last:
zoomed in, Fit framed the whole wing again); the view redrew after the window was resized from 900 × 572 to
1400 × 864 (not by the session; cause not observed). Side looks from starboard: the leading edge is on the right, the
flow right to left (`13-…`).

**Findings, most important first (the user chose to fix 1 and 2 before P7: both fixed in `0677edd`, see the end of
this section; 3-6 open):**
1. **Number fields commit every keystroke that changes the number, each three times.** `CaseNumberField`
   (`TextField(value:format:)`, `SimulationView.swift`) passes values to the model while the user types (the full log):
   typing "20" into Downstream wrote 2.0 three times and then 20.0 three times (18:34:12-13); "10" wrote 1.0 three times,
   then 10.0 three times (18:34:27), so the case held downstream 1 for about 0.2 s; "0,006" into Surface size sent 0.0
   (refused, a red message for a moment) and then 0.006 three times (18:26:13). The final values were right. Each commit
   is a case write and a core check; P7's flow, fluid and solver panels would reuse the field: commit on Return or
   focus loss, once per value.
2. **Layout of small windows.** At 900 × 572 points (the size the window opened at on the first launch: a remembered
   frame; the app allows down to 820 × 520, `AeroTraceApp.swift:64`) the Geometry section's content runs into the
   title bar: the sidebar rows sit under the window buttons, the "Models" header over the title, and the 3D toolbar
   wraps ("Placed by Case 1" on three lines, "Wir/efr/am/e", "Def/ect/edg/es") and truncates ("Fro…", "Iso…")
   (`01-…`, `01b-…`). In the Simulation section at that size the 3D toolbar overlaps the title row and "Defect edges"
   runs under the Add Case button. At 1400 × 864 both are fine.
3. **Zoom keeps the view's centre, not the point under the cursor.** In the Simulation section the view is fitted to
   the domain box; zooming in pushes the wing out of the frame, and getting back needs shift-drag; Fit frames the box.
   Looking at the wall takes zoom and pan. A zoom toward the cursor, or a way to frame the model there, would help.
4. **Read-outs with six significant digits and ambiguous commas.** The rough estimate ("275,058 MB", "1,34235 s",
   "0,0843762 s"), the report ("0,325489 m³", "−0,382905 %", quality "min 0,0462446 · mean 0,744445") and the picked
   point (`11-…`, `12-…`). With the decimal comma, comma-separated triples (the point, "Moment origin 0,25, 0, 0 m")
   are hard to read.
5. (low) **The quality histogram draws each bin as a short floating bar at its count**, not as a column from zero
   (`BarMark(xStart:xEnd:y:)` in `MeshViews.swift`); the numbers are the core's, the shape reads as a step curve.
   **Changed 2026-12-10 (a cloud session; not compiled, not looked at):** `RectangleMark(xStart:xEnd:yStart:yEnd:)`
   from zero to the count. `BarMark` has no form with an interval on both axes (Apple's Charts documentation,
   read that day). Open until `Scripts/build-app.sh --no-test` passes on the Mac and the chart has been seen.
6. (low) **Advanced did not open on an accessibility press**, only on a real click (SwiftUI `DisclosureGroup` in a
   `Form`); VoiceOver may have the same trouble. Not checked with VoiceOver.

Estimate against reality: Draft 76,706 cells estimated, 91,927 and 91,642 made, 1.34 s estimated, about 1 s taken;
High quality 1,697,541 estimated, 1,707,727 made (+0.6 %), 29.7 s estimated, 10.4 s taken (4 threads).

**Not checked (left to the user, all optional):** the Cancel button during a Mesh (the cancel path ran only through
Stop and Close and Stop and Quit), the contents of "Gmsh's output" (not opened), pan by shift-drag or right-drag,
pinch zoom, Defect edges on
`wing_leaky.stl`, a change of file units, Rotation Z 90, Area Frontal, two cases (the Case and Placed-by pickers),
an import from outside the workspace (the DeepGuard message), Settings and Theme. Open question for the user: keep the
Side view from starboard (flow right to left) or look from port.

**Fixes for findings 1 and 2 (`0677edd`, same session; the advisor reviewed the design first).**
- Finding 1: `CaseNumberField` (`AeroTrace/UI/NumberField.swift`) keeps the typed text as a local draft and writes it
  once, on Return, on the loss of focus or when the field goes away; Escape shows the stored value again. The value
  in flight is not sent twice (Return, then an alert taking the focus). After the edit the field shows what the case
  holds, so a refused value reverts. Mesh writes typed values first (`FieldEdits`): a click on a button does not take
  the focus from a text field on macOS, and Gmsh would have meshed a value other than the one shown. Geometry's
  Scale, Rotation and Translation use the same field. `NumberEntry` (AeroModel) formats and parses in the user's
  locale; it checks the characters first, because Foundation's parser reads "12abc" as 12 and "1.2.3" as 1 (a new
  test caught it before the app did), and reads "." as a decimal point where the locale does not use it. Five tests.
- Finding 2: the minimum heights are lower (viewport 160, panels 250, forms 130), the 3D toolbar falls back to a View
  menu where its row does not fit, and the legend and the picked point stay on one line.
- Checked in the rebuilt app (computer use, the window at its real minimum, 820 × 572 points): Geometry and
  Simulation fit, nothing under the title bar, Geometry shows the compact toolbar and Simulation the full one
  (`Logs/app-look-20261201/20-…`, `21-…`). The full log has one line per edit: Downstream "20" + Return wrote 20.0 only;
  0 was refused once and the field showed 20 again (`22-…`); Upstream 6 was written by clicking another field; growth
  rate 1,25 typed without Return and then Mesh: "mesh changed: growthRate 1.25" at 19:05:09.017 before "Mesh started"
  at 19:05:09.218, and Gmsh meshed it (109,087 cells, `23-…`); Scale 0 + Return gave exactly one alert and one log line
  (`24-…`); Rotation Z 90 swapped the placed size to X 4 m · Y 1 m and refit the view (`25-…`), then back to 0. The
  values, the preset (Draft) and the window frame (1404 × 840) were put back.
- Left: at 820 × 572 the Geometry section's status line shows its band but no text (Home and Simulation show it);
  not chased.
- 160 package tests (five new), self-test 17/17.
