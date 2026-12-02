# M5 — Simulation in the app (PROMPT_PLAN steps P3, P5–P8)

_Written 2026-11-18 (session 16, PROMPT_PLAN step P3) after the engine probe, before any M5 code; reviewed by the
advisor (section 11). Slices: P5 domain editor, P6 meshing, P7 flow/fluid/solver panels, P8 run, monitor and cancel._

## 1. Inputs and scope

- The user's prompt (P3): probe first whether the staged app can start Gmsh and SU2 the way `Scripts/aerotrace.sh`
  does and bring the results into a project on the T7; if not, stop and name the DeepGuard rules. Then this
  specification, reviewed by the advisor.
- Binding: D-012/D-018/D-021/D-023 (DeepGuard; engines and app staged), D-014 (draft results indicative), D-019 (4 Gmsh
  threads), D-020/D-022 (meshes kept, content-addressed, committed by rename), D-024 (the app edits `case.json` key by
  key, the core validates), D-025 (auto reference values checked at `aero_solver_prepare`; code is P5's first task).
- "Show only what the core returns": every option list comes from `aero_capabilities_json`; every number shown as a
  result comes from a core call on the engines' output.

## 2. The engine probe (done, 2026-11-18 07:19 CET)

`AeroTrace --probe-engines WORKSPACE PROJECT_PARENT` (`Source/App/AeroTrace/App/EngineProbe.swift`, commit `5f04300`):
headless, run on the staged app (the copy the user's DeepGuard rule names). It creates a project with the app's own
model, imports `Validation/runs/gmsh-dev/wing.stl`, uses Scripts/cli-e2e.sh's case (defaults, α 5°, auto reference
values copied from `aero_domain_json`) and runs real jobs through the core's job specs with Foundation's `Process`:

| Step | What | Result |
|---|---|---|
| su2.stage | the app copies `Solvers/su2/bin/SU2_CFD` (9.8 MB) from the T7 to the temp folder | ok |
| A.gmsh | Gmsh via `/usr/bin/python3 -I MeshingTools/gmsh-run.py`, work folder in the temp folder | exit 0, 2.2 s, 91,664 cells, verdict acceptable |
| A.su2 | staged SU2, run folder in the temp folder | exit 0, 6.8 s, **converged in 38 iterations, CL 0.2966** (0.2975 ± 10 %, D-020) |
| A.intoProject | mesh committed through `CaseMeshStore` (D-022) with `mesh-inputs.json` beside `mesh.su2`; run folder copied to `cases/<id>/runs/`; the core reads both back in the project | ok: report "acceptable", CL in the project 0.2966 = temp, results 19,013 points / 91,664 cells |
| B.gmsh | Gmsh with its work folder **in the project on the T7** | exit 0, 1.4 s, 90,998 cells: Apple's Python may read and write there |
| B.su2 | staged SU2 with its run folder **in the project on the T7** | exit 1, "The configuration file (.cfg) is missing!!" |
| C.su2 | **M5's chain** (added after the advisor's review, second run 07:25): `aero_solver_prepare` with the **kept mesh in the project** as `mesh_path` and the run folder in the temp folder; the app replaces the core's `mesh.su2` link by a copy; SU2 5 iterations; run folder moved into the project | exit 0, 1.5 s, state maxIterations (5), forces read in the project |

The second run was started with an empty environment (`env -i`, one variable left), as a LaunchServices start would
be: every step passed again (A: converged in 37 iterations, CL 0.2887, −3 %). Evidence (git-ignored):
`Logs/engine-probe/probe.json`, `probe2.json`, `blocks-aerotrace.log`, `blocks2-aerotrace.log`, `fscxfenced.log`.

DeepGuard's log for each run (`/usr/bin/log show … process == "fscxfenced" | grep "Got block"`) has exactly one
AeroTrace block: process `…/T/aerotrace-engine-probe/…/su2/SU2_CFD`, parent the staged `AeroTrace`, operation 1
(read), path `…/probe-in-place-…/run/config.cfg`. No block for Python, for the app, or for SU2 in the temp folder.
(The same log shows blocks for graphify's uv Python 3.12 reading `graphify-out/graph.json`: `NEXT_SESSION.md` item 2.)

**Answer: yes.** The app can start both engines the way the launcher does and bring the results into a project on
the T7. **No DeepGuard rule is needed for M5 (P4 is not needed).** Facts learnt:
1. DeepGuard judges a child by its own executable: the app's rule does not extend to SU2. Apple's Python is trusted.
2. A log file the **app** opens on the T7 and hands to the child as stdout/stderr is written fine (the probe's
   `solver.log` in B got SU2's error text): the check is at `open`, not per write.
3. `aero_solver_prepare` puts `mesh.su2` into the run folder as a **symlink** to `mesh_path`, and `config.cfg` names it
   relatively (`MESH_FILENAME= mesh.su2`). SU2 in the temp folder cannot read a kept mesh on the T7 through that link,
   so the app replaces the link by a copy after preparing (probe C). `mesh_path` itself must stay the kept mesh: D-025
   reads `mesh-inputs.json` beside it.

A rule that would let SU2 run in place (not needed, not recommended: one more trusted binary for little gain):
policy Allow, application prefix `/private/var/folders/4x/jm8rhmgs4nv82tthz4xn3vkc0000gn/T/aerotrace-app-engines/su2/`,
file prefix `/Volumes/Samsung T7 SSD/aerotrace/`, Read, Write, Create.

The staged SU2 lives **outside** `…/T/aerotrace-app/AeroTrace.app/` on purpose: the user's rule is a process prefix
without a hash, so a binary placed inside the staged bundle would probably be covered by the app's rule too. Whether
the engines go inside the bundle is the user's decision at packaging (P15), not a side effect of M5.

## 3. How the app runs engines (all slices)

**Where things run.**
- **Gmsh: in place**, in the case's `meshes/.staging/` on the T7 (probe B). This is D-022's layout as written: the
  core's `aero_meshing_prepare` writes `surface.stl`, `domain.geo`, `mesh-inputs.json` there, Gmsh writes `mesh.su2`
  and `gmsh.log`, the app's capture is `gmsh-output.log`; the app commits by rename.
- **SU2: in the temp folder**, as the launcher (D-018): `$(DARWIN_USER_TEMP_DIR)aerotrace-app-engines/runs/<run-id>/`.
  The app calls `aero_solver_prepare` with the **kept mesh on the T7** as `mesh_path` (the core runs inside the app,
  which the rule covers; D-025 checks `mesh-inputs.json` beside it), then replaces the run folder's `mesh.su2` link by
  a copy of the mesh (fact 3, probe C). When SU2 ends (any way), the app moves the run folder into
  `cases/<case-id>/runs/<run-id>/` (copy, compare sizes, remove the temp copy), deletes the copied `mesh.su2` there (the
  kept mesh is immutable and named in `run.json`) and writes `run.json` (section 7). Draft wing: mesh 8 MB, run 4 MB.
  Free space on the internal disk is checked before a run: at least 3 × the size of `mesh.su2` plus the low-space
  setting's margin (Settings, `lowSpaceWarningGB`), else Run is refused with the numbers.
- **The staged SU2:** `aerotrace-app-engines/su2/SU2_CFD`, copied from `Solvers/su2/bin/SU2_CFD` when missing or older
  (as `aerotrace.sh`'s `stage`). Gmsh: `["/usr/bin/python3", "-I", "<workspace>/MeshingTools/gmsh-run.py"]`.
  Until M8 packages the engines (P15), the app finds them in the **workspace** (`storage.workspaceRoot`); without it,
  or when a file is missing, the Mesh and Run buttons are disabled with the reason ("Gmsh's wrapper not found at …").
  `tools_json` threads: 4 (D-019).

**Engine runner (AeroServices, tested hostless).** `EngineJob` (decoded job spec: executable, arguments, working
folder, environment, log, outputs), `EngineRunner` protocol with `start(job) -> RunningJob` (`exitCode`, `cancel()`,
async completion) and the real `ProcessEngineRunner` (Foundation `Process`; the app opens the log and passes it as
stdout and stderr; environment = the app's plus the spec's; stdin `/dev/null`). Cancel: SIGTERM, SIGKILL after 5 s.
Tests use `/bin/sh -c` jobs (exit codes, log capture, cancel of `sleep`), as the CLI's runner tests do, plus a
`FakeEngineRunner` for the model tests.
**One engine job at a time** in the app (meshing or solving); the other buttons are disabled meanwhile with the
reason. Quitting or closing the project while a job runs asks first ("Gmsh is meshing case X. Stop it and quit?"),
then cancels and waits. `Process` children outlive a crash of the app, so every job writes `job.json` (PID,
executable, start time, project and case) into its work folder; at launch the app looks at
`aerotrace-app-engines/runs/*/job.json` and the staging folders of open projects: a process still alive with that PID
and executable is offered "Stop" (SIGTERM, then SIGKILL); a finished leftover run is offered "Move into its project
(interrupted)"; nothing is deleted silently.

**Monitoring.** Every 0.5 s while a job runs, off the main actor: new log text through `aero_meshing_parse_output`
(Gmsh: progress fraction and stage, warnings, errors) or `aero_solver_history_json(run_dir, from_row)` and
`aero_solver_status_json` (SU2: residuals, coefficients, state); the model publishes on the main actor. The log tail
(last 200 lines) is shown as text. Numbers come only from these calls.

**Failure honesty.** A non-zero exit, a Gmsh "error" event or a meshing report verdict "unusable" means the mesh is
not committed (staging kept for the log, discarded on the next prepare). A run that is not `converged` keeps its
results, labelled with the core's state ("stopped after 1000 iterations, not converged", "diverged", "cancelled").

**Threading.** Core calls that read files (prepare, reports, history, forces) run in a detached task; the core is
stateless per call and its error text is thread-local (CoreBridge note). The bridge gains the calls the probe
added (`5f04300`) plus `aero_meshing_estimate_json`, `aero_meshing_parse_output`, `aero_domain_render_mesh`,
`aero_volume_mesh_open/boundary`, `aero_solver_history_json`, all behind `CoreAccess` with fakes for tests.

## 4. P5 — slice 1: domain editor with live preview

0. **D-025 in the core first** (`m4-closeout.md` section 3): `aero_solver_prepare` in auto mode reads
   `mesh-inputs.json` beside the mesh and refuses a mismatch; tests in `tests/solver/test_run.cpp`; `aerocore.h`;
   `Scripts/build-core.sh` 11/11, `Scripts/cli-e2e.sh` 19/19.
1. **Simulation section, per case** (today: a case list with rename/remove): a "Domain" group with the domain kind
   (picker from `capabilities.domainKinds`; today only "Free air", shown as a label while the list has one entry),
   upstream, downstream, lateral, vertical (number fields, "× largest extent" as the core defines them), and the
   core's read-outs from `aero_domain_json`: box size (m), body size, blockage (%).
2. **Reference values group**: mode Auto/Manual, area kind (planform/frontal). In Auto the core's derived length,
   area and moment origin are shown read-only, and the app **writes them into `case.json`** whenever they change (after
   a geometry, placement or area-kind edit), so the file always holds the values the core will check (D-025). In
   Manual the three are editable. No other reference logic in the app.
3. **Live preview**: the Simulation section shows the case's 3D view (the same `ViewportView` as Geometry) with the
   model and the domain box from `aero_domain_render_mesh` (line primitive, like the defect edges), refitted to the box.
   "Live" = after each accepted edit (a field commits on Return or focus loss, as Scale does), not per keystroke.
4. Model: `CaseDomainChange` and `CaseReferenceChange` in AeroModel, merged key by key into the stored JSON like
   `CaseGeometryChange` (D-024), validated by the core before writing (`validateCaseJSON`); a refused edit leaves the
   file and shows the core's message under the field.
5. Tests: merge keeps unknown keys; refused edits leave the file; auto values written after a placement change (fake
   core); the domain box mesh reaches the view model. Self-test: `simulation.domainPreview` (the real core's box for the
   10 m cube: 12 segments, the box encloses the body).

## 5. P6 — slice 2: meshing from the app

**Superseded for P6 by `app-meshing.md` (session 18)**: no minimum size or curvature fields (the core ignores
them), orphans by PID + kernel start time (not the executable), a real Gmsh mesh in the self-test (the user's yes, 2026-11-30),
no `--engines`, D-027 done. The text below is the original plan.

1. **Mesh group** in the Simulation section: preset picker from `capabilities.meshPresets` (Draft, Balanced, High
   quality, with the core's descriptions); "Custom" appears when a value differs from the preset's. Advanced
   (disclosure): surface size, minimum size, far-field size, growth rate, wake (on, length, size), optimise, surface
   re-meshing. **Hidden while the core says false:** boundary layer (`boundaryLayers: false`) and curvature elements
   (`curvatureRefinement: false`). Threads are not shown (D-019 fixes 4).
2. **Estimate**: `aero_meshing_estimate_json` after each accepted edit: cells, nodes, memory, mesh seconds, seconds
   per solver iteration, labelled "rough estimate" (`confidence`).
3. **Mesh button** (no shortcut until the user asks): `CaseMeshStore.prepareStaging()` →
   `aero_meshing_prepare` into the staging folder → `decide(mesher:)`: **reuse** a kept mesh with the same key (no
   Gmsh run; the panel says "Using the kept mesh from <date>") or run Gmsh with progress (stage and fraction from
   `aero_meshing_parse_output`), Cancel, then `aero_meshing_report_json`, saved as `mesh-report.json`, and commit.
   `mesh-inputs.json` must survive the commit (D-025; the probe confirmed rename keeps it).
   **The mesh key should include the case's reference mode** (P6 confirms the premise first, then amends D-022 with a
   DECISIONS entry; not checked yet: that `domain.geo` is byte-identical in manual and auto mode at equal length, and
   that a re-commit fails as already kept): the key is
   `surface.stl` + `domain.geo` + mesher today, so a mesh made in manual mode whose length equals the auto length would
   be reused in auto mode and then refused by D-025 rule 2, with no way out ("Mesh again" would produce the same key,
   which `commit` refuses as already kept). With the mode in the key, switching modes gives a new mesh. Reference
   *values* stay out of the key (manual values that do not change the length do not change the mesh).
   **The mesher string** (also part of the key) is fixed per machine: `Gmsh <version> (SDK through /usr/bin/python3
   gmsh-run.py), 4 threads`, the version asked once per launch from the wrapper (`-version`). The probe's ad-hoc
   string is not used.
4. **Report and preview**: verdict (good/acceptable/poor/unusable) with the core's issues, cells, nodes, cell types,
   quality minimum/mean and histogram, wall volume check; the 3D view shows the mesh's wall boundary
   (`aero_volume_mesh_boundary`, marker `wall`) and, optionally, a crinkle slice coloured by quality
   (`aero_volume_mesh_slice`) — the slice only if the window allows; it is not required for P6.
5. Kept meshes list per case (ID, date, cells, verdict). Removing meshes stays out (D-022: later, explicit).
6. Tests: hostless model tests with a fake runner (prepare → mesh → report → commit; reuse; cancel leaves no kept
   mesh; Gmsh failure keeps the staging log); the real `ProcessEngineRunner` against `/bin/sh`. Self-test: no Gmsh run
   (it stays a few seconds and engine-free); the engine path is checked by `--probe-engines` (kept; P6 adds an
   opt-in `build-app.sh --engines` that runs it, about 15 s) and by the slice's end-to-end check through the model.

## 6. P7 — slice 3: flow, fluid and solver panels

**Superseded for P7 by `app-flow-solver.md` (session 22).** The text below is the original plan.

1. **Flow**: speed (m/s), α, β (°). **Fluid**: mode from the case (`standardAtmosphere`: altitude, temperature offset;
   or custom temperature, pressure, density, viscosity); the core's normalised case (`aero_case_normalize_json`) gives
   the values in effect, shown read-only with the Reynolds number on the reference length if the core returns it
   (otherwise not shown: no app-side physics).
2. **Solver, basic**: physics from `capabilities.physics` with the core's label and description; iterations;
   residual reduction (orders). **Advanced** (disclosure): CFL, adaptive CFL, second order, limiter (from
   `capabilities.limiters`), linear iterations, output every, coefficient tolerance and window. Time mode is a label
   while `timeModes` has one entry.
3. **Viscous physics on meshes without boundary layers**: the core lists laminar and RANS, but `boundaryLayers` is
   false and no viscous SU2 run has been checked (NEXT_SESSION section 4). Conservative default: offer them, and label
   every viscous setup and result "under-resolved near the wall: the mesh has no boundary layer; friction drag not
   reliable". **Open question for the user** (section 9).
4. Model: one generic `CaseChange` (JSON path → value, merged into the stored file, validated by the core) replaces
   the per-group change types if it keeps them simple; tests as in P5.

## 7. P8 — slice 4: run, monitor and cancel

**Superseded for P8 by `app-solving.md` (session 22)**: the run's labels follow the core's notes and D-014 as
the CLI's; the self-test runs real SU2; SU2's own 30 s kill grace. The text below is the original plan.

1. **Run button**: needs a kept mesh for the case's current mesh inputs; if there is none, Run first meshes (P6's
   path) and then solves, as one action with two stages. Auto reference values are written into the case before
   `aero_solver_prepare` (P5), and D-025 checks them against the kept `mesh-inputs.json`.
2. Prepare: stage SU2; `aero_solver_prepare(case, <kept mesh>/mesh.su2, temp run folder, tools)` (D-025 checks the
   kept `mesh-inputs.json`); replace the run folder's `mesh.su2` link by a copy; write `job.json`; the run ID is
   `run-<UTC time>-<4 hex>`.
3. **Monitor**: residual plot (log scale, `rms*` series) and coefficient plot (CL, CD, CMy) from
   `aero_solver_history_json` with Swift Charts; state and iteration from `aero_solver_status_json`; log tail; elapsed
   time and the estimate's per-iteration time for an ETA labelled "estimate".
4. **Cancel**: SIGTERM, then SIGKILL after 5 s; the run is moved into the project as "cancelled", with whatever SU2
   wrote. A failed start (missing SU2, refused file) shows the runner's message and DeepGuard's name when the error is
   EPERM (StorageMonitor's existing wording).
5. **End**: the run folder moves into `cases/<id>/runs/<run-id>/` with `run.json`: run ID, case snapshot hash, mesh
   ID, engine (SU2 8.6.0 serial), start/end times, exit code, the core's final state, and the labels. Forces from
   `aero_solver_forces_json` with the labels next to the numbers: the core's state (unless converged), "inviscid: no
   friction drag" for Euler, "draft mesh: indicative" for the Draft preset (D-014), "under-resolved near the wall" for
   viscous runs (P7). The results view is M6.
6. Runs list per case (date, state, CL, CD with labels). Delete stays out.
7. Tests: fake runner with a scripted history (states, cancel, failure); the move into the project; `run.json`. The
   slice ends with a real run of the wing from the app's model, headless (`--probe-engines`'s successor or a
   `--run-case` mode), CL within 10 % of 0.2975 (D-020), plus the user's look in P12.

## 8. Not shown in M5 (the core says unsupported or nothing works yet)

Boundary layers, curvature refinement, unsteady time, domain kinds other than free air, parallel SU2, run queues,
polars, result colouring (M6), deleting meshes or runs. No menu items or buttons for them.

## 9. Questions for the user (none blocks P5)

1. **P4 is not needed**: the probe shows the app can run both engines without new DeepGuard rules. Optional rule for
   SU2 in place: section 2 (not recommended).
2. **Viscous physics** (P7): offer laminar and RANS with the "under-resolved" label (default), or hide them until
   boundary layers and a viscous validation run (P13) exist?
3. Mesh shortcut ⌘M and Run ⌘R: add or leave without shortcuts (default: none)?
4. **P1 first.** P5's live preview builds on the 3D view's on-screen path (`ViewportController`, the MTKView), which
   has never run (item 17). If the user's look finds it broken, P5 starts by fixing it.
5. P15: engines inside the app bundle (they would probably ride on the app's DeepGuard rule, section 2) or beside it?

## 10. Risks

- The chain was probed headless from a shell, also with an empty environment, not from a Finder launch; LaunchServices
  adds nothing the probe depends on, but P8's real run from the window is the final check.
- Not probed: reading forces and results from a run folder **without** `mesh.su2` (section 3 deletes the copy after
  the move; A's copy still had its link, C's kept the real copy). P8 tests it; if the core needs the file, the run
  folder keeps a relative link to the kept mesh instead.
- DeepGuard's trust in Apple's Python is what makes Gmsh-in-place work; if an F-Secure update changes it, the fallback
  is Gmsh in the temp folder as the launcher does (probe A), at the cost of one copy into staging.
- Gmsh does not repeat a mesh (D-020): the reuse path is the normal one; "Mesh again" is not offered while a kept
  mesh matches.

## 11. Review (advisor, session 16)

Accepted the probe's answer (yes; P4 not needed). One blocking fix, applied: the draft passed a temp copy of the mesh
as `mesh_path`, which D-025 would refuse (it reads `mesh-inputs.json` beside `mesh_path`); now the core prepares
against the kept mesh and the app replaces the link by a copy, and probe step C ran exactly that chain (also with an
empty environment). Added from the review: the reference mode in the mesh key (D-025 rule 2 would otherwise be a dead
end on reuse), a fixed mesher string, why the staged SU2 stays outside the app bundle and the P15 question, orphaned
engine processes after a crash (`job.json`), free space scaled by the mesh, the P1 dependency, and the evidence files.
