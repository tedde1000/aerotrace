# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-11-12 10:00 CET (session 7: volmesh module, reviewed)._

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
- Weekly allowance on 2026-11-12 10:00 CET: all models 84 %, Fable 85 % (resets 2026-11-16 20:00 CET).
  At this rate only one more module fits before the reset; do it without a review, or wait.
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
  `model`, `render`, `solver` (session 6) and **`volmesh`** (session 7) with their C glue and tests; interface header for
  geometry (`src/geometry/trimesh.hpp`); job-spec helper (`src/model/tools.hpp`).
- Real solver output for unit tests: `Source/Core/tests/data/su2-tiny/` and the solver module's
  own fixtures in `Source/Core/tests/data/solver/`.
- Complete written specifications for the remaining modules: `Scripts/workflows/core-modules.workflow.js`.

No Swift code exists. Modules `geometry`, `domain`, `meshing`, `results` and the CLI do not exist yet.

## 2. Most recently done

Session 7: the `volmesh` module (SU2 mesh reader, quality, mesh report and verdict, boundary and
slice render meshes, `aero_meshing_report_json` / `aero_volume_mesh_*` glue), tested against the
real tiny mesh with independent Python values and on four large real Gmsh meshes, reviewed by two
agents and corrected. Details, deviations and questions: `Documentation/reports/core-volmesh.md`.
Session 6: the `solver` module (`Documentation/reports/core-solver.md`).

## 3. What currently works

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace" && Scripts/build-core.sh   # 100% tests passed out of 6
```
- Gmsh: `/usr/bin/python3 -I MeshingTools/gmsh-run.py <script.geo> -nt 8 -log <log> -`
- SU2: only against files on the internal disk (see 4.1). Copy the binary and the case to the
  session scratch directory, run there, copy results back with `cp`.

## 4. Broken, blocked or waiting for the user

1. **macOS denies ad-hoc-signed programs file access on the T7** (D-012). Workarounds are in
   place for Gmsh, core tests and SU2. The likely real fix is a code-signing identity
   (Xcode ▸ Settings ▸ Accounts ▸ add Apple ID ▸ Manage Certificates ▸ Apple Development),
   then sign engines, test binaries and the app and re-test. **Only the user can do this.**
2. **Graphify cannot be used from a session at the moment.** Hooks and the `## graphify` section in
   `CLAUDE.md` are installed (2026-11-11, user's OK). But `graphify query` fails with
   `[Errno 1] Operation not permitted` reading `graphify-out/graph.json` (session 6, twice, also via
   `~/T7/aerotrace`), `graphify update .` is killed with exit 137, and the hook-triggered rebuild
   dies the same way, so the graph is stale since 2026-11-11 11:12. Same D-012 pattern (Graphify
   runs in an ad-hoc-signed uv Python). Next try: `/usr/bin/time -l graphify update .` and
   `GRAPHIFY_MAX_WORKERS=1`, or move `graphify-out/` to the internal disk via a symlink.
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
   do); `naca0012_2d.geo` names its wall `airfoil` but the report requires `wall` (decide before the
   meshing module fixes marker names); drop the specification's parser leniency, which SU2 does not
   share (such files are now flagged unusable).

## 5. Most relevant files

- `Source/Core/include/aerocore.h` — the contract
- `Source/Core/src/model/case.hpp`, `src/model/tools.hpp`, `src/geometry/trimesh.hpp`
- `Source/Core/src/solver/` — the first module built from a specification; use it and
  `tests/solver/` as the pattern
- `Source/Core/CMakeLists.txt` — modules appear automatically (`src/<module>/*.cpp`,
  `tests/<module>/*.cpp`, `src/api/api_<module>.cpp`)
- `Scripts/build-core.sh` — `--target test_<module>` for one module
- `Scripts/workflows/core-modules.workflow.js` — the module specifications (`VOLMESH`, `MESHING`, `GEOMETRY`)
- `Documentation/research/gmsh.md`, `tracer-bullet.md`, `vtk.md`; `Documentation/VALIDATION.md`

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"
git status && git log --oneline -8
Scripts/build-core.sh
```

## 7. Exact next task

1. **`domain` + `meshing` modules** (queue task 3 in `OPUS_GUIDE.md`, estimate 30–35 % of a 5-hour
   window, more with a review). Specification: the `MESHING` constant in
   `Scripts/workflows/core-modules.workflow.js`. They write the inputs `volmesh` checks:
   `mesh-inputs.json` with `surface.enclosedVolume`, markers `wall` and `farfield`. Start a fresh
   session for it (session 7 ended at about 500k tokens).
2. Then `geometry`, integration (link everything and drive the real chain
   through the C API from a `ctypes` script under `/usr/bin/python3`), `results`, CLI, Swift app.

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
