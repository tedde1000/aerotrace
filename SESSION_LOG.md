# AEROTRACE — Session Log

Chronological record of development sessions. Newest entry last.

---

## Session 1 — 2026-11-10

**Goal:** environment audit, research, architecture, repository, first vertical slice.

### Work completed
- Audited the machine, Xcode toolchain and both volumes (details in `PROJECT_STATE.md`).
- Created the workspace layout on the T7 and initialised the git repository.
- Launched four parallel research agents (SU2, Gmsh, VTK + geometry formats, Xcode/Swift platform).
- Wrote the recovery documents and `Scripts/env.sh`.

### Important discoveries
- Internal disk has only ~12 GB free, not ~25 GB. Everything goes to the T7.
- T7 is APFS (case-insensitive); mount path contains spaces. `~/T7` symlink already exists and gives a space-free path.
- Xcode DerivedData is already redirected to the T7 by the user's Xcode preferences.
- `xcrun mcpbridge` exists (Xcode MCP integration is available).
- No CFD/meshing/build tooling is installed (no cmake, ninja, MPI, Gmsh, SU2, VTK).
- The user's `3d models/` folder holds Blender and GLB models of F1 cars and aircraft, plus earlier OpenFOAM scripts: realistic future test geometry (read-only).

### Problems encountered
- None so far.

### Tests performed
- None yet (no code).

### Remaining work
- Everything after research. See `NEXT_SESSION.md`.

---

## Session 2 — 2026-11-11, 01:00–02:00 CET (resumed after the 5-hour limit)

### Work completed
- Found that the first research workflow had been cut off by the usage limit with no results.
- Verified current versions from primary sources: SU2 8.6.0, Gmsh 4.15.2, VTK 9.7.2.
- Wrote `Documentation/ARCHITECTURE.md`, `DECISIONS.md`, `ROADMAP.md`.
- Wrote the AeroCore foundation: `aerocore.h`, `common`, `physics`, `model`, `render`, glue, tests.
- Launched the toolchain workflow (SU2, Gmsh recipes, VTK, tracer).

### Important discoveries
- Ninja fails on the T7 with "Operation not permitted"; switched CMake to Unix Makefiles.
- Programs built locally cannot open existing files or rename on the T7.

### Problems encountered
- The stalled research workflow was not stopped. It retried after every limit reset through the
  night and consumed a large part of the weekly allowance for nothing. **Lesson: stop stalled
  workflows explicitly.**

---

## Session 3 — 2026-11-11, from 11:00 CET

### Work completed
- Toolchain results reviewed: VTK built and smoke-tested; Gmsh installed with tested recipes;
  SU2 not installed by the agent (official binary is x86_64; agents are refused permission to
  run downloaded binaries and external build scripts).
- Built SU2 8.6.0 for arm64 from source in a scratch directory (serial, no MPI, no AD) and
  installed `SU2_CFD` to `Solvers/su2/bin`.
- **Ran the first real simulation** (wing, 30 m/s, 5°, inviscid): CL 0.305, CD −0.0072, 40
  iterations, 8.9 s. Results in `Validation/runs/tracer-euler/`.
- Produced a tiny real case as unit-test data (`Source/Core/tests/data/su2-tiny`).
- Started a four-level mesh refinement study and four parallel core-module agents.
- Core: `--tree` option for parallel build trees, internal-disk test staging, `tools` helper,
  geometry interface header, `remeshSurface` mesh setting, `volmesh` module slot.
- Graphify upgraded to 0.9.106; code graph built in `graphify-out/` (no LLM cost).

### Important discoveries
- The file-access denial applies to every ad-hoc-signed program touching the T7, inside or
  outside Claude's sandbox; Apple-signed and Developer-ID-signed programs are unaffected.
  No code-signing identity exists on the machine.
- SU2 8.6.0 only builds when the build directory is inside the source root.
- Draft-mesh inviscid drag is unphysical (negative); lift is within ~10 % of theory.
- Gmsh loses a sharp trailing edge unless the STL is split into patches along sharp edges;
  a leaky STL is meshed silently (wrong mesh, exit code 0).

### Problems encountered
- The permission classifier refused installing Graphify's post-commit hook and CLAUDE.md
  section ("unauthorized persistence"). Left for the user to decide.

### Tests performed
- Core unit tests: 4/4 suites pass. Manual end-to-end pipeline run (above).

### Remaining work
- Integrate the four modules, then `results`, CLI, and the app. See `NEXT_SESSION.md`.

---

## Session 4 — 2026-11-11, 17:30–17:50 CET (short; resumed after another limit)

### Work completed
- Mesh refinement study finished (196k → 3.45M cells); written up in `Documentation/VALIDATION.md`.
- Module specifications saved in the repository as a sequential workflow
  (`Scripts/workflows/core-modules.workflow.js`); handover rewritten with usage rules.

### Important discoveries
- Lift is mesh-converged to ~3 %; drag is not converged at 3.45M cells.
- Solver cost model: ~1.1 µs per cell-iteration, 160 MB + 1.5 MB per thousand cells.
- Resuming this ~600k-token conversation cost ~60 % of a 5-hour window on its own.

### Problems encountered
- The four module agents were cut off by the limit before writing code. Nothing to recover.

### Remaining work
- Everything in `NEXT_SESSION.md` section 7, starting with the four modules one at a time.

## Session 5 — 2026-11-11, 19:15–19:45 CET (implementing session, Opus 5.5; stopped at the usage gate)

### Work completed
- Usage gate at the start: 5-hour window 83 % used (resets 22:00 CET). The smallest module needs
  35–40 % with margin, so no module task was started.
- With the user's OK: `graphify hook install` (post-commit, post-checkout, post-merge and
  post-rewrite hooks rebuild the code graph; a `graph.json` merge driver, hence `.gitattributes`)
  and Graphify's `## graphify` section appended to `CLAUDE.md` from its own template.

### Important discoveries
- `graphify claude install` gets `EPERM` reading `CLAUDE.md` on the T7, although the same uv
  Python created the git hooks there (D-012 pattern; not investigated further).
- That command also installs a PreToolUse hook (`graphify hook-guard` before every Bash, Grep,
  Read and Glob call). Installed after the user's second OK, with Graphify's own installer
  function; it works (advisory text, 1.6 s cold) and fired live in this session.
- `graphify update .` is killed with exit 137 and no output; the hook-triggered rebuild dies the
  same way. The graph is stale. Stopped after two attempts.
- A session here starts at about 150k tokens before any work (plugins, connectors, skills).

### Remaining work
- Unchanged: `NEXT_SESSION.md` section 7, starting with the `solver` module.

## Session 6 — 2026-11-11 22:50 to 2026-11-12 CET (Opus 5.5, Ultracode; one usage-limit pause)

### Work completed
- Usage gate passed (5-hour window 3 %). Graphify integration already installed: not asked again.
- Baseline: `Scripts/build-core.sh` 100 % of 4 suites.
- Task 1 of the queue, the `solver` module, implemented directly from the `SOLVER` specification:
  `src/solver/` (su2_config, run, history, status, forces), `src/api/api_solver.cpp`, 35 doctest cases
  against the real tiny SU2 run; full build 100 % of 5 suites. Report: `Documentation/reports/core-solver.md`.
- Commits: `b393af0` (module, checkpoint before the review), `31ce7d3` (tests from the review),
  `52235cc` (fixes from the review), `fcf5d84` (D-015, report).
- Ultracode review workflow, four lenses. The first run hit the 5-hour limit after 18 minutes; only
  the tests lens reported (10 test gaps, all closed). The other three lenses, rerun time-boxed,
  found 16 problems, all fixed. The main one, found by all three: verdicts used the specification's
  residual measure (first minus latest) and a coefficient window reaching into the start-up
  transient, so both real runs were labelled NOT converged although SU2 met its stop criterion.
  New decision D-015. Solver suite now 40 cases, 3888 assertions; full build 100 % of 5 suites.

### Important discoveries
- `graphify query` fails with `EPERM` reading `graphify-out/graph.json`: the graph cannot be used
  from a session at all (D-012 pattern).
- SU2 facts from its source: `relrms` is measured from the running maximum; the two `Time(sec)`
  columns are per-iteration time and its running average; incompressible runs derive AOA and sideslip
  from `INC_VELOCITY_INIT` (β = atan(Vy/Vx)).
- The template option list used by the specification's test missed 91 options written `NAME = value`.
- Four max-effort review agents used 75 % of a 5-hour window in 18 minutes.

### Remaining work
- `NEXT_SESSION.md` section 7: the `volmesh` module next, in a fresh session.

## Session 7 — 2026-11-12, 08:55–10:00 CET (Opus 5.5, max effort; advisor Fable from 09:40)

### Work completed
- Usage gate passed (5-hour window 13 %, weekly 76 %). Baseline: `Scripts/build-core.sh` 100 % of 5 suites.
- Queue task 2, the `volmesh` module, implemented directly from the `VOLMESH` specification:
  `src/volmesh/` (su2_mesh, mesh_topology, quality, mesh_report, mesh_render), `src/api/api_volmesh.cpp`.
  Expected values for `tiny.su2` from an independent Python computation (`tests/volmesh/reference_values.py`).
  C glue smoke-tested through `libAeroCore.dylib` with `ctypes` under `/usr/bin/python3`. Commit `83f84ed`.
- Real meshes run through the report (copies on the internal disk): the leaky mesh is unusable, the
  tracer mesh acceptable (-0.23 % wall volume), a 220k-prism boundary-layer mesh has 0 inverted cells,
  the 2D mesh fails only on its marker name `airfoil`.
- Review by two agents (specification + mutation testing; correctness hunt), then three fix tiers:
  `b075ec6` (UTF-8-safe issue messages, SU2-safe marker names, duplicate marker faces, hex floats,
  exact reserve, slice normal scaling), `c39def6` (tests for all 22 surviving mutants), `b22dbef`
  (files SU2 would misread are flagged). Final: 32 cases, 15,524 assertions; full build 100 % of 6 suites.

### Important discoveries
- The wall-volume leak check works only with faces oriented by their cells: the leaky mesh's wall
  faces, summed in file orientation, enclose 0.32587 (0.24 % off), but all 24,187 lie between two cells.
- The specification's 2 % leak tolerance flags the correct coarse tiny mesh (-2.49 %).
- SU2's mesh reader finds keywords as `NAME=` and cuts them off by length, reads block lines without
  skipping any, and deletes spaces from marker names (`CSU2ASCIIMeshReaderBase.cpp` 84-440): the
  specification's leniency (spaces around `=`, comment lines anywhere) produces files SU2 misreads.
- `/advisor Fable 5.2` is refused; `/advisor fable` works.

### Remaining work
- `NEXT_SESSION.md` section 7: `domain` + `meshing` next, in a fresh session; volmesh questions in section 4.

## Session 8 — 2026-11-12, 13:00–14:45 CET (Opus 5.5, max effort; advisor Fable; resumed after a compaction)

### Work completed
- Usage gate: 5-hour window reset (0 %), weekly about 90 %; the user asked to go ahead. Baseline:
  `Scripts/build-core.sh` 100 % of 6 suites.
- Queue task 3 from the `MESHING` specification, without a review. `domain` (box, reference values,
  blockage, box edges) and a CMake rule for glue that needs unbuilt modules (`AERO_API_NEEDS_<module>`,
  object library `aero_api_pending`, module list only names linked glue): commit `b6ac731`.
  `meshing` (plan, generated Gmsh script, estimate, log events, job preparation): commit `e405162`.
  46 test cases, 2,060 assertions; full build 100 % of 8 suites.
- Manual Gmsh run of the generated script on the tracer wing (advisor's call; the specification forbids
  running Gmsh in module work and tests): remesh path 189,345 tetrahedra, volmesh verdict acceptable
  (-0.22 % wall volume); kept-triangles path meshes but poorly (1.67 % of cells below 0.1). Evidence in
  `Validation/runs/meshing-check/`. Report `Documentation/reports/core-meshing.md`; `aerocore.h` comments
  for domain, estimate, prepare and log events made precise.

### Important discoveries
- The specified cost estimate double counts the wake: gmsh.md's "8-9 tets per wall triangle" is total
  over wall triangles with the recipe's wake inside. Like for like it gave 1.8–2.3x the measured sweep;
  without the wake term 0.84–1.13x on all seven rows.
- The domain glue would have broken the dylib link: it calls geometry functions that do not exist yet.
- Gmsh's own help: `General.AbortOnError` 3 = throw always, 4 = exit; 3 is the value with run evidence.

### Remaining work
- Weekly allowance 96 %: nothing until the reset (2026-11-16 20:00 CET). Then the `geometry` module,
  then integration (the domain and meshing glue has never run). Questions in `NEXT_SESSION.md` section 4.

## Session 9 — 2026-11-16, 19:50–20:45 CET (Opus 5.5, max effort; no advisor; resumed after a compaction)

### Work completed
- Usage gate after the weekly reset: 5-hour window 13 %, weekly 2 %. Baseline `Scripts/build-core.sh`
  100 % of 8 suites. Graphify used for lookups (`graphify query` works again).
- Queue task 4 from the `GEOMETRY` specification, without a review: loading (VTK readers for STL, OBJ,
  PLY, glTF, GLB; own welding with the tolerance and moved positions recorded), validation, render meshes,
  placed bounds, silhouette areas, STL export with feature patches, C glue. 34 doctest cases, 850
  assertions. Full build 100 % of 9 suites; the domain and meshing glue is linked (39 exports). Commit
  `839ca0f`, then the report `Documentation/reports/core-geometry.md` and this handover.
- First run of the geometry, domain and meshing glue through `ctypes`: four real wing STLs validated (the
  leaky one refused with "5 open edges"); tracer wing → domain → estimate → `aero_meshing_prepare` → Gmsh
  (1.8 s) → `aero_meshing_report_json` acceptable, 91,622 cells; the trailing edge kept exactly (101 wall
  nodes on x = 1, z = 0). Scripts and evidence: `Validation/runs/geometry-check/`.

### Important discoveries
- The core's own patches, found from the single-solid `wing.stl`, match the hand-split `wing_split.stl`
  (upper, lower, two tips) and Gmsh keeps the trailing edge with them.
- `vtkSTLReader`'s default merging drops triangles whose merged corners coincide (tested); the loader turns
  it off and welds itself. `vtkGLTFReader` applies node transforms (tested for .gltf and .glb).
- The rasterised silhouette is exact for outlines on cell borders but off by up to +-1.6 % for thin ones
  (wing frontal area: -0.70 % on the tracer wing). Documented; a question for the lead.
- The estimate gave 0.84 of the cells Gmsh produced for the default case, the low end of its band.

### Remaining work
- The conversation ended at 363k tokens: next task in a fresh session. Integration, solver half (SU2
  through the C API), then a written specification and implementation of `results`. Questions in
  `NEXT_SESSION.md` section 4 (item 10 new).
- Addendum 20:45-21:10 CET: the user answered the three geometry questions (D-016). Silhouette areas now use
  4096 row lines with exact interval unions (tracer wing frontal area 0.479913, was -0.70 %); the export without
  patches is a full-precision ASCII STL (no binary); VTK reader warnings are info issues. 36 cases, 863
  assertions; full build 100 % of 9 suites. Found: a glTF with a missing texture image fails to load.
- Addendum 21:20 CET: the user chose to load glTF files with missing textures. The glTF reader is now a
  subclass with image loading off; a reader warning counts the images not read. 37 cases, 872 assertions;
  full build 100 % of 9 suites.

## Session 10 — 2026-11-17, 00:30–01:00 CET (Opus 5.5, max effort; Ultracode on, no workflow; advisor not consulted)

### Work completed
- Usage gate: 5-hour window 83 % (reset in 25 min), weekly 11 %; the user asked to start anyway. Baseline
  `Scripts/build-core.sh` 100 % of 9 suites.
- Queue task 5, integration, solver half: `Validation/tools/smoke_solver.py` drives load → validate → domain →
  `aero_meshing_prepare` → Gmsh job → mesh report → `aero_solver_prepare` → SU2 job (history and status polled while
  it runs) → status, forces through `ctypes`, running both jobs from their job specs as a host would. SU2 converged in
  37 iterations (5.2 s); CL 0.2975 against the tracer bullet's 0.3052 (−2.5 %). 39 error-path checks. Report
  `Documentation/reports/core-integration.md`; V-2 in `Documentation/VALIDATION.md`. No core code changed.

### Important discoveries
- In "auto" reference mode the host must copy `aero_domain_json`'s reference into the case; the core does not check.
  The first run skipped it and got CL 1.2189 (normalised by 1 m²) with nothing flagging it.
- Gmsh gives a different mesh on every run of the same script, also single-threaded; SU2 is repeatable. Seven meshes
  of one case: CL 0.280–0.308 (±5 %).
- A VTK pipeline (executive) error still reaches stderr; the Gmsh job captures into Gmsh's own `-log` file.

### Remaining work
- Lead decisions on `NEXT_SESSION.md` section 4 items 11–14; then the `results` specification and module.

### Session 10, second part — 01:05–01:50 CET (after the 5-hour reset; advisor tool from about 01:30, backed by Opus 5.5 until the next compaction or /clear, per the command's output; Fable after that)
- The user continued in this conversation (Remote Control). `/advisor` with a whole message as its argument is
  refused; `/advisor fable` alone worked.
- `results` specification: facts checked on su2-tiny, the 3-D wing run and the tracer run, and in SU2's source
  (non-dimensional output, Cp integration equal to SU2's nine totals, Bernoulli broken near walls: V-3). Draft
  committed (`dd06faf`), then a two-agent review (Fable design, 15 findings; Sonnet fact check, 58 verified, 6
  findings), all 21 applied: two implementation stages with tagged tests, wall quantities surface-only, own
  vorticity/Q array names, per-component orientation with a closedness check, friction as coefficients, sideslip
  note, squared locator tolerance, explicit stream-tracer limits. Commit `6757353`.
- The wing fixture is pinned in `tests/data/results/wing-draft/` (a rerun would give a different mesh, V-2).
- Cost: the review took about 40 % of a 5-hour window (10 % to 50 %).
- Remaining: items 11–14 for the user; `results` stage A in a fresh session.

## Session 11 — 2026-11-17, 07:25–08:00 CET (Opus 5.5, max effort; Ultracode on but no workflow, as the user asked; advisor Fable)

### Work completed
- Start-of-session checks: documents read, tree clean on `develop`, drive/space/toolchain checked by hand
  (`Scripts/doctor.sh` does not exist, item 5), baseline `Scripts/build-core.sh` 9/9 suites, 0 warnings.
- `results` stage A in four checkpoints, each built, tested and committed: item 1 open (`0f63b61`), item 2 fields
  (`e34dbdd`), items 4, 9, 3 wall orientation, forces, info (`6c89047`), item 10 C glue (`b669ee6`). 34 doctest
  cases, 25,826 assertions; full build 10/10 suites; through the dylib with `ctypes` the pinned wing gives SU2's CL,
  CD and CMy exactly. Report `Documentation/reports/core-results.md`.

- Advisor review before "done": timestamps and test counts in the handover corrected, reversed components'
  render triangles flipped to match their normals, two tests added (`91eb063`). One read-only review agent (Sonnet):
  no physics bug; three confirmed small findings fixed and six weak tests strengthened; three items parked.

### Important discoveries
- VTK's XML parse errors arrive on the reader's internal parser object; the executive repeats every failure with a
  dump of the pipeline request (dropped from messages when the reader explained it).
- SU2 builds a wall node's dual face from vertex, edge midpoints and cell centroid; for triangles that is the
  one-third rule of F4, for quadrilaterals it is not the split-into-triangles rule (used here).
- tiny's total-pressure coefficient reaches 1.515 (40 volume and 20 wall nodes above 1.02).

### Cost
- Implementation about 20 % of a 5-hour window (7 % to 27 %); advisor fixes, one Sonnet review (18 tool calls,
  228k subagent tokens) and its fixes another 10 % (27 % to 37 %). Weekly 21 % to 25 %, Fable 9 % unchanged; the
  conversation reached about 420k tokens.

### Remaining work
- `results` stage B; items 11-14 of `NEXT_SESSION.md` section 4 wait for the user.

## Session 11, second part — 2026-11-17, after 08:00 to 08:44 CET (first stage B commit 08:19) (same conversation, compacted once; Opus 5.5, max effort; no workflow, as the user asked; advisor Fable)

### Work completed
- `results` stage B in five checkpoints, each built, tested and committed: item 2 [B] the core's vorticity and
  Q-criterion (`c84104b`), items 5, 7, 8 slice, isosurface, probe (`e31b743`), item 6 streamlines (`1c5d71f`), item 12
  opt-in timings (`c3aaaa8`), then the report and handover. `test_results`: 50 cases run, 43,691 assertions, 0
  stderr lines, 1 opt-in timing case skipped; full build 10/10 suites. Every new call checked through the installed
  dylib with `ctypes` on su2-tiny.
- `parse_json` (common) maps nlohmann's number overflow (`1e999`) to `AERO_ERR_INVALID_JSON`; it escaped before.

### Important discoveries
- `vtkStreamTracer` drops the step that would leave the volume: a line ends up to half a cell length short of the
  boundary (0.0206 m on the unit cube at 10 and 20 cells a side; the last time 2.6 % short at 10 cells). The
  specification's 1 % end-time test cannot pass without about 100 cells a side; the tests check time = distance /
  speed at every vertex and the half-cell bound instead (`core-results.md`, deviation 11; accepted for now, D-017).
- `SeedIds` is cell data indexing the source points, so seed order is the caller's; "both" gives two lines a seed.
- doctest's `Approx(v).epsilon(e)` adds a scale of 1 to the magnitude: a "1 %" check passed at 2.6 % off. Use
  explicit bounds for relative tolerances on small values.
- Timings on about a million tetrahedra (file just written, warm cache): open 0.38 s, slice 6 ms, isosurface 5 ms,
  40 streamlines 0.11 s, 100 probes 0.10 s.

### Cost
- 5-hour window: 37 % at the start, 43 % after items 2, 5, 7 and 8, 52 % after item 6, 58 % after timings, docs
  and the advisor's checks. Weekly 25 % to 28 %, Fable 9 % unchanged. No review agent.
- After the compaction the streamline code was first written from the summary; the advisor's closing check had the
  `RESULTS` text re-read: it matched, except one missing case (every seed inside the body), now added.

### Remaining work
- The CLI, then the Swift app. Items 11-14 of `NEXT_SESSION.md` section 4 wait for the user.
- Addendum 08:44 CET: the user accepted deviation 11 (where a streamline ends) "as is for now": D-017. Documents only;
  no code changed.

## Session 11, third part — 2026-11-17, 08:45 to 09:05 CET (same conversation; no workflow, as asked earlier; advisor Fable)

### Work completed
- The user accepted deviation 11 for now (D-017), then asked to start the CLI.
- CLI specification (`CLI` in `Scripts/workflows/core-modules.workflow.js`), reviewed by the advisor and revised;
  D-018 (the CLI runs from a staged copy on the internal disk).
- CLI stage A (`18946d4`): every command that starts no engine, `test_cli` (6 cases, static copy of the core), the
  launcher `Scripts/aerotrace.sh`; full build 11/11 suites. Report `Documentation/reports/core-cli.md`.

### Important discoveries
- An ad-hoc-signed program cannot even load `libAeroCore.dylib` from the T7 (dyld errno 1); a staged copy runs.
- The core's IO messages carry no errno, so the CLI opens each path itself to give the D-012 hint.

### Cost
- 5-hour window 61 % to about 78 %; weekly 28 % to 30 %. Stopped at the checkpoint because the conversation's context
  reached 91 % (compaction at 93 %).

### Remaining work
- CLI stage B (`NEXT_SESSION.md` section 7); items 11-14 of section 4 wait for the user.


## Session 11, fourth part — 2026-11-17, 09:10 to 09:25 CET (after a compaction; no workflow, as asked earlier)

### Work completed
- CLI stage B item 7 (`83d97ef`): `cli/process.cpp`, `run_job`: fork/exec with the engine in its own process group,
  stdout and stderr into the job's log, 200 ms polling, SIGINT/SIGTERM forwarded as SIGTERM (SIGKILL after a second
  signal or 10 s), a failed start reported through a close-on-exec pipe as exit 3. `tests/cli/test_process.cpp`:
  4 cases with `/bin/sh` scripts (exit code, signal, log, working directory, environment, missing executable or
  directory, stop forwarding to the whole group), 24 assertions. Full build 11/11 suites.

### Important discoveries
- A test binary run by hand uses `Build/core/Release/test-tmp` on the T7 and fails with EPERM (D-012); set
  `AERO_TEST_TMP_DIR` to a directory on the internal disk, as `Scripts/build-core.sh` does.

### Cost
- 5-hour window 82 % to 88 %; weekly 31 % to 32 %. Stopped below 15 % left, as agreed. No advisor call this part
  (the reviewed specification was followed); `cli/process.cpp` is unreviewed.

### Remaining work
- CLI stage B item 8 (`mesh run`, `solve run`, `run`) and the end-to-end test (`NEXT_SESSION.md` section 7, item 2);
  items 11-14 of section 4 wait for the user.

## Session 11, fifth part — 2026-11-17, 12:10 to 12:55 CET (same conversation, after the 5-hour window reset)

### Work completed
- The advisor reviewed `run_job` and the item 8 plan before coding (non-throwing progress callbacks, absolute job
  paths, exit codes decided from the job result, best-effort follow-up calls, the cross-check on the copied case).
- CLI stage B item 8 (`6402cb7`): `cli/pipelines.cpp` with `mesh run`, `solve run` and `run`; `job_from_json` makes
  the working directory absolute; the helpers shared with `commands.cpp` moved to `internal.hpp`. `test_cli`: a
  failing engine (`/usr/bin/false`) gives exit 3 with the document, an open box stops `run` at "geometry";
  11 cases, 234 assertions. Full build 11/11 suites.
- `Scripts/cli-e2e.sh`: `mesh run`, `solve run`, `run` and a SIGINT stop through the launcher on the tracer wing.
  Three attempts: 16/16, 15/16, 16/16. CL 0.296931/0.286469, 0.281660/0.283796, 0.287796/0.299001 (`solve run`/`run`);
  cross-check within 5e-7 of SU2 every time.

### Important discoveries
- The staged (unsigned) CLI can start Apple's Python with Gmsh's wrapper on the T7.
- SU2 exits with code 0 after SIGTERM.
- The [B] criterion "CL within 5 % of 0.2975" is as wide as the mesh-to-mesh scatter (V-2) and failed once
  (CL 0.2817): `NEXT_SESSION.md` section 4, item 16.

- One read-only review agent (Sonnet; a four-agent workflow was refused by the permission check): 5 findings, all
  confirmed; 4 fixed in `cd21d7a` (relative executable, stop between steps of `run`, SIGHUP/SIGQUIT, a stop during
  the start, SIGCHLD), 1 documented (processes an engine leaves behind). `test_cli` 13 cases, 246 assertions.
- A fourth end-to-end attempt: 14/16, CL 0.274381 (`solve run`) and 0.278012 (`run`), both more than 5 % low.
- The advisor's closing check: the SIGHUP fix overrode `nohup`; fixed (an ignored SIGHUP stays ignored) and checked
  through the launcher. The CLI's `config.cfg` equals session 10's; `domain.geo` differs only in Gmsh's thread count
  (8 against 4); SU2 gives CL 0.278012 twice on one mesh. A fifth attempt: 16/16 (CL 0.289098, 0.294266).
- `ROADMAP.md` M2 brought up to date (its module lines still showed ⬜/🚧); M2 marked done, decisions open.

### Cost
- 5-hour window 5 % to about 47 %; weekly 34 % to about 40 %. Context near its limit at the end.

### Remaining work
- M3 (the application shell); items 11–14 and 16 of `NEXT_SESSION.md` section 4 wait for the user.

## Session 11, addendum 12:43 CET — Gmsh threads (the user asked to test 4 threads first)
- Five `Scripts/cli-e2e.sh` attempts with `AEROTRACE_JOBS=4`: 16, 16, 16, 16 and 15 of 16 checks. Ten CL values
  0.2812–0.2991, mean 0.2926, σ 0.0050, one more than 5 % low; the 8-thread attempts: mean 0.2871, σ 0.0080, three
  low. Difference +0.0055, t ≈ 1.84: suggestive, not proven. No code changed; `NEXT_SESSION.md` item 16 updated.
- The user chose 4 threads: `Scripts/aerotrace.sh` defaults to `"threads": 4` (D-019). First run after the change:
  15 of 16 checks, CL 0.2919 and 0.2766 (7 % low): with 4 threads 2 of 12 CL values are more than 5 % low.

## Session 11, sixth part, 13:05–13:40 CET — Gmsh repeatability (item 12; the user: "solve this issue")
- Gmsh 4.15.2 tested one setting at a time on the draft script (V-2, "Troubleshooting"): the recipe's Frontal-Delaunay,
  Delaunay, `Mesh.Reproducible = 1`, MeshAdapt, HXT, classic 3-D Delaunay, `Mesh.Optimize = 0`, 1 or 4 threads. Nothing
  repeats reliably; MeshAdapt plus classic Delaunay on 1 thread repeated twice at draft and not at balanced. ASLR off
  (`posix_spawn` 0x100) does not make heap addresses repeat. The same wall plus the same thread count gave the same
  volume and identical CL twice; surface and volume both move CL by percent. Balanced preset: CL 0.2987–0.3147
  (3 runs). Tools: `Validation/tools/gmsh-repeat/`; raw outputs `Validation/runs/gmsh-repeatability/` (git-ignored).
- The user chose: keep and reuse meshes, 10 % end-to-end check (D-020). `Scripts/cli-e2e.sh` now solves twice on one
  mesh (identical coefficients required): 17/17.

## Session 12, 2026-11-17 17:10– CET — M3, the application shell (scheduled run "aerotrace-m3-start", then the user live)
- Probe (`Temporary/xcode-probe/`, git-ignored): xcodebuild builds with DerivedData on the T7; hostless test bundles
  run from the T7 and may use it; app-hosted tests cannot load; the ad-hoc app lists T7 folders but cannot read T7
  files. Mesh preparation is deterministic and does not change with α, β or speed. `Documentation/reports/app-shell.md`
  section 1; D-021, D-022 (corrects D-020's consequence).
- Specification `Documentation/reports/app-shell.md`, reviewed by the advisor (access must be checked by reading;
  degraded mode; AppModel into the package; build the untested slice first; no workflow). Commits `e93ee33`, `078563c`.
- Build slice `4b4fd54`: `Source/App/AeroTrace.xcodeproj`, package `AeroTraceKit`, embedded `libAeroCore.0.dylib`,
  `Scripts/build-app.sh` (package tests from the T7, app build, staged `--self-test`): passes.
- AeroModel + AeroServices `6708e2e`: 39 package tests pass.
- Usage: 5-hour window 0 % → 31 % by 17:47; weekly 47 % → 51 %. No workflow, no subagent (the task said to write the
  code directly; the user's switch to Ultracode came after the task was set, and the last spec workflow cost ~40 %).
- AppModel (`af80ae5`, 46 tests), SwiftUI views, full self-test, `Scripts/run-app.sh` (`82a775e`). The user reported
  that AeroTrace would not open. The only crash report (17:38, `DYLD Library missing`) was this session's own run of
  the T7 build, so the user's attempt is not diagnosed. `build-app.sh` now registers the staged copy with
  LaunchServices instead of the T7 build; `run-app.sh` opens it. The access check
  had sampled a readable `.DS_Store` on the T7 and left its probe file: it now samples ordinary files first and clears
  a leftover probe. 47 package tests, self-test 8/8. Report: `app-shell.md` section 13.
- Usage at 17:58: 5-hour window 37 %, weekly 52 %. One read-only review agent (Sonnet) launched at the end.
- Review agent (Sonnet, read-only): 10 findings, 8 fixed with tests (48 package tests, self-test 8/8), 3 open and
  listed in `app-shell.md` section 13. Usage at 18:10: 5-hour window about 40 %, weekly 52 %.
- With the user, 18:15-18:57: the staged app started from `Scripts/run-app.sh` (the user's run) and refused the T7
  and `/Users/theodor` as workspace. The user made a free Apple Development certificate (Xcode, Accounts) and
  installed Apple's WWDR G3 intermediate; a copy signed with it (team Z3735KU4X3) was refused exactly like the ad-hoc
  build.
- Cause found in the system log and F-Secure's rule files: F-Secure DeepGuard (`fscxfenced`, part of F-Secure Mac
  Protection) blocks programs it has no reputation for: reading and writing under `/Volumes/`, changing or removing
  under `/Users/`; the temp folder and file creation are not watched. This is the restriction of D-012; macOS and
  signing are not involved (D-023; pointers in D-012, D-018, D-021). Every workaround stays. Changing DeepGuard is the
  user's decision; D-023 gives the narrowest rule and the confirming test.
- The app names DeepGuard as the likely cause when it refuses a folder and DeepGuard is installed (detection injected,
  so tests do not depend on the Mac); script comments and state documents give the new cause. 48 package tests,
  self-test 8/8. Usage at 18:57: 5-hour window 65 %, weekly 56 %.
- Follow-up (19:00): the CLI's EPERM hint and the core test comments name DeepGuard (D-023); D-023 and PROJECT_STATE
  now claim only what the log shows (a Security Cloud verdict was logged for the probe app alone; why CMake passes was
  not looked up). `Scripts/build-core.sh`: 11/11 suites pass, the known linker warning only.
- 19:27-19:30: the user added a DeepGuard rule for the staged app (process prefix `…/aerotrace-app/AeroTrace.app/`,
  path prefix the T7 workspace, `rwc`, no hash). Confirming test: self-test 8/8 inside `Temporary/rule-check/`,
  workspace "Ready", no block; the same with a Release binary staged at the same path; Debug restaged and passing.
  D-023 records it. The app's stored workspace is still `/Users/theodor` (the user's earlier choice). Usage at 19:30:
  5-hour window 70 %, weekly 56 %.
- 19:39: at the user's request, `defaults write local.aerotrace.AeroTrace storage.workspaceRoot` set to the T7 workspace
  (was `/Users/theodor`; the app was not running). An explicit value also covers launches without `AEROTRACE_ROOT`.
- 19:58: at the user's request: Theme setting (Appearance), a question before closing or quitting with an unsaved
  (failed) write, Show Project/Workspace in Finder, ⌘1-⌘7 sections. No menu items for features not built yet. 50
  package tests, self-test 8/8. Usage at 19:58: 5-hour window 77 %, weekly 57 %.

## Session 13, 2026-11-17 22:20– CET — M4 slice 1: geometry in the app (the user's task; no workflow, as asked)
- Start: documents read; `Scripts/doctor.sh` did not exist (NEXT_SESSION 4.5): written and committed; core 11/11 suites,
  `cli-e2e.sh` 17/17, `build-app.sh` 50 package tests and self-test 8/8. `graphify query` gets EPERM on `graph.json`.
  Usage: 5-hour window 3 %, weekly 58 %.
- Specification `Documentation/reports/app-geometry.md` (`0ac366b`), reviewed by the advisor: no Remove in this slice
  (the Trash of a T7 file lies outside the app's DeepGuard rule and `trashItem` never ran in the staged app), build
  order (a)-(d) with a commit each, a self-test run inside the workspace, the DeepGuard message promises only the
  workspace, the units row, D-024. The CLI does not read `case.geometry.file` (checked), so the convention is free.
- (a) `73b8c6b`: `checkGeometry` in the bridge, strict report parsing, self-test `geometry.coreCheck` (9/9).
- (b)+(c) `64d4891`: import, listing, check, Geometry section, menu item, case units/scale/axes and placed size; one
  fake-core bug (axis defaults) and one test arithmetic error fixed. 71 package tests; self-test 10/10, also with DIR in
  `Temporary/m4-selftest/` (no DeepGuard block). `graphify update .` killed (exit 137); hook rebuild: no topology change.
- Usage at 23:55: 5-hour window 25 %, weekly 60 %; the conversation's context was at 79 %, which set the pace.
- Checkpoint: D-024, `app-geometry.md` section 12, PROJECT_STATE, NEXT_SESSION.
- (d) `b307421`: glTF external buffers (folder import), self-test 11/11. One read-only review agent (Sonnet, 8
  findings): 7 fixed with 2 new tests (76 package tests, self-test 11/11); integers above 2^53 through `Double` noted.

## Session 14, 2026-11-18 00:20– CET — M4 slice 2: the Metal 3D view (the user's task; no workflow)

The user: continue with the Metal 3D view, check whether graphify can be enabled, then give a prompt-by-prompt plan of
all remaining work. Resumed after a compaction.

- graphify: its uv Python is refused every T7 file (EPERM, also outside Claude's sandbox) while Apple's python3 reads
  them: DeepGuard's pattern. Needs the user's DeepGuard rule; sessions grep meanwhile (`NEXT_SESSION.md` 4.2).
- Specification `Documentation/reports/app-viewport.md`; the advisor: probe Metal first, check with an asymmetric body
  and a non-identity placement, one draw path for window and self-test, load meshes per file, lazy wireframe.
- (a) `8b67111`: Metal probe in the self-test (Apple M4, no window, shader source compiled at run time, MSAA read back).
- (b)+(c) `136a61a`: package view data and camera (13 new tests: handedness, depth 0…1, fit, rays, edges, placement,
  stale load, picking); bridge render meshes, matrix and `CoreSurface` ray casts; `ViewportRenderer`; `ViewportCheck`
  with an L body in millimetres (front view pattern, box equal to the core's placed bounds, ray cast) and the open cube.
- (d) `8723295`: the view in the Geometry section with controls, legend and picked point.
- 89 package tests, self-test 13/13, no warnings. Interactive input not checked (no one at the Mac).
- `Documentation/PROMPT_PLAN.md`: the remaining work as prompts, placed against the 5-hour and weekly windows.
- Usage: 5-hour window 42 % to 62 %; weekly 63 % to 65 %.

## Session 15, 2026-11-18 00:55–01:25 CET — PROMPT_PLAN step P2: M4 close-out (the user's prompt; no workflow)

Start: 5-hour window 66 %, weekly 66 %. Start steps: doctor clean, core 11/11 suites. The prompt's placeholders were
unfilled; asked. Answers: findings none (session 14's report pasted: read as "not looked at the app yet"); item 11:
the user asked for an explanation, then chose (a); items 13 and 14: fix. Graphify still fails (EPERM, item 2); grep used.
- Specification `Documentation/reports/m4-closeout.md` (`499d9d4`); advisor: reorder (11 last, it changes the contract),
  merge components in `apply` not the view, confirm the refit, pin rotation order in a core test, item 11 design holes
  (mesh made in manual mode; area by current area kind), gate item 14 on a real mesh run, test every junk format.
- `8339456` rotation/translation editing: 91 package tests, self-test 13/13, core test pins X-then-Y order.
- `73a1ab0` item 13: STL/OBJ/PLY quiet; the STL reader reports nothing itself (message now plain); glTF/GLB leak via
  vtkLogger, left open (process-wide fix needs a decision).
- `fd18459` item 14: `gmsh-output.log`; cli-e2e 19/19 with two new checks (both logs hold "Done meshing 3D").
- `30ded13` D-025 (item 11a) with the reviewed design; code moved to P5 (window at 78 %, under the review's threshold).
End: 5-hour window about 80 %, weekly 68 %. Final tree: 91 package tests, self-test 13/13 (rebuilt after the core
changes, so the staged app has the new core). `graphify update .` gave no confirmable result (item 2). M4 not marked
done: the user's look (item 17) is still open.

## Session 16, 2026-11-18 04:20–07:40 CET — PROMPT_PLAN step P3: M5 specification and engine probe (scheduled run)

Scheduled run "aerotrace-p3-m5-spec-engine-probe"; nobody at the Mac. Model Opus 5.5; advisor available (twice).
Start: 5-hour window 3 %, weekly 69 %. The run's first tool calls (04:21) were interrupted and it was continued at
about 07:15 ("continue where you left off"): about three hours of pause. Start steps: doctor clean, core 11/11, app 91
package tests and self-test 13/13. graphify query: EPERM (item 2); grep used.
- `5f04300` engine probe `AeroTrace --probe-engines WORKSPACE PARENT` (headless, staged app) and the bridge's domain,
  meshing and solver calls. Run 07:19: project made by the app's model, wing imported; A (launcher scheme): Gmsh in the
  temp folder 91,664 cells acceptable, staged SU2 converged in 38 iterations, CL 0.2966; mesh kept through
  `CaseMeshStore` with `mesh-inputs.json`, run copied into the project, CL read back equal. B: Gmsh in the project works;
  SU2 in the project exits 1, one DeepGuard block (SU2_CFD, parent AeroTrace, operation 1, `config.cfg`).
- `664705a` specification draft `Documentation/reports/app-simulation.md` (P5-P8).
- Advisor: blocking: the draft's temp copy as `mesh_path` breaks D-025; probe the kept-mesh chain; mesh key needs the
  reference mode; SU2 outside the app bundle; orphaned engines; free space by mesh size; P1 dependency; evidence.
- `cd0d81e` probe step C (core prepares against the kept mesh, app replaces the link by a copy, SU2 in temp, moved
  into the project): passed; second run under `env -i` 07:25: all steps pass, CL 0.2887. Spec revised (section 11).
- Checkpoint: D-026; PROMPT_PLAN P3 ticked, P4 not needed; NEXT_SESSION item 2 corrected (graphify's Python blocks are
  logged), item 18 (M5 questions).
D-025's code skipped: context near 60 % after P3 (the run's condition). Temp probe folders removed; probe projects
kept in `Temporary/engine-probe/` (git-ignored). Advisor's final notes: D-026 marked as not yet seen by the user, its
mesh-key amendment made conditional on a P6 check, the unprobed run folder without `mesh.su2` listed as a risk.
End: 5-hour window 27 %, weekly 72 %, context 60 %. cli-e2e not run this session (no core change). graphify update:
exit 137 (item 2).

## Session 17, 2026-11-18 07:45–08:10 CET — PROMPT_PLAN step P5: M5 slice 1, the domain editor (the user's prompt; no workflow)

Start: 5-hour window 31 %, weekly 72 %, context 35 %. Start steps: doctor clean, core 11/11. graphify query: EPERM (item 2);
grep used. Advisor available.
- Specification `Documentation/reports/app-domain.md` (`0b9c027`); advisor: approved with four amendments (check every
  caller of solver prepare; the write-back only onto the bytes the domain came from, no alerts, terminates by tolerance;
  the box per view controller, not on the shared renderer; draw the box in the self-test). All applied.
- (a) `222f9b2` D-025 in the core: `check_auto_reference` (7 test cases); the CLI's solve-prepare test now gives its
  mesh a real `mesh-inputs.json`. 11/11. cli-e2e 18/19 (fresh mesh CL 0.2676, 10.06 % low, D-020; a new low), rerun 19/19.
- (b) `5ab0f64` AeroModel domain and reference types, `CaseJSONEdit`; real cube domain fixture from `aerotrace domain`.
- (c) `6935e02` AeroApp: domain per case in `checkGeometry`, grouped edits, auto write-back, Simulation case; 100 tests.
- (d) `c935c0c` Simulation section UI, domain box in the renderer, self-test `simulation.domainPreview` (first run 8 of
  12 edges: anti-aliasing lightens the colour, test changed to "green and blue well above red"; then 12 of 12).
  One package-test run failed in two older tests at `newProject`; the rerun passed; not chased. Self-test 14/14.
- The engine probe rerun was refused by the session's permission check (the staged app started outside
  `Scripts/run-app.sh`); not rerun. `graphify update .`: exit 137 (item 2).
End: see `NEXT_SESSION.md` section 0.

## Session 18, 2026-11-30 20:33–20:58 CET — PROMPT_PLAN step P6: M5 slice 2, meshing from the app (the user's prompt; no workflow)

Start: 5-hour window 11 %, weekly 2 %, context 36 %. Start steps: doctor clean, core 11/11, cli-e2e 19/19, build-app
(100 package tests, self-test 14/14). `graphify query` worked (EPERM on 2026-11-18).
- Engine probe rerun (the user's one exception, 20:35:48): all steps ok; A: converged in 38 iterations, CL 0.2812;
  **B.su2 (SU2 in the project) passed, no DeepGuard block logged** (refused in session 16). Evidence `Logs/engine-probe/probe3.json`.
- D-026's mesh-key check (CLI `mesh prepare`, auto vs manual at equal length: `domain.geo` identical; manual 2.0
  differs; auto with stored 2.0 identical; re-commit refused as already kept) → D-027.
- Specification `Documentation/reports/app-meshing.md` (`7fdbc6e` draft); advisor: eight amendments (real Gmsh in the
  self-test, orphans by PID + start time, key mode from `mesh-inputs.json`, the store's invariant, the length-2.0
  check, live progress from the capture log, `MeshingCore`, tell the user what changed) and the scope: (a)-(c) here.
- (a) `672c724` specification reviewed, D-027, probe record, NEXT_SESSION step list.
- (b) `41a70ae` mesh model: `MeshKey` schema 2 (mode from staged `mesh-inputs.json`), kept mesh needs
  `mesh-inputs.json`, `MeshCapabilities`, `CaseMeshSettings`, `CaseMeshChange`, `MeshReport`, `MeshEstimate` (real core
  fixtures: capabilities, the Balanced wing's report, the wing's estimate). One compile fix (`try` inside `&&`).
  111 package tests, self-test 14/14.
- (c) `6a5c335` engine runner: `EngineJob`, `ProcessEngineRunner` (SIGTERM, SIGKILL after the grace), `EngineJobRecord`
  (`job.json`, PID + kernel start time). Two test expectations fixed (8 arguments, not 9; Foundation's
  `resolvingSymlinksInPath` drops `/private`). 118 package tests, self-test 14/14. `graphify update .` exit 0 (worked
  again).
- Stopped after (c) at 69 % context, as the advisor's scope said (the threshold for (d) was 65 %). No review agent.
- After (c), the advisor's open point: `/usr/bin/python3` execs (same PID shows Xcode's Python, no children); SIGTERM
  stops Gmsh with nothing left. Docs corrected (times, usage, the P6 continuation prompt, `app-simulation.md` 5).
End: 5-hour window 30 %, weekly 4 %, context 71 % (measured 20:58).
- After the report, the user answered the new item-18 question: **yes**, the self-test meshes the draft wing with real
  Gmsh (step (f), `mesh.realGmsh`).

## Session 19, 2026-11-30 21:00–21:50 CET — PROMPT_PLAN step P6: M5 slice 2, step (d1) (the user pasted the handover; Ultracode on)

Start: 5-hour window 35 %, weekly 5 %, context 36 %. Start steps: doctor clean, core 11/11, cli-e2e 19/19, build-app
(118 package tests, self-test 14/14).
- Reading the code for (d) (runner, store, bridge, app model, model types, fakes): context 36 % to 53 %. (d) split:
  (d1) the package's meshing flow here, (d2) the bridge and the app model in the next session.
- Checked: `gmsh-run.py -version` prints `4.15.2` on stdout, nothing on stderr. Captured `aero_meshing_parse_output`
  from the real core through ctypes (Apple's Python, the installed dylib) on the probe's capture log (6 progress
  events) and on four test lines (a warning and an error).
- Advisor on the plan: commit A (package), then B (bridge, which moves to (d2) past about 63 %); docs before any
  review; review only at or below about 60 % of the window, with Sonnet reviewers; no `FakeEngineRunner` (`/bin/sh`
  jobs through the real runner); cancel before the start, a live `job.json`, a poll that ends on exit, lines split at
  newline bytes; check the version's stream first.
- (d1) `c8fb604`: 134 package tests (60 services, 38 model, 36 app), all passing on the first run; `build-app.sh` 134
  and self-test 14/14 (21:42). Context 69 % after (d1), so B moved to (d2) with the rest.
- Docs checkpoint `34ab672` before any review. Window 52 % (at or below the advisor's 60 %): a workflow of two
  read-only Sonnet reviewers on `c8fb604` (lifecycle/concurrency, specification/honesty; about 350k subagent tokens, 3
  minutes). Eight findings, all confirmed and fixed in `669e525` (`app-meshing.md` section 9). The new poll test was
  checked by mutation: with the poll loop disabled exactly `theLogIsReadWhileGmshRuns` fails. 140 package tests,
  `build-app.sh` self-test 14/14.
End: 5-hour window 65 %, weekly 9 %, context 83 % (measured about 21:50). Next: P6 step (d2), the bridge and the app
model's meshing state (`NEXT_SESSION.md` section 7), in a fresh session.

## Session 20, 2026-12-01 14:16– CET — PROMPT_PLAN step P6 continued: (d2), then (e) and (f) (the user: "continue with P6 now same chat but bigger context window"; the conversation of session 18, compacted, with a 1M context window)

Start: 5-hour window 29 %, weekly 22 %, context 21 % of 1M. Start steps: doctor clean, core 11/11, cli-e2e 19/19,
build-app (140 package tests, self-test 14/14). The rules of the P6 prompt still bind (no Workflow, at most one
read-only review agent at the end).
- Advisor on the (d2) plan: the estimate with its own failure; the job belongs to the app (close only cancels, the
  slot is freed when the run returns; stop and wait in openProject and removeCase; quit with .terminateLater); Mesh
  reads case.json from disk after queued edits; number edits take the values in effect inside the serialised edit;
  the running job's case is never an orphan; an honest fake core (resolve_presets, a case.mesh refusal); the wall
  preview last; two commits.
- (d2) part 1 `c5ebed2`: bridge calls, the estimate, the test core's meshing; new self-test check `mesh.bridge`. One
  package test failed on the first run: `anEngineThatIgnoresSIGTERMGetsSIGKILL` (session 18's), a race between SIGTERM
  and the shell's `trap` under the parallel tests' load (log kept: `Logs/session20-kit-test-fail1.log`); fixed (it
  waits for the shell's ready line). 142 package tests, self-test 15/15.
- (d2) part 2 `7ee186c`: the app model's meshing state (`AppMeshing.swift`), 11 model tests with /bin/sh jobs; all
  passed on the first run. 153 package tests, self-test 15/15 (14:36). Usage after (d2): 5-hour window 53 %, weekly 26 %,
  context 50 %.
- (e) and (f), built together, committed apart: `aefc6e0` the mesh report's nulls (the core writes null for quality
  without cells and for wall volumes it cannot compute; `MeshReport` required numbers: a defect of (b), found while
  writing the report view); `0e7b1ef` the Mesh group, kept meshes, wall preview and the questions before Gmsh stops;
  `fa5e818` the self-test with real Gmsh: `mesh.realGmsh` meshed the draft wing through the app model in
  `Temporary/self-test/` (Gmsh 4.15.2, 91,753 cells, acceptable, 0.8 s; reuse without Gmsh; manual mode a new mesh;
  the wall drawn, `viewport-mesh-wall.png`; project removed), `mesh.settingsAndReport`. All passed on the first run:
  153 package tests, self-test 17/17 (14:43); DeepGuard logged no block. P6 done. Usage: 5-hour window 65 %, weekly
  27 %, context 58 % (14:45).
- Advisor before calling P6 done: a skipped `mesh.realGmsh` looked like a pass (`build-app.sh` now prints SKIP and the
  check's detail, `a5af039`); unmeasured times in the docs replaced by measured ones; one read-only review agent at
  most. The review agent (Sonnet, about 168k tokens, 10 tool calls) found seven issues; fixed in `0d63321` (two
  tests). 155 package tests, self-test 17/17 with real Gmsh (14:53).
End: 5-hour window 77 %, weekly 29 %, context 63 % (14:54). Nothing pushed. P6 done; next the user's look at the app
(NEXT_SESSION item 17), then P7.

## Session 21, 2026-12-01 19:09–19:45 CET — the look at the app (NEXT_SESSION item 17), done by the session through computer use (the user: "I rather let you do it, run the commands and stuff")

Start: 5-hour window 7 %, weekly 30 %, context 22 % of 1M. Start steps: doctor clean, core 11/11, cli-e2e 19/19,
build-app (155 package tests, self-test 17/17; `mesh.realGmsh` 91,477 cells, 0.9 s).
- Staged app opened with `Scripts/run-app.sh`; the user granted AeroTrace to computer use twice (the second time with
  system shortcuts, for ⌘Q) and approved full-screen control four times; a fifth request found it still granted (the
  import panel's file list runs in another process; typing into number fields, pop-up menus and a real ⌘Q need it). New project `Projects/Mesh check.aerotrace`; `wing.stl` imported through Go to Folder.
- The user's six steps passed: Mesh ("Kept a new mesh: 91 927 cells, acceptable"), the wall (matches
  `viewport-mesh-wall.png` when zoomed in), reuse without Gmsh, growth rate 3 refused (case.json unchanged). Step 6's
  first try did not test the question: High quality meshed in 10.4 s (1,707,727 cells; estimate 29.7 s) before the late
  quit, so the app quit without asking (nothing ran). Redone with surface size 0,006 (Custom): Close Project during Gmsh
  asked "Stop it and close?", and a real ⌘Q asked "Stop it and quit?"; Stop and Quit: cancel 45 ms after the answer,
  Gmsh and the app gone together (watcher), `pgrep -fl gmsh-run.py` empty, no crash report.
- Advisor once (after the six steps): verify quit versus crash, report step 6 honestly, test number-field commits
  with Downstream 20, then Manual/Auto meshing; record, no fixes, ask the user. Done: Downstream "20" wrote 2.0 three
  times and then 20.0 three times, "10" wrote 1.0 three times and then 10.0 three times (log 18:34): number fields
  commit every keystroke that changes the number. Manual mode kept a second mesh, Auto reused the first; no orphan row
  after relaunch; orbit, zoom, Fit, views, Wireframe, picking on screen.
- Docs commit `20419e2`; then the advisor before calling it done found claims the transcript did not show: the
  histogram's bars (looked at: drawn as floating bars, a finding), Fit (checked), Cancel and Gmsh's output (not
  checked: moved to the user's list), the approval count, who resized the window (not observed), and log reads cut by
  `tail` (the full log showed the "2" before "20"). The window's minimum is 820 × 520 (`AeroTraceApp.swift:64`);
  900 × 572 was a remembered frame. Corrected in the second docs commit.
- Findings (`app-meshing.md` section 10, most important first): number-field commits; the layout of small windows
  (900 × 572); zoom anchored at the view centre; six-digit read-outs and comma-separated triples with decimal commas;
  the histogram's floating bars (low); Advanced ignores an accessibility press (low). Evidence:
  `Logs/app-look-20261201/` (screenshots, process watcher), `Logs/app/aerotrace-20261201.log`.
End: 5-hour window 39 %, weekly 34 %, context 48 % (19:44). No code changed. Next: the user's answer (fix
the findings before P7, or P7).

## Session 21, continued, 2026-12-01 19:50–20:15 CET — fixes for findings 1 and 2 (the user: "Yes, fix them first"; then "start with P7 … one P at a time")

Start: 5-hour window 39 %, weekly 34 %, context 48 %.
- Read the field and layout code; the advisor reviewed the design: an idempotent commit (Return, then an alert taking
  the focus), a typed value with Mesh clicked (a button does not take the focus on macOS), parse what format prints,
  measure the layout, one full-screen approval for the checks, no review agents for this diff.
- `0677edd`: `CaseNumberField` in `AeroTrace/UI/NumberField.swift` (draft, one write, `pending`, Escape, `FieldEdits`
  for Mesh), Geometry's Scale/Rotation/Translation on it, `NumberEntry` in AeroModel with five tests; minimum heights
  lowered, a compact 3D toolbar (`ViewThatFits`, a View menu), one-line legend and point. The first test run caught
  Foundation's parser reading "12abc" as 12; fixed with a character check. 160 package tests, self-test 17/17.
- Checked in the rebuilt app (full-screen control approved once; the window dragged to its real minimum 820 × 572):
  both sections fit; the log has one line per edit; a refused 0 reverts; Upstream written by a focus change; growth
  rate 1,25 typed and Mesh clicked: the edit (19:05:09.017) before "Mesh started" (19:05:09.218); Scale 0: one alert;
  Rotation Z 90: placed size swapped. Values, preset and the window frame put back (the frame through the app's
  `NSWindow Frame main` default, written while it was not running). Left: Geometry's status line without text at
  820 × 572. Evidence `Logs/app-look-20261201/20-…` to `25-…`.
End: 5-hour window about 66 %, weekly 37 %, context about 65 % (20:15). P7 not started: at this size every step of
this conversation re-reads over 600k tokens; P7 goes to a fresh session (NEXT_SESSION section 7).

## Session 22, 2026-12-01 20:10– CET — PROMPT_PLAN step P7: M5 slice 3, the flow, fluid and solver panels (started by session 21 at the user's request, a fresh session to keep usage down)

Start: 5-hour window **69 %**, above the task's 65 % stop line; the session asked, and the user chose "Start now
anyway" (stop new work at about 90 %, carry on after the reset at 00:00 CET). Weekly 38 %, context 19 % of 1M.
- Start steps: doctor clean; core 11/11; cli-e2e 19/19; the running AeroTrace quit through AppleScript (bundle id
  `local.aerotrace.AeroTrace`); build-app 160 package tests, self-test 17/17 (`mesh.realGmsh` 91,273 cells, 0.8 s).
- Read P7's entry, `app-simulation.md` section 6, the core's case model (`case.hpp`, `validate_case`,
  `capabilities_json`, `flow_state_to_json`) and the app's edit path (`AppModel.applyCaseChange`, `CaseJSONEdit`,
  `CaseValidation`, `SimulationView`, `MeshViews`, `NumberField`). Captured the real core's `case derived` and
  `case validate` (default case; RANS-SA at 40 m/s; 300 m/s) with `Scripts/aerotrace.sh`.
- Specification `Documentation/reports/app-flow-solver.md` (`6a2007b`). The advisor: holds, four amendments, all
  applied: the self-test's assertions checked on the real core first (manual 5 K gives the Mach error at
  `case.flow.speed`; a manual case with the derived values reproduces Mach and Reynolds exactly; validate itself fails
  on 1000.5 iterations), `NumberEntry` tests for large and tiny values in (b), fact 5 widened (the mesher reads no flow,
  fluid or solver key), two consequences written down.
Checkpoint (20:28): 5-hour window 82 %, weekly 40 %, context 34 %. Reading the code and the core cost about 10 % of the
window. Next: step (b).
- (b) `ca98492`: `AeroModel/CaseSettings.swift` (`CaseSetting` with each key's path, kind, label and group;
  `FluidMode`; `CaseSettings`; `CaseSettingsChange` merged along the paths; `FlowConditions` with `manualFluid`;
  `PhysicsOption`, `SolverCapabilities`), 7 tests; the `NumberEntry` round trips of 101,325, 1.7894e-5, 1e-5 and the
  sea-level density passed unchanged. 167 package tests, self-test 17/17. 5-hour window 82 % to 85 %.
- (c) `02b7526`: `CoreAccess.derivedCaseJSON` (`aero_case_derived_json`), the summary's settings and derived
  conditions, `changeCaseSettings` (flow and fluid refused by errors at either path), `setFluidMode` (Manual from the
  values in effect, derived inside the edit), `solverCapabilities`; `FakeCore` rules; 4 tests (one compile fix: `try`
  inside `&&` in `#expect`). 171 package tests, self-test 17/17. 5-hour window 85 % to 89 %.
Checkpoint (20:37): 5-hour window 89 %, weekly 41 %, context 40 %. Stopped new work at the user's 90 % line; step (d)
waits for the reset at 00:00 CET (the session waits in the background and carries on after it).
- After the reset (00:03 CET, window 8 %): (d) `UI/SolverViews.swift` and `simulation.flowFluidSolver` (one fix:
  `@MainActor` on the check's helpers). 171 package tests, self-test 18/18. P7 done headless; not looked at on screen.
  Also this session, at the user's request: CLAUDE.md gained the effort-by-task table, the advisor rule and when a
  review workflow (Ultracode) is worth it.

## Session 22, continued, 2026-12-02 00:09– CET — PROMPT_PLAN step P8: M5 slice 4, run, monitor and cancel (the user: "start with P8 now", in this session)

Start: 5-hour window 11 % (reset at 00:00), weekly 43 %, context 44 % of 1M. Effort max (CLAUDE.md: P8 runs SU2 and
moves run folders). Start checks: doctor clean, core 11/11, cli-e2e 19/19; `build-app.sh` green at 00:05 with no change since.
- Read the solver C API, `EngineProbe`, `EngineRunner`, `CaseMesher`, `MeshingCore`, `AppMeshing`. Captured the real
  core's solver status (converged; a SIGTERM-stopped run reads as `maxIterations`), history and forces (with notes) from
  the CLI check's runs; a run folder without `mesh.su2` still reads.
- Specification `Documentation/reports/app-solving.md` (`6363a93`). The advisor: sound, six gaps, all closed: the dead
  mesh path checked (the core reads `run-inputs.json` only when re-preparing); the owner's PID and start time in
  `run.json`; SU2's own 30 s kill grace; the Run's mesh stage sets `meshingJob`; **laminar and RANS-SA run in SU2**
  (5 iterations each, the first viscous runs here); hard self-test invariants, D-020's band on its own line; (h) required.
- (b) `d1f1ed2` model (5 tests, real outputs); (c) `abaa804` `CaseSolver`, staging and the move (8 tests with real
  `/bin/sh` jobs; one fix: the staged date compared within a second); (d) `7ef4ba0` the Run action, one slot,
  `meshingJob.forRun` (3 tests; one test fix); (e) `b7a2597` the Run and Runs groups with Swift Charts (no warnings);
  (f) `a3b6eef` the self-test with real SU2: converged in 38 iterations, CL 0.2997 (+0.8 %), 5.3 s with Gmsh, a real
  cancel answered SIGTERM in 0.1 s; (g) SU2 orphans (4 tests). 191 package tests, self-test 20/20.
Checkpoint (00:42): 5-hour window 41 %, weekly 47 %, context 71 %. Next: (h) the review.
- (g) `f1395b3` SU2 orphans. (h) `8a233b3`: one read-only review agent (max effort): no high-severity
  defect; one medium (a failed move not offered again until a relaunch) and four lows (a possibly false sentence for left
  runs, SU2 unseen after a failed `job.json` write, Remove Case and SU2 orphans, no re-scan of a running orphan): all
  fixed with 4 tests. 195 package tests, self-test 20/20 (CL 0.2962). **P8 done headless.**
- `c092ac9`: the advisor's check before calling P8 done: the freshness guard refused a Move right after Stop, so Remove
  Case failed; fixed (the guard only without a `job.json`), 2 tests; the documents' estimated times and percentages
  corrected from the commits and the usage tool. 197 package tests, self-test 20/20 (CL 0.2882).
End (01:12): 5-hour window 64 % (the review agent, its fixes and the advisor's check took 41 % to 64 %), weekly 50 %,
context about 78 %. P8 done headless. Next: the user's look at the Run group, then P9 in a fresh session.

## Session 23, 2026-12-02 07:25– CET — PROMPT_PLAN step P9: M6 specification and slice 1, surface colouring (started by session 22's parent session at the user's request, a fresh session)

Start: 5-hour window 21 % (resets 11:50 CET), weekly 53 %, context 16 % of 1M; effort max (CLAUDE.md: the
specification and code that reads solver results). Start checks: doctor clean; core 11/11; cli-e2e 19/19; build-app
197 package tests, self-test 20/20 (`run.realSU2` converged, CL 0.2952, −0.8 %).
- Read P9's entry, `core-results.md`, `app-viewport.md`, `app-solving.md`, the renderer, the view, the bridge, the run
  labels and the self-test checks. Captured the real core's `results info` and `results surface` on the CLI check's
  wing run and on a copy of the pinned fixture `wing-draft` (md5 unchanged): the info's ranges span both grids
  (`velocityMagnitude` 34.08 m/s in the info, 30.19 on the surface); the surface is in wind axes; density is a
  zero-width range; SU2 writes its result files once more when it stops (one "File Writing Summary" after the last
  iteration in four runs, converged and SIGTERM-stopped, then "Exit Success").
- The advisor before writing (automatic range from the surface mesh, a pixel check that can fail with the core's ray
  cast as oracle, buffers passed into `draw`, unlit by default, sRGB layer, legend beside the view, no symmetric
  mode); specification `Documentation/reports/app-results.md` (`12214e3`); the advisor's review: six edits, all applied
  (section 10).
- (b) `161d906` model: `ResultsInfo`, `ColorMap` (Moreland's map from the paper's algorithm passed its tests at once),
  `ColorRange`, `ScalarColoring` (t computed in Double, so the GPU never divides: a recorded deviation from the reviewed
  3.3), `ResultsProvenance`, `RunLabels`' no-verdict line; 4 tests on the real info JSON (one test fix). 201 package tests.
- (c) `41a96d7` bridge and app model: `resultsSurface`, `SurfaceHit` with the core's weights, `ResultsDocument`, the
  results state, per-field ranges; 3 tests (one compile fix). 204 package tests, self-test 20/20.
- (d) `61c69a2` the field pipeline, buffers passed into `draw`, the sRGB layer; `results.fixtureColour` (Cp and
  velocityX stepped at their visible medians: 0 of 600 and 617 counted samples disagree with the core's ray cast; exact
  colours at 545 samples, worst 0.78/255; 692 rays in 0.17 s) and `results.noValue`, both passing on the first build.
- (e) `3684e2e` `results.realRun` on its own line: the app's own converged run (velocityMagnitude 30.27 m/s on the wall,
  34.46 in the info) and the cancelled run ("Cancelled after 8 iterations."); SU2's "Exit Success" in both logs.
- (f) `1d7c848` the Results section with the legend beside the view; `results.legendImage`. Self-test 24/24.
Checkpoint (08:05): 5-hour window 58 %, weekly 58 %, context 57 % of 1M. P9 slice 1 done headless, never drawn on
screen. Next: the advisor's check before calling it done; then the user's look; P10 in a fresh session.
- `9c27ec4` the advisor's check before calling P9 done: the shaded branch had never run (now checked: 545 of 545 flat
  samples darker than unlit, none outside the ambient share; `results-fixture-cp-shaded.png` looked at) and section 5 of
  the specification described an earlier draft of the checks (corrected). Self-test 24/24. **P9 done headless.**
End (08:15): 5-hour window about 62 %, weekly 58 %. Next: the user's look at the Results section; P10 in a fresh session.
- The user's answers (08:20): "Make a rainbow map avaliable sure, while the app runs for 2" (D-028): "Rainbow (Turbo)"
  added (polynomial approximation, coefficients from memory, checked by a shape test and a sample at 11 points that
  matches Turbo's look); `Documentation/THIRD_PARTY_LICENSES.md` started; view settings stay in memory. Then "Now do
  the next step": P10 started in a fresh session (the project's rule: one P-step per fresh session).
- P10 in this conversation (the user: "Start it here. Use and follow graphify to save usage while not cheating out on
  work"; 08:20-08:35): graphify located the core's `slice_render_mesh`, `streamlines_render_mesh` and `probe_json`; the
  CLI captured slices (2,471 and 1,875 vertices, spanning the domain), default streamlines (3,485 vertices, 0.10 s),
  the probe inside, inside the body and beyond the domain, a missed plane (empty mesh), a surface-only run (NOT_FOUND)
  and the handle's memory (about 19 MB). The advisor on the plan (vertical build, slice 1 kept intact, primitive carried,
  core's default seeds, oracle renders of one object, the probe through the app's click path). Section 12 `ac99164`;
  (b1) `2d59e10` the kept handle, `showSlice`, the scene range (2 tests); (b2) `1b16122` the renderer's layers, the clip
  box (1 test), "Colour by", the slice row, `results.realSlice` (0 of 4,030 samples disagree). 207 package tests,
  self-test 25/25.
Checkpoint (08:35): 5-hour window 82 %, weekly 62 %, context 71 %. Stopped new work before the 90 % line; next P10 (c).

## Session 23, continued again, 2026-12-02 14:24– CET — P10 steps (c)-(e) (the user: "Continue now with P10.")

A new 5-hour window (69 % at the start: other work had used it), weekly 73 %. The core's probe JSON captured at three
points for the tests (zsh does not split `$p`: `${=p}`).
- (c) `1d63cae` the point probe: `ProbeResult`, `probeResultsRay` (the nearer of the wall's and the slice's hits, in
  wind axes; a wall click adds the wall's own value), `probeResults(at:)`, `CoreResults.probe`, `ProbeRow`; 2 tests;
  the self-test drove 118 clicks through the app's click path on the real slice: the probe's Cp equals the slice's within
  1.3e-6. 209 package tests, self-test 25/25. 5-hour window 69 % to 72 %.
- (d) `df1752c` streamlines: the core's default seeds with a direction, the lines through the field pipeline, the clip
  box over slice and lines, the D-017 note; 1 test; `results.realVolume` (renamed from `results.realSlice`): 1 of 1,827
  segment midpoints disagrees. 210 package tests, self-test 25/25. 72 % to 75 %.
- (e) the advisor's check before calling P10 done: five points, all closed (the uniform path drawn and checked; 12.4
  matched to the code; a volume-only field kept across runs; the streamline median over the segments in view; Forward
  checked). 210 package tests, self-test 25/25. **P10 done headless.** The advisor recommends P11 in a fresh session
  (this conversation's context is at 76 %).

## Session 23's fork, 2026-12-02 17:20– CET — PROMPT_PLAN step P11: M6 slice 3, forces, convergence, reopening (the user: "Continue now in a new fork")

A fork of session 23's conversation (context 79 % of 1M at the start), a new 5-hour window (15 %), weekly 80 %.
- The core's outputs: SU2's forces and the core's integration on the converged wing (agree within 5e-7, SU2's 6-decimal
  file); the history (38 rows); without `forces_breakdown.dat` (source history, parts null: P8's parser would have lost
  such a run's forces); a real laminar run of 5 iterations (`solve run --geometry`): friction parts agree to about 1e-6,
  the core's note says its friction integral is unchecked against a viscous run.
- The advisor on the plan: Analysis gets its own loader (failed runs keep their history), drag marked inline, checks that
  can fail (the laminar pair in the package), the reopen check with a fresh model, no review workflow without the user.
- Section 13 `fc06af2`; (b) `e72f8c7` (1 test); (c) `762c5cf` (1 test; 212 package tests at 17:32); (d)-(e) `fc3285e`
  (`results.realAnalysis`; its first run failed on the forces' relative tolerance: they carry SU2's coefficient
  rounding, so the tolerance became 2e-6 q S; self-test 26/26).
- **The Mac froze at about 17:38 during the (c)-(e) commit.** After the restart: nothing committed, no lock file, `git
  fsck` clean, every changed file whole (no NUL bytes, complete endings), only the specification's progress lines lost
  (written again); the commits redone. **DeepGuard now blocks `xctest` on the T7** (NEXT_SESSION item 20): the package
  tests cannot run; the app build and staged self-test pass (26/26 at 17:44). A run from the internal disk was refused
  by the permission check; the user decides.
- The advisor's check before calling P11 done: the package tests retried once (17:48: still blocked); `results.realAnalysis`
  now also checks a copy of the real run without its result files (forces and 38 history rows kept, only the
  integration fails with "not found") and the cancelled run ("Cancelled after 8 iterations.", 8 rows, forces from
  SU2's file); 13.4 corrected. Self-test 26/26. **P11 done headless.** The laminar and no-breakdown copies removed from
  the internal disk's temp folder.
- The user's decision (17:55): "I'll add a DeepGuard rule" for `xctest` (NEXT_SESSION item 20, with the exact path); the
  next session reruns `Scripts/build-app.sh` in full first.
- 18:02: F-Secure's rule dialogs were greyed out, so the user allowed the package tests from a temporary internal-disk
  copy, all data staying on the T7: 212 passed in 28 s; the copy deleted; the command in NEXT_SESSION item 20.
- **19:20, the primary moved to the internal disk (the user's decision; D-029, provisional).** The user copied the
  workspace to `/Users/theodor/Documents/aerotrace` (4.6 GB, identical at `8d174ce`). It is now the primary; the T7 copy
  is a mirror (`Scripts/sync-t7.sh`: fast-forward with graphify's hook skipped, ignored data copied, nothing deleted).
- **Builds and tests in the primary.**
  - The toolchain venv's wrappers ran the T7's Python; they were rewritten and `Build/core` configured afresh. Core
    11/11, CLI end-to-end 19/19.
  - Package tests in place: 212. On the first run two solver-cancel tests timed out (5 s, engine not started); not
    reproduced twice.
  - App built.
- **What DeepGuard stops in the primary.** It stops the staged app removing files there (self-test 20/22) and kills
  `graphify update .` (exit 137). The user's rule line is in NEXT_SESSION item 21.
- **19:40, P13 started at the user's word ("Start P13 now"), specification draft only.**
  `Documentation/reports/validation-naca0012.md` holds the advisor-checked approach and the facts from a
  `solve prepare` probe on the earlier 2-D mesh (prepare only; temp folder removed).
  - The core accepts `NDIME= 2`.
  - At α = 10° it writes `INC_VELOCITY_INIT= (V cos α, 0, V sin α)`, so the core cannot run the 2-D case at α ≠ 0 as it
    stands.
  - Its wall marker `wall` differs from the recipe's `airfoil`.
  - SU2 8.6.0's default SA has no ft2 term.
  - Re 6 million comes through a manual viscosity.

  Decisions A-C are the user's. Usage at the end: 5-hour window about 83 %, weekly 89 %.
- 19:50: the user's decision A for P13, "Rotate the airfoil": D-030 (each angle meshes the airfoil rotated nose-up
  about the quarter chord; the core's config unchanged at α = 0; the one-line cross-check at α = 10° kept). B (TMR
  downloads) and C (review) open.
- 19:55: decision C by the user ("review it in the way you want to. Use Fable 5.2 as an advisor if you want."): the
  advisor reviewed the P13 specification. It closed five gaps: run settings, the convergence fact (checked in
  `su2_config.cpp` and `status.cpp`), error figures fixed in advance, Cp's source (`surface_flow.vtu`, read by P13's
  tool) and geometry and far field matched to TMR. It added checks for D-030. B is open.
- 20:00: the user's choice: P13 continues after the weekly reset (2026-12-07 19:00 CET). Session 23 ends here at about 87 % of the 5-hour window and 90 % weekly.

## 2026-12-07 — session 23 resumed after the weekly reset: P13

- The user: "start doing P13 now". Both copies were at `25c5f99` and clean; the DeepGuard line for the primary is not
  added; 15 GB free.
- **TMR.** NASA's host `turbmodels.larc.nasa.gov` serves a certificate for other hosts (curl and the fetch helper
  alike). The pages were read from the Internet Archive's capture (2025-12-19); the AIAA working group's mirror matches
  it except for NASA's header and footer. Facts 9-14 are in the specification. Decision B: the user said "Yes, all
  six"; 95.6 KB downloaded with sizes and SHA-256.
- **The recipe** got `profile` (TMR's scaled NACA 0012), `alpha_deg` (D-030) and `wall_name`. The defaults give an
  identical unrolled geometry. At 10° the trailing and leading edges land exactly where computed. Commit `eed8329`,
  together with the driver and the data.
- **The probe** (L2, 0°, 300 iterations): SU2 runs from the primary; Re 6e+06 and M 0.15 are confirmed. The core
  refuses 2-D forces and results. The driver's Cp integral reproduces SU2's pressure force exactly.
- **Evidence wave 1** (L2 at 10°, L1 at 10°, L2 at 0°, app numerics): the residual stalled at about 5-6 orders on L1
  (CFL bouncing 5-50), so the runs were stopped before any evidence was copied. Their histories were then lost through
  temp-name reuse, which is fixed now.
- **Without a limiter** all three diverged within 15-24 iterations; they are filed under `attempts/`. Probes from
  CFL 1 and 2.5 diverged too.
- **Advisor.** Test a fixed CFL before changing the rule. If the rule must change: measure over the stalled band, set
  an extrapolated-drift limit, name it honestly, verify the status call, fix the iterations beforehand, and disclose
  that unconverged comparisons were seen.
- **Fixed-CFL probes** (10 and 25, default limiter, L1 at 10°) are running.
- **The cross-check (b)** (airfoil fixed, flow turned) on L2 at 10° gave CL 1.0743 and CD 0.01259; (a) gave 1.0411 and
  0.00814. Checked on today's code: `mesh prepare` at α 0° and 10° gives identical mesher inputs, so the app works like
  (b).
- **Limiter diagnostics** (restarts, not evidence): with no limiter the run diverges; with coefficient 1.0 on the same L2
  mesh, CL is 1.0653 and CD 0.01262.
- **The user chose (b)** ("Yes, use (b)"): D-031 amends D-030. L3 in (a) was stopped at 12,402 iterations. The (b) runs
  started under the run rule (target 14, the cap decides). The report now selects by variant and clears stale plots.

## 2026-12-07/08 — P13's side session (started by session 23): the evidence judged, V-7 drafted

- Started 22:52 to finish P13 once the runs end; works in the primary only. Seven SU2 runs were in flight, none stopped.
- **The specification's verdict gate** (4.5) still named the core's verdict, which says `maxIterations` for every
  target-14 run; it now points to P13's criterion (4.2), as the tool already did (`7987d02`).
- **The 15° cap.** (a) at 15° shrank its CL change only about 0.54× per 5,000 iterations. Asked the leading session; it
  answered: raise the 15° cap to 60,000, the criterion unchanged, recorded before any 15° comparison, with a disclosure
  of the unconverged (a) values seen (`ef79d53`).
- **Judged at 01:20.** (b) L1 and L2 at 10° converged; both 15° runs missed at 40,000 (CL span 4.6e-5 and 4.9e-5) and
  were rerun as new runs with the 60,000 cap. The L2 meshes of the unrotated airfoil are identical up to numbering.
- **Diagnostics.** D4, (b)'s L1 mesh rigidly turned 10° and run at α 0, gives (a)'s answer (CL 1.0226 against 1.0235;
  (b) 1.0669): the scheme depends on the frame. D3, the limiter coefficient 1.0 at 0°: CD within 0.9 counts of CFL3D
  (the default: −5.8). Their files are kept in the evidence folder's `diagnostics/`.
- **The report** now has CFL3D's own pressure/friction split, errors in counts and percent, Ladson by grit and
  convergence per run; the plots' text is escaped (the SVGs were invalid XML: "Gregory & O'Reilly"). V-7 is drafted
  from the converged runs (`7368d5d`, `59e8657`).
- **Waiting for** L3 and the two 15° reruns (about 03:30-03:45).

## 2026-12-08 — P13's side session, continued: the last runs judged, V-7 complete, P13 done

- **All runs ended by 03:55**, none stopped. The report judged them by P13's criterion:
  - L3 at 10° (323,470 cells) and both 60,000-iteration 15° reruns converged;
  - the 40,000-iteration 15° runs stay NOT converged.
- **Cf.** Specification 4.5 listed Cf, but the tool had no Cf comparison (`4652afb`).
  - The report now compares the upper surface's signed Cf with CFL3D's.
  - It checks itself: SU2's Cf, integrated, reproduces its friction drag within 0.4 % on every run.
  - The check's friction-lift part failed on (a) at 10° and was dropped; this is recorded with the numbers in 4.5.
- **The 15° (b) rerun's mesh is another Gmsh instance** (4 threads). It differs only beyond 163 chords. The
  unconverged run on the shared mesh bounds the effect: 2.7e-4 in CL and 0.13 counts in CD.
- **V-7** (`898e679`):
  - At 10° on L3: CL −1.37 % and CD −1.9 counts.
  - The mesh study is monotone, with observed orders 3.7 and 2.6, so Richardson is only an estimate. Extrapolated, CD
    is 4-6 counts low; L2's +2.8 counts is a crossing, not agreement.
  - At 15° (L2): CL −2.7 % and CD +41 counts, all of it pressure drag, no cause shown.
  - Friction is within about 1 % everywhere.
- **Review.** 40 % of the 5-hour window was left, so no review workflow ran (CLAUDE.md). The advisor reviewed twice;
  its changes are in the specification's section 6.
- **Usage:** the 5-hour window went from 40 % at 03:39 to 60 % at 04:07, weekly 20 % to 22 %. Context 18 % to about 40 %
  of 1M, after one compaction.
- **Next:** the user's decisions (NEXT_SESSION item 0), then P14 or item 21.


## 2026-12-08 — P13's side session, continued: the user's answers to V-7's follow-ups (D-032)

- **The user answered** (verbatim in D-032): tilt in placement becomes a flow angle; the limiter default is the
  session's choice ("quality over speed"); the 15° mesh study as recommended. The Fable advisor is on.
- **Found while planning** (SU2 8.6.0 source, `CLimiterDetails.hpp`, `CIncEulerSolver.cpp` 425-457):
  - Venkatakrishnan's threshold is eps² = (K · 1 m)³, one constant for the whole mesh: 1.25e-4 at K 0.05, 1 at K 1.0;
  - it acts on the solver's variables, non-dimensional under `INC_NONDIM= INITIAL_VALUES` (velocity by |V∞|,
    pressure by ρV∞²), so a coefficient does not depend on the speed;
  - SU2's own tests use 0.01 (`incomp_rans/naca0012`) and 0.05 (Ahmed body); its laminar incompressible tests mostly
    use no limiter.
- **The advisor's review of the plan:** record the answers first; register the study before any run, with gates that
  do not use the distance to CFL3D; run the cheap L1 frame test at each coefficient first; restarts are not evidence;
  the 15° study only at the chosen coefficient; the tilt conversion last.
- **12:00-12:55.**
  - **The limiter study was registered before any run** (`limiter-default.md`, `9ca41f6`), after the advisor reviewed
    the plan and the registration. The driver gained `--evidence`, `--mesh-from`, `--venkat-coeff`, `--rigid` and
    `study`.
  - **Smoke tests** (20 iterations, scratch folder):
    - the turned L1 mesh is byte-identical to D4's;
    - its first 20 iterations reproduce D4 through `solve prepare`;
    - the guards hold;
    - a diverged run is reported as diverged.
  - **Stage 1** (six L1 runs at 10°) started at 12:06, with two Sonnet reviewers, read-only, on the registration and
    the driver.
  - **Determinism inputs, compared before any history was opened:** the K 0.05 (b) config differs from
    `L1-a10-xcheck`'s only in `CONV_RESIDUAL_MINVAL` (−14 against −8, a stop criterion that run never reached). (r) is
    identical to D4.
  - **The tilt conversion's specification** (`tilt-as-flow-angle.md`, `42fa036`) closes the advisor's gaps:
    - a reused mesh in the wrong frame (a `meshFrame` record and a check in `solve prepare`);
    - history, status and forces in SU2's own axes (rotated to wind axes);
    - a general-rotation acceptance test, which pure pitch cannot give;
    - limits from the box and wake;
    - display frames;
    - bit-identity at zero rotation.
  - **G4's script** `Validation/tools/limiter_g4.py` and `stage2.sh` are written; neither has run.
  - **Usage at 12:16:** 5-hour window 35 %, weekly 34 %; context 42 %.
- **13:00-15:45: the limiter study decided, blind.**
  - **Two reviewers** (Sonnet, read-only) found:
    - the code: values shown for unconverged runs, no set-up checks, an uncoded rerun rule, a fragile determinism
      check, bypassable guards;
    - the methodology: 2-D RANS cannot move the inviscid default, no cost gate, FD over one frame and max(CL, CD),
      a loose G3, an uncoded choice.
  - **Amendments A and B,** committed before stage 1's notice or any of its files were read (`0637ba7`, `c7615cb`):
    - per-physics scope;
    - K 0.1 added;
    - the 45° and exact 90° frames;
    - FD per quantity;
    - cost gates C1 and C2, calibrated on V-7's 0.05 volume files (copied with SHA-256);
    - a stricter G3;
    - G4 judged by P13's criterion;
    - the coded `select` (`b021f94`, 17 tests on fabricated runs).
  - **Stage 1** (13 L1 runs, all passing P13's criterion) led to **"keep 0.05"**: K 0.1 FD_CD 93 % against 78 %;
    K 0.3 and 1.0 fail C2 (124-184 nodes above Cp_t 1.05).
    - Determinism bit for bit against V-7 and D4.
    - The 90° turn is exact.
    - For information: no K removes the frame difference (the 45° frame is 55 % off in CD even at 1.0).
  - **Recorded** as D-033 and V-8. The 15° mesh study at 0.05 started (`stage2.sh 0.05 15`). G4's baselines run from
    the temp folder: the CLI cannot open the workspace, item 21.
  - **Usage:** 5-hour window 67 % at 15:30, weekly 39 %; context 58 %.
- **15:45-18:00: the tilt conversion goes ahead; the workspace moves back to the T7.**
  - **The user**, asked "Still build the tilt-to-flow-angle conversion?", answered "Yes, build it".
  - **The two-reviewer review** of `tilt-as-flow-angle.md` ran: two max-effort agents, read-only, about 25 tool calls
    each. The 5-hour window went from 4 % to about 30 %. They found 12 problems:
    - SU2's `Vorticity` array is missing from the list of arrays the results transform turns;
    - the hosts copy the moment origin;
    - R may come only from `meshToWind`;
    - the step order;
    - the test plan's numbers;
    - the display design;
    - SU2's atan sideslip;
    - the precision of SU2's files;
    - `alpha_high` should use the mesh's angle;
    - CL/CD must be recomputed as a ratio.
    The amendments come next.
  - **The user deleted `/Users/theodor/Documents/aerotrace` at about 17:33** and asked for a private GitHub copy ("Yes,
    create it"). D-034: the T7 copy is the workspace again. `tedde1000/aerotrace` (private, default branch `develop`)
    was created after a scan of the whole history: no secrets, no file over 5 MB, only the no-reply author address.
  - **Recovered:** the 15° L1 and L2 evidence, from SU2's complete output in the temp folder, by the new
    `p13_naca0012.py collect` (`75a65b6`), tested first on a scratch folder.
  - **L3 keeps running.** A placeholder file at `/Users/theodor/Documents/aerotrace` stops its driver recreating the
    deleted folder.
  - **This session edits in its git worktree,** because a guard refuses edits in the main checkout. It commits there
    and fast-forwards `develop`.
- **18:00-18:20: the specification amended; the build loop proven.**
  - **Amendment C** of `limiter-default.md` records stage 2's recovery: the staged CLI's SHA-256, and what is not
    original. Both evidence SHA-256 lists were checked on the T7, now the only copy: 10 of 10 `flow.vtu` files match.
  - **`tilt-as-flow-angle.md` amended** (`470d6ca`) with the 12 findings and their file:line evidence (section 14).
    The advisor chose CL, CD and CSF on the case's wind axes for every run. SU2's values pass through only without
    `meshToWind` and with α or β exactly 0. This moves no V-entry, fixture or self-test number. The old sideslip note
    was an open question in `core-solver.md`, never a decision.
  - **The worktree build works.** With the links, `AEROTRACE_NOSPACE_ROOT` and `build-core.sh --tree tilt --target
    test_model` it builds with 0 warnings and the tests pass, in 8 s. CLAUDE.md has the recipe. The staged CLI was
    left untouched.

## 2026-12-08 — the tilt build's side session: the tilt conversion in the core, step 1

Started by P13's side session to build steps 1-3 of `tilt-as-flow-angle.md` in the core. It worked in the worktree
`focused-elgamal-133f30` with CLAUDE.md's recipe; nothing was installed and the staged CLI was not touched (L3 still
runs). The 5-hour window stood at 67 % at the start; the advisor once before code.
- **18:00-18:40: reading and the plan.** The baseline build in the worktree passed (11 suites, 1 min 43 s). G4's ransSA
  `flow.vtu` and `surface_flow.vtu` hold three 3-component point arrays: `Velocity`, `Vorticity` and
  `Skin_Friction_Coefficient` (no `Normal`). The advisor's refinements: R = I identical by construction (M from
  `placement_matrix` with the rotation zeroed, no product by an identity), the new checks only with valid angles and
  distances, `meshToWind` in the domain JSON only with a rotation, a record without a snapshot is AERO_ERR_FORMAT, no
  review workflow under 50 % of the window.
- **18:40-19:20: step 1** (`8a4dbd4`, fast-forwarded to `develop`, pushed). New: `has_rotation`, `model_matrix`,
  `mesh_to_wind_matrix`, `wind_to_mesh_matrix`, `mesh_to_wind_json`, `drag_direction`, `mesh_flow` (`case.cpp`); the
  checks `flow_from_behind`, `flow_leaves_side`, `alpha_high` on α_m and `rotation_is_attitude`; `DomainInfo` carries
  the frame; `src/api/model_domain.hpp` replaces the two `domain_of` copies and the export uses M; `meshFrame`;
  `prepare_run` reads the record once, checks its frame, compares D-025 in the model frame and gives SU2 V·d_m, the
  mesh-frame angles and the record's origin; `su2_config` takes `MeshFrameInputs`; the C glue refuses a rotation
  until step 3. One guard beyond the text: a nominal 90° from a matrix product (yaw 270°) leaves d_m.x at −1.8e-16,
  which `flow_from_behind` tolerates; `mesh_flow` reads that sliver as 0 for the angles, so α_m is 0, not 180°.
  Tests: matrices against a general inverse (200 random placements), the sign table with hand-written sines, the
  checks at their boundaries, the domain frame, the frame check, manual mode's unreadable record, `meshToWind` only
  with a rotation, the pure-pitch pair's identical option lines and the C API refusal. **Two existing tests changed**,
  both key lists that gained the documented keys: `test_domain` (`momentOriginModel`) and `test_job` (`meshFrame`).
- **19:25-19:40: step 2** (`babadff`, pushed). `src/model/run_frame.*` reads `meshToWind` (a malformed record or one
  without a snapshot is AERO_ERR_FORMAT, never the identity) and decides the pass-through: SU2's values bit for bit
  only without a record and with α or β exactly 0. Otherwise `forces_breakdown.dat` (each part), every history row
  (CEff included), the status window and the history fallback get F = R·F_m, M = R·M_m and CL, CD, CSF projected on
  the run's own axes (the snapshot's α and β, else the caller's). The old sideslip note and
  `su2_incompressible_sideslip_deg` went; `test_forces` and `test_su2_config` rewrote their two tests. Test 5 uses
  synthetic files and hand-written rotations (roll takes +Z to −Y; yaw with pitch and a translation; R = I with α
  and β both non-zero; a snapshot with a rotation and no record passes through). The window was at 89 % after it.
- **22:20: resumed after the reset** (12 % of the new window; the user switched Ultracode on for this turn).
- **22:25-22:31: step 3** (`a6b9bb0`, pushed): `open_results` maps points by W and turns Velocity, Vorticity,
  Skin_Friction_Coefficient and Normal by R before anything is derived, and refuses any other multi-component array
  with a record; the integration note names SU2's own files from the same predicate and d_m; the box is drawn with W;
  `aero_case_mesh_to_wind_matrix` (identity only for a mesh made with its rotation); `aerocore.h` documents the
  frames; the refusal is gone. Test 6 on su2-tiny with added viscous arrays (a probe, a slice and the integrated forces
  equal the baseline's turned by a hand-written quarter-turn W). A third old-note test (`tests/results/test_forces.cpp`)
  was rewritten. 12 % to 22 % of the window.
- **22:35-22:55: the review workflow** (Ultracode, the user's choice for this turn; 22 % left of the window's 50 %
  rule met): physics and integration reviewers at max effort, a verifier per finding, and an inventory of the remaining
  work. Four findings survived; all fixed in `dee15fc` (specification section 14), 11 of 11 suites green. **Cost not
  separable:** the window went from 22 % to 93 % and weekly from 58 % to 68 % while it ran, but the user's own Claude
  work (graphics and a logo for AeroTrace) used the same window, so the review's share is unknown. Its agents used
  1.47 M subagent tokens (9 agents, 19 minutes). Section 9's rule for `aero_case_mesh_to_wind_matrix` was amended to the as-built reading,
  which both reviewers confirmed.


## 2026-12-08/09 — the app icon (Liquid Glass, Icon Composer)

A design session, separate from the solver work; no code under `Source/` changed.
- **Base:** the user's ChatGPT image (`ChatGPT Image Dec 8, 2026, 10_34_53 PM.png`, repository root, now committed).
- **Built:** `Design/AppIcon/make_icon.py` cuts the wing out of the base image, redraws the flow lines and writes
  `Design/AppIcon/AeroTrace.icon` (Icon Composer bundle: automatic-gradient navy fill; groups Wing (glass, neutral
  shadow), Flow lines, Grid (no glass)) plus previews rendered by Icon Composer's own
  `Contents/Executables/ictool --export-preview` (Light, Dark, ClearLight, TintedDark). `xcrun ictool` lacks that option.
- **The user's choices:** full-bleed square, 5 × 5 blueprint grid like Xcode's icon; three lines (teal, gold, teal) in
  matching colours that dip behind the wing and sweep up after it; the lower gold arc removed; the base image's
  doubled leading edge (outline plus a white stripe) repainted as one outline.
- **Not done:** the icon is not yet wired into the app's Xcode project (`Source/App`).
- **2026-12-09 08:20: step 6, the parts that need no run.** L3 has ended (no SU2 process) but `NEXT_SESSION` does not
  yet say its evidence was collected, so no install and no end-to-end run: steps 4 and 5 wait (`build-app.sh` needs
  an installed core, and an install restages the shared CLI). `ARCHITECTURE.md` gained the two frames (sections 4
  and 5); `Documentation/CFD_METHODS.md`, planned by D-011 but never written, now holds the attitude-as-flow-angle
  method and the projection rule as built. The weekly limit stood at 73 %.


## 2026-12-09 — P13's side session: the 15° mesh study's L3 collected

- **08:22-08:50.** L3 ended at 23:14 on 2026-12-08 (Exit Success, 120,000 iterations). Its driver had been started
  from the deleted primary, so it failed at its evidence step. The placeholder file kept
  `/Users/theodor/Documents/aerotrace` from being recreated (checked: only the file was there); it was removed at 08:35.
- `collect` rebuilt L3's evidence at 08:24 with the same staged CLI (hashes checked before and after). Seconds are
  35039.1, from file times, and 14 of 14 copies match the temp folder. The build session had asked at 08:19 whether it
  may install; it was told yes.
- `study` (`9d5214a`): all three 15° levels pass P13's criterion at their caps, so no rerun. CL is 1.48166, 1.50492 and
  1.51409, CD 0.032671, 0.025365 and 0.022663 (L1, L2, L3); observed orders 2.3 and 2.5.
- The study's L2 run (the registered mesh) and V-7's `L2-a15-b-60k` (its own mesh instance, 2 cells more far from the
  airfoil) differ by 1.4e-8 in CL and 4.7e-9 in CD at their last rows: not bit-identical, as expected.
- Found in passing: `Scripts/aerotrace.sh` restages `SU2_CFD` on every call from the T7 (the staged copy's time is
  28 ns older). This is harmless: the bytes are identical.
- Usage at 08:30: 5-hour window 17 %, weekly 75 %. The advisor reviewed the plan. No review workflow ran, to save the
  weekly budget.
- **08:50-09:40: V-7's 15° assessment extended** (`VALIDATION.md`, the specification's 4.2 and 4.5, the limiter
  report's section 9). Every new number comes from the tool:
  - `study` gained additions only (order-2 extrapolation, mesh studies and drag split against CFL3D). Its 10° values
    reproduce V-7's 1.0774, 0.011750, −4.4 and −5.6 counts.
  - The new read-only `wall` subcommand computes `report`'s wall measures for the study's runs. On V-7's 11 runs it
    reproduces `report.json` exactly (265 values). On the study's L2 run it gives V-7's L2 values (0.858, −10.62,
    0.251).
- **The result at 15°.** On L3 CL is −2.07 % and CD +14.3 counts; extrapolated, CL is −1.68 % (−1.60 % with order 2)
  and CD −1.6 (−7.4) counts. Most of L2's +41 counts is discretization error. L3's reversal point moved to x/c 0.886
  (L2 0.858, CFL3D 0.916), and its suction peak is 3.7 % weak (L2 4.8 %). Friction at 15° moves with the mesh: +1.5 %
  on L3.

## 2026-12-09 — the tilt build's side session: step 4

- **08:25-09:10: step 4** (after the coordinating session's "collected": L3's 15° evidence, 14 of 14 copies matching).
  An install from the worktree (11 of 11 suites), then `Scripts/tilt-e2e.sh`: the pitch pair, the pitch-and-yaw pair
  and the general rotation with real SU2 on one kept mesh per body, plus a rotated laminar run opened with its record.
  The first run failed one check, a probe of density, whose range is 0 (normalised against the magnitude now). The
  advisor asked for the zero-rotation regression and the history and status readers on the real runs: `cli-e2e.sh`
  passed 19 of 19, and the rerun 54 of 54 (V-9 ✅). B's CL (0.276, then 0.2836) against V-2's 0.2975 is Gmsh's
  scatter: the regression's meshes give 0.2845 and 0.3013, the same at 4 and at 8 orders. Step 5 goes to a fresh
  session; the 5-hour window stood at 23 % and the weekly limit at 76 % at 08:50.

## 2026-12-09 — P13's side session, continued: the advisor's final review

- **09:45-10:05.** The advisor recomputed the 15° figures from the tool's output; the result stands. Its fixes:
  - `wallcheck` commits the exactness test (11 runs, 265 values, 0 differ);
  - the limiter report's section 9 had wrong times (amendment A 12:29 not 13:30, B 12:34 not 13:55, the selection
    13:29 not about 15:20, the 15° runs 13:30 not about 15:25, G4 13:36 not about 16:00). A dated correction gives
    them from the commits and files, and the order each entry states holds;
  - V-7: the 10° order-2 ΔCL is −0.0136 (was −0.0135); the asymptotic-range claim is dropped; "high angles" becomes
    15°; the specification's review section has a 2026-12-09 entry.
- `graphify update .` was killed in the worktree (exit 137, probably the symlinked data folders); the main
  checkout's post-merge hook rebuilds the graph. No review workflow ran (weekly 79 %): the user decides
  (NEXT_SESSION item 0).
- **10:10-10:20.** The user answered "Do what you recommend." to both open questions:
  - no review workflow for the 15° extension;
  - V-7's 25 working folders (902 MB) moved to the Trash with `/usr/bin/trash`, after checking what only they held:
    volume files of most V-7 runs, the diagnostics and the probes, and the stopped L3 (a) run, none of it registered
    evidence. The limiter study's `s1-*` and `s2-*` stay. The space is freed when the Trash is emptied.
- **09:00-09:15: step 5, in this conversation** (the user asked to start it now; a side session could not be started
  over Remote Control). Baseline `build-app.sh --no-test` 26 of 26 first. Then: `CoreAccess.meshToWindMatrix` bound to
  `aero_case_mesh_to_wind_matrix`; W per kept mesh in `CaseSummary.meshToWind`, recomputed at every case refresh and
  never stored with the cached wall; a wall shown only with its W, drawn with view-projection × W; the Rotation help
  and the area labels; the forces notes already reach the run summary. The self-test's real run gained the pitch pair
  on the same kept mesh (CL, CD and CSF within 1e-7), and passed 26 of 26. The package tests compile
  (`build-for-testing`); the new one (W follows a rotation edit, the wall is not reloaded) waits for item 20. The
  tilt conversion is complete. Weekly limit 82 %, 5-hour window 69 % at 09:12 (other sessions ran too).


## 2026-12-09 11:20-11:45 — The app icon enabled; storage rules checked (session 23's conversation)

- The user asked whether the Icon Composer logo was in use (it was not: `Design/AppIcon/AeroTrace.icon`, `509872f`,
  was in no target) and to enable it and update the rules. The internal-disk copy is gone; D-034 and CLAUDE.md
  already make the T7 copy the workspace with GitHub as the off-site copy.
- **Icon.** `AeroTrace.icon` moved (`git mv`) into the app's synchronized group `Source/App/AeroTrace/`, and both
  configurations set `ASSETCATALOG_COMPILER_APPICON_NAME = AeroTrace`. `make_icon.py` writes the bundle there. The
  built app has `AeroTrace.icns` and `Assets.car` and `CFBundleIconName` AeroTrace; the icon looked right.
- **Stale core in the main checkout.** The first app build failed to link: `Build/core/install` was from
  2026-11-18 and lacked `aero_case_mesh_to_wind_matrix` (the tilt work was built in a worktree). `build-core.sh`
  rebuilt and installed it (11 of 11), then `build-app.sh --no-test` passed: self-test 26 of 26.
- **Rules.** CLAUDE.md gains the user's rule: build and keep everything on the T7; copy to the internal disk only what
  cannot run from the T7, and only while there is room. `doctor.sh` no longer calls the T7 a mirror (D-029): it shows
  the GitHub remote and unpushed commits, and points DeepGuard at item 20.


## 2026-12-09 13:40-14:16 — P14 started in P13's side-session conversation (the user: "Do it here")

- **Start.** A new session for P14 could not be started from this session over Remote Control, so the user asked for
  it here, with Opus 5.5 at max effort, the Fable advisor and ultracode. Weekly usage 87 % at 13:40; the user set
  P14's cap at **97 %** and put V-5 (RANS-SA on tetrahedra) **in, minimal**.
- **Orientation and a probe.** `doctor.sh` clean apart from the worktree's missing build (the tools run from the main
  checkout, whose core was rebuilt at 11:39). A throwaway 864-cell slit plate, laminar 2-D through the CLI: no NaN, zero
  Cf at the shared end nodes, upper and lower Cf equal; the core's verdict says "diverged" because the first residual is
  1e-17 (spec fact 3); `solve run` exits 1 on 2-D breakdowns as in P13.
- **Advisor, before the specification:** ask the user first (done); probe first (done); register the wing's far field as
  a trend plus a bound and allow "not mesh-independent beyond the scatter"; keep `wing.stl`; judge local Cf, not total
  drag; no self-written vortex-lattice reference; the limiter comparison on every level; the plate end to end first.
- **Specification** `Documentation/reports/validation-p14.md` registered at 13:58 (`3911192`). **Review workflow**
  (two read-only reviewers, high effort, 355k subagent tokens, about 8 minutes): eleven findings, one a blocker: on a
  1 m plate the finite plate's displacement interaction lifts Cf above Blasius by up to about 1.3 % in the window, so an
  exact solver could fail. All taken in an amendment before any run (`47b332b`): the plate is 3 m long (estimate now
  +0.14 to +0.39 %, `Validation/tools/p14_displacement_estimate.py`), the limiter rule uses the paired measure, the
  verdict's order and station rule are fixed, convergence is tightened, Part B has failure rules and pooled statistics.
  Boyd (2008) confirms f''(0) = 0.33205733621519630; the tool's own solve gives 0.3320573362.
- **Part A running** since 14:15: A-L1, N-L1, A-L2, N-L2, D-L2, A-L3, N-L3 (NEXT_SESSION section 7, item P14).
- **15:05 and 19:02.** The L1/L2 group (A-L1 218 s, N-L1 79 s, A-L2, N-L2 and D-L2 41-50 minutes at their 40,000
  caps) and the L3 pair (A-L3 4.8 h, N-L3 4.5 h, at their 80,000 caps) finished; every run converged and passed every
  self-check. 3.5 was clarified at 15:06 after the L1/L2 results (SU2 stopped the L1 runs at its target one row before
  the history's last; no outcome changed; spec section 9 item 10).
- **Outcome (report at 19:02):** verdict ⚠️ by the registered rules. L3: Cf 0.316 % RMS and 0.411 % largest above
  Blasius over 0.1-0.8 m, profile 0.0023; only 1 of 4 stations with a valid Richardson order (the solution approaches
  a value about 0.3 % above Blasius, inside the estimated finite-plate offset). The limiter default costs no accuracy
  on the plate (P_K 0.011 % on L3, fading about 6.5 times per level). Domain effect 0.015 %.
- **Stopped at 19:10 at the user's cap** (weekly 97 %; it rose from 94 % while the session waited, partly from other
  use). Not done: the independent recomputation, V-10, Part B (NEXT_SESSION section 7 item P14).
- **19:15-19:25.** The user allowed going past the cap to 100 % with everything saved first. V-10 written and pushed
  (`8a26a48`): ⚠️ by the registered rule; the limiter-free runs converge at order 2.0 to +0.32-0.42 % above Blasius,
  the estimated finite-plate offset, and the default runs lie within 0.02 % of them on L3. Stopped at 99 % weekly
  before the independent recomputation (NEXT_SESSION section 7 item P14).


## 2026-12-10 — The false "diverged" on zero-thickness bodies fixed (cloud session, pull request)

- **Cause** (P14's known item): `status.cpp` measured the divergence rise from the lowest `rms[P]` over every row, and a
  zero-thickness body's first row is machine zero (1e-17), so a normal run read as a 10-order rise.
- **Fix** (D-035): the first row is left out of the lowest only when the second lies more than 3 orders above it.
  The first version left it out always; the review on pull request 1 showed that this weakened the test on closed
  bodies (the tiny wing starts 0.66 orders below its peak), so it was narrowed. Tests: the slit-plate cases (two rows,
  running, converged, a real divergence caught, the message), and a closed body's start (still flagged; the accepted
  cost of a >3-order first jump pinned).
- **Tested on Linux only** (cloud container, no VTK): test_solver 55/55 and the other seven module suites without VTK
  pass; test_cli needs VTK and was not run. Before merging: the T7 build and tests, and `solve status` on the probe and
  V-10's runs.

## 2026-12-10 and 2026-12-14 — The false "maxIterations" on runs SU2 stopped at its target (cloud sessions, pull request 5)

- **Cause** (V-10's A-L1 and N-L1): SU2 tests its stop criterion on the row before the one it writes last
  (`COutput.cpp` 209-211: `ConvergenceMonitoring` before `PostprocessHistoryData`; 8.0.0 to 8.6.0). The core read only
  the last row (D-015). A-L1: −10.002, then −9.973.
- **Fix** (D-036): the row before the last counts when SU2's log says "All convergence criteria satisfied." and has no
  "Interrupt signal", that row meets the caller's target, and the last row lies at most 0.1 orders short of it.
  2026-12-10: the rule and five tests; that session hit its usage limit, and its docs never reached the branch.
  2026-12-14: an Opus advisor (Fable out of credits until 1 Jan) found two holes, no limit on the last row's rise and
  SU2 8.1-8.5's convergence sentence after SIGTERM. Both closed, four tests added, docs written.
- **Tested on Linux only:** test_solver 64/64, also under ASan and UBSan; six deliberate breaks, each caught by a test;
  the other seven suites that build without VTK pass. Not run: test_cli, the CLI, the app, real SU2. The T7 checklist is
  in pull request 5.
- **Pull request 2** got a follow-up commit: its fake core follows D-036; spec section 10's reading is unchanged and has
  a dated note.

## 2026-12-15 — D-036's rule 3 bounds the rise (cloud session, pull request 5)

- **Review** (independent Opus, read-only): the code tested last row >= target - 0.1, while D-036's reasons and the
  comment bound the rise in the last iteration. −10.50 then −9.95, and a 12-order run judged at 10 (−12.01 then −9.95),
  read "converged". Also: boundaries untested, messages rounded a deciding number onto its limit, PR 2's section 10
  note left out signals.
- **Fix:** rise = previousDrop − residualDrop <= 0.1 (+1e-12 slack for binary rounding of history.csv's 10-digit
  values). Messages give the rise; `orders_against()` adds decimals only where two would print a number equal to its
  limit. D-036's rule 3 and reasons rewritten; the T7 check now records N-L1's rise (it must lie between −10.086 and
  −10 on the row before the last).
- **Tested on Linux only:** test_solver 65/65 (4152 assertions), ASan and UBSan; seven deliberate breaks, each caught.
  Usage limit hit once mid-session (01:25 to 05:00 UTC); work resumed from the tree.
- **Pull request 2** got a second follow-up (0eae97d): its fake core bounds the rise too, and section 10's dated note
  names the rise, the signal case and the columns the core checks for non-finite values. The reading is unchanged.

## 2026-12-10 14:21-15:00 — Cloud session: the handover's small bugs (PR 3)

- **Where and how.** A Claude Code cloud session started from the user's project ("Yes do all three with fable
  atleast high effort"): Linux, no VTK, Gmsh, SU2, Xcode or graphify; Fable 5.2 at max effort; no advisor tool and no
  review workflow. Branch `claude/project-thread-06v09b` from `4e9248b`, draft PR 3 into `develop`; nothing pushed to
  `develop`. The core's eight non-VTK suites build and pass there (common, physics, model, render, domain, meshing,
  volmesh, solver). Geometry, results, the CLI, `test_cli` and the app cannot be built there.
- **Scope.** The small known bugs of NEXT_SESSION and the reports, without the two that other sessions took (the
  "diverged" verdict, PR 1; the "maxIterations" verdict on the plate runs) and without P16's items (section 4, items
  3, 4, 6 and 7-9).
- **`solve forces` on a 2-D run (`bc2c088`).** The reader said "forces_breakdown.dat has no total for CSF; the file
  is incomplete or was not written by SU2". The file was complete: SU2 8.6.0 writes CSF, CMx, CMy and CFz only for a
  3-D mesh (`CFlowOutput::WriteForcesBreakdown`, read in SU2's source at tag v8.6.0). A breakdown with the other six
  totals and none of those four is now `AERO_ERR_UNSUPPORTED` with a message naming the two-dimensional run; any other
  missing total stays `AERO_ERR_FORMAT`. Two new test cases, red before the fix; `test_solver` 55 of 55. The 2-D text
  in the test is the real tiny breakdown without the four lines, not a real 2-D run's file. **`solve run` still exits
  1 on 2-D runs:** reading 2-D forces is the user's decision (below).
- **`Scripts/aerotrace.sh` (`5ff8607`).** A staged file is copied again only when its source is a whole second newer
  (`stat`, GNU form first, then macOS's; staged again when a time cannot be read). `AEROTRACE_CLI_STAGE` names another
  staging folder for the new `Scripts/test-aerotrace-staging.sh` (14 checks in a throwaway workspace; 10 of 14 with
  the old `-nt` put back). **Not confirmed on macOS:** the recopy was reproduced with bash 5.2, whose `-nt` sees
  nanoseconds. macOS's `/bin/bash` is 3.2, whose `-nt` compares whole seconds by this session's reading of its
  source; if so the recopy of 2026-12-09 had another cause, or did not happen on every call. The new comparison acts
  like a seconds-only `-nt`, so it is safe either way. The test prints which case the Mac is.
- **The mesh report's histogram (`92c202d`, session 21's finding 5).** `RectangleMark(xStart:xEnd:yStart:yEnd:)` from
  zero to the count, because `BarMark` has no initializer with an interval on both axes (Apple's Charts
  documentation, read today). **Not compiled, not seen, no test.**
- **To check on the T7 before merging PR 3:** `Scripts/build-core.sh` and `Scripts/cli-e2e.sh`;
  `Scripts/test-aerotrace-staging.sh` (read its `note` line); two launcher calls with `ls -i` on the staged `SU2_CFD`
  after each (the same number twice: no copy), also on `develop`; `Scripts/aerotrace.sh solve forces RUN --case CASE`
  on one P14 plate run in the temp folder (exit 1, the two-dimensional message); `Scripts/build-app.sh --no-test` and
  a kept mesh's report in the app.
- **Left alone, the user's decisions:** 2-D runs in the core (`solve prepare` takes a 2-D mesh without checking
  `NDIME` and at α ≠ 0 writes a velocity SU2 reads as α = 0 at lower speed, `validation-naca0012.md` fact 5; refuse it
  there, or support 2-D with its own frame); glTF/GLB parse errors on stderr (section 4, item 13); session 21's
  findings 3 and 4; a fractional number in an integer key failing `aero_case_validate_json` as a whole (the header's
  contract, copied by the app's fake core).
- **Left alone, they need the Mac:** finding 6 and Geometry's status line at 820 × 572; the flaky package tests (item
  19); the parked `results` items (`core-results.md`).
- **Seen in passing, not changed:** `Scripts/run-app.sh` decides with the same `-nt` after `cp -Rp`; CLAUDE.md and
  D-011 name `Documentation/DEVELOPMENT.md`, `STORAGE.md` and `PORTABILITY.md`, which do not exist; NEXT_SESSION
  section 6 still starts in `~/Documents/aerotrace` and ends with `Scripts/sync-t7.sh` (before D-034).

## 2026-12-10 14:21-14:55 CET — P16 housekeeping in a cloud session (Linux; no Mac, no T7, no VTK, no Gmsh)

- **Start.** The user asked for P16's code and documents part, "with fable at least high effort". Fable 5.2 at high
  effort, written directly: no advisor tool exists in a cloud session (the session's own model is the advisor's), and no
  review workflow ran. `Scripts/doctor.sh`, VTK and the engines do not exist here; the start checks were the documents
  and a Linux build. Branch `claude/project-thread-7um16m`, a draft pull request into `develop`. Not touched:
  `status.cpp`, `Validation/`, `Documentation/DECISIONS.md` (the two open pull requests change them).
- **Item 3, `Scripts/build-su2.sh` rewritten.** Read in SU2 v8.6.0's source: the include that forces the build folder
  into the source root (`CFlowTractionInterface.cpp` line 34), and that `meson.py` fetches every submodule while
  `preconfigure.py` can be told which. The script builds in a scratch folder in the temp folder and refuses to
  replace an installed solver without `--replace`. Built to the end on Linux four times (GCC 13.3, 4 jobs, 202-300 s,
  scratch 329 MB): `--build-only`, a first install, and `--replace` twice (the second after the install step was
  changed to copy and check before renaming); the refusal builds nothing. Every build has the same SHA-256. The
  built solver ran the `su2-tiny` fixture: 38 iterations, every coefficient equal to the fixture's history in all
  printed digits.
- **Item 4, `Scripts/gmsh-run.py`.** It is now the tracked master and finds the SDK from `Scripts/` and from
  `MeshingTools/`; `setup-workspace.sh` installs it where none is installed, `doctor.sh` compares the two copies.
  Checked with a stand-in `gmsh.py` (`gmsh.info` is outside this session's network).
- **Item 6, the linker warning.** `CMakeLists.txt` sets CMP0156 and CMP0179. With LLD the two link lines that named
  five libraries twice name each once and 8 of 8 suites pass; with GNU ld nothing changes (8 of 8). Also: without VTK
  the CLI and `test_cli` are skipped, so a partial core builds whole.
- **Items 7-9.** Read against the code: the sideslip question is settled by D-032's projection, the 2-D wall marker
  in practice by P13; the other ten questions and a suggestion for each are in
  `Documentation/reports/housekeeping-p16.md` section 5.
- **Documents corrected where they disagreed with the code:** NEXT_SESSION section 6 still named the internal-disk
  primary and `sync-t7.sh` (D-034); `ARCHITECTURE.md` and `.gitignore` named a `bootstrap-toolchain.sh` that does
  not exist; `PROJECT_STATE.md` said Gmsh runs through `Scripts/gmsh-run.py`.
- **Left for the Mac:** the three checks in `housekeeping-p16.md` section 4 (the core build without the warning,
  the wrapper copied after a diff, `build-su2.sh --build-only`). **Left for the user:** items 7-9, and whether the
  installed solver is ever rebuilt.
- **When merging:** the two open pull requests also append to this log and edit the handover's header and P14
  section; this branch left those parts alone, but the appended entries will meet at the end of this file.

## 2026-12-10 — P14 continued in a cloud session (the user: "Do it through cloud sessions")

- **Where.** A claude.ai cloud container (Linux x86_64, 4 cores, 15 GB), branch `claude/project-thread-88b1ke`, a draft
  PR into `develop`; the user syncs the T7 from GitHub. The container cannot run P14's runs: its network policy blocks
  gmsh.info and VTK's hosts, SU2's source is outside its GitHub access, its processes stop a few minutes after each
  reply, Part A's evidence is only on the T7, and the specification validates the app's own macOS build. So the code
  is written here and run on the Mac. `doctor.sh` and the core's tests were not run (macOS only).
- **Weekly usage** stood at 99 % (the user's cap 97 %) after the last session; the user chose to continue in the cloud.
  No usage tool and no advisor tool are available in this session.
- **Part A's independent recheck** (`Validation/tools/p14_recheck_a.py`, with `test_p14_recheck_a.py`): written from the
  specification alone. `derived` (from report.json): 289 of 289 figures agree, verdict ⚠️ recomputed, limiter rule
  recomputed. Found: the L1-L3 spread's normalization is not fixed by the specification (the report divides by
  Blasius). `evidence` waits for the T7 (NEXT_SESSION section 7 item P14, step 1).

- **Part B's tool** (`Validation/tools/p14_wing.py`, with `test_p14_wing.py`): the plan of spec section 4 (31 meshes,
  38 runs) with its evidence, reruns and cleanup, and the studies (pooled scatter, Celik et al.'s Richardson, the
  weighted far-field fit, the limiter pairs, Bernoulli, V-5) and the report. Its readings are spec section 10, written
  before any wing run, for the advisor to confirm first. The main one: 4.1 asks for SU2's target and the core's
  "converged", but the core reads only the history's last row, one iteration after SU2's test, so a run SU2 ended at
  its target is judged by SU2's log and the last two rows; the literal test is reported beside it. Reading the core
  also showed that `solve run` in auto reference mode refuses a mesh without its `mesh-inputs.json`, so the tool
  restages both. `selftest` 54 checks and the fake-CLI test 33 checks pass here (Python 3.13; `vermin` and the 3.9
  grammar find nothing newer than 3.9 in the three new scripts). Not run: anything with the real CLI, SU2 or Gmsh.

## 2026-12-14 — Part B's tool follows D-036 (cloud session; a follow-up commit on pull request 2)

- D-036 (pull request 5) makes the core judge a run SU2 stopped at its target on the row SU2's test read, when the last
  row lies at most 0.1 orders short of the target. `test_p14_wing.py`'s fake core now follows that rule and the CLI's
  exit codes (0 converged, 3 unusable, 4 not converged): D2's one-row lag is "converged" to it, and D3, a new case
  (last row 0.5 orders short), keeps the literal-test path tested. Docstrings no longer say the core reads only the
  last row. Spec section 10's reading is unchanged; its note of 2026-12-14 lists where the core can still differ.
- `test_p14_wing.py` 34 of 34 checks and `selftest` 54 checks pass (Linux, Python 3.13); `vermin` and the 3.9 grammar
  find nothing newer than 3.9. Not run: the real CLI, SU2 or Gmsh.

## 2026-12-15 — PR 2: the advisor's review taken (cloud session, thread "Resume wing studies and V-5 validation")

- The review (two GitHub reviews on PR 2, 2026-12-14) checked against the code; every point held.
- `p14_wing.py`: each CLI call sources `env.sh`, then `AEROTRACE_JOBS=4` (env.sh gave Gmsh 8 threads on the Mac,
  D-019 fixes 4); a shell `AEROTRACE_TOOLS` refused; the mesher's `mesh-inputs.json` and `domain.geo` checked against
  the plan (threads, sizes, box, wake). Results only from the engine's exits (mesh 0/3, solve 0/3/4, JSON, not stopped,
  no outside signal); anything else sets the working folder aside in `abandoned/`, records nothing, halts.
  Ctrl-C/SIGTERM: nothing new starts, steps in flight waited for, never killed, exit 130. `all` pauses at an inviscid
  default-limiter run's cap (`run NAME` makes the rerun; `--no-pause-at-cap`). `clean-abandoned`. Report: `report_cells`
  read from `report.cells`, `converged_but_unsettled`, a pooled-s far-field fit beside the per-level one.
- `test_p14_wing.py` rewritten: the real CLI's JSON and exits; the thread count through the repo's own `env.sh` and
  `aerotrace.sh` (stub binary); refusal at 8 threads; an exit-fault matrix; the pause; two Ctrl-C cases; `main`.
  78 checks; selftest 93. Both pass on Python 3.13 and 3.9.25. Merged 4865254 (the D-036 fake core) on the way.
- Spec section 10: notes on items 2, 4, 13 and new items 14-16 (what counts as a result; the pause, `D1-inv` then
  `H1-inv` alone, a stall waits for the user; the added checks). No wing run made.
- `p14_recheck_a.py`: the cap branch as `p13_criterion` computes it (window means, 3n rows, the 1e-7 waiver for any
  ratio); `target_by_rows` recorded; tests 89; `derived` 289 of 289, output unchanged.
- Not run here: the real CLI, Gmsh, SU2. Next: the advisor re-checks section 10's changes; the T7 steps in
  NEXT_SESSION section 7 item P14, step 3.

## 2026-12-15 — Local T7 verification of the five open pull requests (branch `integrate/t7-verify`, not pushed)

- Merged in order, normal merges: PR 1 (D-035), PR 5 (D-036), PR 3, PR 4, PR 2; conflicts only in this log and line 3
  of `NEXT_SESSION.md` and `PROJECT_STATE.md`, resolved keeping every entry of both sides. `develop` tagged
  `pre-cloud-sync` (4e9248b, local); `Validation/runs` copied to `/Volumes/Samsung T7 SSD/aerotrace-backups/`.
- `Scripts/build-core.sh`: 11 of 11 suites, no duplicate-library warning (PR 4); two `-Wc++20-extensions` warnings at
  `test_status.cpp:570`. `Scripts/cli-e2e.sh`: 19 of 19 on the second run; the first run failed one check
  ("mesh run: verdict poor", 91148 cells), the rerun gave 91701 cells, acceptable (Gmsh's mesh varies between runs).
  `Scripts/test-aerotrace-staging.sh` 14 of 14; the launcher does not recopy `SU2_CFD` (same inode twice).
  `Scripts/build-app.sh --no-test`: builds, self-test 26 of 26.
- PR 5's step 3 on V-10's seven runs with the new core (`solve status` on temp copies, evidence untouched): A-L1
  converged (rows 12340 -10.00184014, 12341 -9.973179856, rise 0.028660284); N-L1 converged (rows 4587 -10.00890636,
  4588 -9.985889744, rise 0.023016616); A-L2, A-L3, D-L2, N-L2, N-L3 `maxIterations`, messages unchanged. SU2
  Release 8.6.0; both interrupt strings in the binary; both L1 logs show "No" under Converged. D-035 and D-036
  stay proposed until the user accepts them.
- PR 1: the first 12 rows of A-L1's `history.csv` give no "diverged" (the old rule said so at 10.97 orders). PR 3:
  `solve forces` on A-L1 refuses with the two-dimensional message.
- Not done: the app's package tests (`xctest` on the T7 still fails with "file system sandbox blocked open()");
  `p14_wing.py` runs (gated, see the audit).

## 2026-12-15 11:13 CET — P16 items 7-9: the user's ten answers in code (cloud session, thread "Do P16 code and docs housekeeping")

- The user took all ten suggestions of `housekeeping-p16.md` section 5 on one card. Rechecked first against `develop`
  4e41dad: PRs 1-5 settled none of them. `DECISIONS.md` D-037 records the answers; D-015's status line says confirmed.
- Code: `status.cpp` takes the iteration limit from the run's `case.snapshot.json` (else the caller's); the targets
  stay the caller's. `mesh_report.cpp`: a wall volume more than 2 % and at most 10 % off is `wall_volume_differs`
  (warning, verdict poor); more than 10 %, or not a number, `leaky_wall` (unusable), as before. `stalled` removed
  from `aerocore.h`, `status.hpp`, `SolverRun.swift`. A caution line under "Re-mesh the surface" when it is off
  (`MeshViews.swift`, uncompiled). The spec text in `Scripts/workflows/core-modules.workflow.js` now says what the
  parser and the report do (lenient read, `su2_would_misread`; the two wall-volume levels).
- The leak suggestion was refined before the answer: a plain 10 % passes a lost closed part (no wall faces off the
  boundary) without a word; the 2-10 % band shows it.
- Tests on Linux (GCC 13 + GNU ld, no VTK): 8 of 8 suites. `test_solver` 68 cases: the new D-037 case fails 4 checks
  with the old `status.cpp` and passes with the new. `test_volmesh` 32 cases: the wall-volume case rewritten (1.9 %
  nothing; 2.1 % and 9.9 % poor; 10.1 % unusable; +3 % poor; +11 % unusable; the coarse tiny mesh, −2.49 %, now
  poor). The changed C++ files compile clean under clang `-Wall -Wextra -Wpedantic`; the T7's two
  `-Wc++20-extensions` warnings at `test_status.cpp:570` are fixed (named references for `INFO`).
- Found: the results views do not carry mesh verdicts (`RunLabels`), so results on a mesh 2-10 % off show no mesh
  warning, as for meshes poor on cell quality today. In D-037 ("what it costs") and NEXT_SESSION item 9, for P12.
- For the T7 before merging: `Scripts/build-core.sh` (11 of 11), `Scripts/build-app.sh --no-test` (the caution line
  compiles; self-test 26 of 26), and a look at the line under Advanced with "Re-mesh the surface" off.

## 2026-12-15 16:20 CET — P16 / D-037: the review's five findings fixed (cloud session, same thread)

- One read-only reviewer at max effort (Opus; Fable out of credits) on PR 6. Status change: correct. Five findings on
  the wall check, all taken:
  1. Kept triangles (`plan.remeshSurface` false in `mesh-inputs.json`) are the wall itself (0.000002 %,
     `core-meshing.md`), so no wall size explains 2-10 %: their limit stays 2 % (unusable beyond). `read_expected_wall`
     reads the flag; only an explicit false tightens.
  2. A wall >10 % larger got the leak message, but a fill or a lost part takes whole closed parts out of the wall, so
     it can only shrink it. New code `wall_larger_than_surface` (unusable): another surface in `mesh-inputs.json`, or
     a wall far too coarse for concave parts. The leak message names a far too coarse wall too (remeshed only).
  3. Next to a limit the message printed "-2 %, more than 2 %": `wall_percent` adds digits (-2.0004 %).
  4. Spec item 6's test list and a lost space in item 3 (`core-modules.workflow.js`).
  5. The CLI went on silently with a 2-10 % mesh ("verdict poor" only): `pipelines.cpp` prints the report's warnings
     and errors ("mesh: report warning: …"). Syntax-checked with clang and GCC only (no VTK here); in D-037's costs.
- Tests: `test_volmesh` 32 cases, 15,598 assertions; new subcases (kept triangles, larger wall, digits at the limits)
  fail on the old `mesh_report.cpp` and pass on the new. Two `INFO` captures in the wall case were scoped (one pointed
  into a reassigned report: a failure there crashed instead of reporting). 8 of 8 suites; clang `-Wall -Wextra
  -Wpedantic` clean on the changed files.

## 2026-12-15 — Audit of spec section 10 before any wing run (cloud session, Opus 5.5 max in place of the advisor)

- The advisor has no credits until 1 January 2027; by the user's rule an Opus 5.5 max audit re-checked section 10's
  reading (item 2) and items 14-16 against `p14_wing.py`, the core, the CLI and SU2 8.6.0's source. SU2 8.6.0 built
  here (`Scripts/build-su2.sh`), two real runs of the core's `su2-tiny` wing case (3-D INC_EULER), outside the repo.
- Item 2: the reading stands; D-036's 0.1-order limit is not added (reasons in item 2's note). Found: at a 10-order
  target SU2 stopped after 100 of 3,000 iterations ("All convergence criteria satisfied", relrms[P] -10.02383735 and
  -10.11986978 on the last two rows) and the core said `maxIterations`: CL changed 0.192241192 and CD 0.18184457396
  over its 100-row window (the start-up transient), 2.3e-9 over the last 50 rows; P13's criterion with n = 33 passes.
  D-015 judges CL/CD from 100 rows, so a run that stops after 100-200 rows is "NOT converged" to the app. Not changed:
  a core decision for the user. The report now names why the literal test differs (`classification_differs_by_cause`).
- Item 14: a SIGTERM from outside the CLI: SU2 caught it after 75 rows, wrote its files, "Exit Success", exit 0; the
  core said `maxIterations`, so the CLI would exit 4 and the tool recorded the run for good (no rerun below the cap).
  Now "Interrupt signal" in `solver.log` makes a run not a result; `solve status` must exit 0 with its JSON and
  "state"; a history row that does not parse is recorded with `history_error` after SU2's crash or error stop (it
  stopped the tool with an exception) and is not a result after SU2's normal end.
- Item 15: `run NAME` reran at once at its own cap (`run H1-inv` would have run 3,000 + 6,000 before a look); it now
  pauses like `all`. Every `run.json` has `relrms_p` (last, lowest and its row, first row at the target).
- Item 16 (a)-(d) correct; added (e): one staged core for the batch (`binaries.json`, recorded by the first step; a
  step that finds others is not started; a core restaged during a step makes it not a result; evidence made before
  must match); `AEROTRACE_CLI_STAGE` in the shell refused.
- An independent read-only review (one Opus max subagent) found no blocker; its four points are fixed: two guards had
  no test (a mesh during which the core was restaged; a run on another core), a run not started left a mesh copy on
  the internal disk, an unreadable history after SU2's normal end was recorded with 0 rows (its rerun skipped), and
  the message for another core named a way on the tool does not have. Six mutations of the new guards each fail
  the tests.
- Item 16 (f), after the P16 thread's notice of D-037 (PR 6): a wall volume 2-10 % off becomes "poor" (CLI exit 0)
  there; the tool keeps 4.1's meaning (the core called it unusable when 4.1 was registered): such a mesh counts as
  failed. `mesh.json` records the verdict, issue codes, wall difference and `failed_because`.
- Tests: selftest 113, `test_p14_wing.py` 104, `test_p14_recheck_a.py` 89, each 0 failures on Python 3.13 and 3.9.25.
  The unfixed tool (develop 4e41dad) recorded each new fake fault as a result (two SIGTERM logs, `solve status` exit 1
  and no JSON, SU2_CFD restaged mid-run) and stopped with a ValueError on the unfinished history row.
- Not run here: Gmsh, the real CLI, the T7. No wing run made. Next: the T7 steps in NEXT_SESSION section 7 item P14,
  step 3, after this pull request is merged (the user's yes).

## 2026-12-16 — PRs 6, 7, 8 merged; P16 Mac checks

- `develop` fast-forwarded and pushed after: core 11/11 (no warnings), cli-e2e 19/19, package tests 212/212 and
  self-test 26/26, P14 tool suites 0 failures. The full `build-app.sh` passes on the T7 (DeepGuard rule made).
- The merge of PR 8 removed the ignored icon source PNG from the working tree; restored from
  `/Volumes/Samsung T7 SSD/aerotrace-backups/`.
- P16 check 2: `MeshingTools/gmsh-run.py` replaced by the tracked master (old copy in the backups folder).
- P16 check 3: `Scripts/build-su2.sh --build-only` passes on the Mac (8 jobs, 52 s, 266 MB scratch, arm64 binary
  sha256 59ee0528…, installed binary untouched, sha256 1bb05d4f…). Script STATUS lines not yet corrected.

## 2026-12-16 — the user's look at the app (PR 3, PR 6)

- Project "Mesh check": the quality histogram's columns start at zero; with "Re-mesh the surface" off the orange
  caution line shows (the user's screenshots, 07:32-07:33). Open on the Projects screen gives no visible feedback
  (usability, not fixed); double-clicking `.aerotrace` in Finder finds no application (packaging, P15).
