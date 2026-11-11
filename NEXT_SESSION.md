# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-11-11 19:40 CET (session 5: usage gate stop, Graphify hooks)._

## 0. Read this first: usage is the schedule

**How to work is defined in `OPUS_GUIDE.md`: check usage, do one task, commit, report, stop.**

Development runs on Claude Pro. Measured on 2026-11-11:
- One module-implementation agent (60–80 tool calls) costs roughly a third of a 5-hour window.
- Three times, agents launched four at a time were cut off by the limit and lost everything.
- Resuming a very long conversation costs half a window by itself. **Keep sessions short and
  start fresh ones**; the documents in this repository carry the context.
- Weekly allowance when this was written: all models 52 % used, Fable 85 % used (resets
  2026-11-16 20:00 CET).

Rules that follow:
1. Call the usage tool before launching anything. Never run more than one or two agents at once.
2. Prefer Sonnet/Opus for implementation agents and for routine lead work; spend Fable only on
   design questions and reviews.
3. Agents must write code to disk early and write a report file before returning.
4. If a workflow stalls on a limit, stop it explicitly. Do not leave it to retry.

## 1. What AEROTRACE currently contains

- Workspace + git repository on the T7 (`develop`), recovery documents, architecture,
  decisions (D-001…D-014), roadmap, validation record.
- Toolchain on the T7: CMake (venv), VTK 9.7.2 static headless (`Libraries/vtk`), Gmsh 4.15.2
  SDK (`MeshingTools/gmsh`), **SU2 8.6.0 arm64 serial** (`Solvers/su2/bin/SU2_CFD`, built from
  source 2026-11-11).
- Proven by hand: wing STL → Gmsh → SU2 → `.vtu` + forces. Mesh study in
  `Documentation/VALIDATION.md` (lift converged to ~3 %, drag not converged).
- AeroCore foundation (`Source/Core`): `aerocore.h` (full C API contract), modules `common`,
  `physics`, `model`, `render`, their C glue and tests; interface header for geometry
  (`src/geometry/trimesh.hpp`); job-spec helper (`src/model/tools.hpp`).
- Real solver output for unit tests: `Source/Core/tests/data/su2-tiny/`.
- Complete written specifications for four modules: `Scripts/workflows/core-modules.workflow.js`.

No Swift code exists. Modules `geometry`, `domain`, `meshing`, `volmesh`, `solver`, `results`
and the CLI do not exist yet.

## 2. Most recently done

SU2 build and first real runs; mesh study; module specifications; contracts for parallel work.

## 3. What currently works

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace" && Scripts/build-core.sh   # 100% tests passed out of 4
```
- Gmsh: `/usr/bin/python3 -I MeshingTools/gmsh-run.py <script.geo> -nt 8 -log <log> -`
- SU2: only against files on the internal disk (see 4.1). Copy the binary and the case to the
  session scratch directory, run there, copy results back with `cp`.

## 4. Broken, blocked or waiting for the user

1. **macOS denies ad-hoc-signed programs file access on the T7** (D-012). Workarounds are in
   place for Gmsh, core tests and SU2. The likely real fix is a code-signing identity
   (Xcode ▸ Settings ▸ Accounts ▸ add Apple ID ▸ Manage Certificates ▸ Apple Development),
   then sign engines, test binaries and the app and re-test. **Only the user can do this.**
2. **Graphify:** git hooks (`graphify hook install`) and the `## graphify` section in `CLAUDE.md`
   are installed (2026-11-11, user's OK). `graphify claude install` gets `EPERM` reading
   `CLAUDE.md` on the T7 (D-012), so the section was appended from Graphify's own template.
   Its PreToolUse hook is installed too (`.claude/settings.json`, advisory `additionalContext`,
   seen working live). **Broken:** `graphify update .` is killed with exit 137 and no output, and
   the hook-triggered background rebuild dies the same way (empty `~/.cache/graphify-rebuild.log`),
   so `graph.json` is still from 2026-11-11 11:12 and stale. Two attempts, not investigated.
   Next try `/usr/bin/time -l graphify update .` (time, peak memory) and `GRAPHIFY_MAX_WORKERS=1`.
3. `Scripts/build-su2.sh` is the agent's untested script. The procedure that worked: copy the
   source tree to a directory on the internal disk, `python meson.py setup build ...` with the
   build directory **inside** the source root (or symlink `Common`, `SU2_CFD`, `externals` next
   to the build directory), `ninja -C build install`, copy `SU2_CFD` to `Solvers/su2/bin`.
   Rewrite the script accordingly.
4. `Scripts/gmsh-run.py` is an unchecked copy; use `MeshingTools/gmsh-run.py`.
5. Vendored headers dominate the Graphify graph.
6. `Source/Core/tests/data/solver/` (76 KB: SU2 option lists, two `.cfg` files, a `tiny/` run)
   is the `solver` spec's own fixture folder and is still untracked. Commit it with the module.
7. A session in this setup starts at about 150k tokens before any work (plugins, connectors
   and skills unrelated to AEROTRACE), so a module run will pass the guide's 250k mark.
   Switching off unused plugins for this project is the user's call.

## 5. Most relevant files

- `Source/Core/include/aerocore.h` — the contract
- `Source/Core/src/model/case.hpp`, `src/model/tools.hpp`, `src/geometry/trimesh.hpp`
- `Source/Core/CMakeLists.txt` — modules appear automatically (`src/<module>/*.cpp`,
  `tests/<module>/*.cpp`, `src/api/api_<module>.cpp`)
- `Scripts/build-core.sh` — `--tree NAME --target test_<module>` for isolated parallel builds
- `Scripts/workflows/core-modules.workflow.js` — the four module specifications
- `Documentation/research/gmsh.md`, `tracer-bullet.md`, `vtk.md`; `Documentation/VALIDATION.md`

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"
git status && git log --oneline -8
Scripts/build-core.sh
ls Documentation/reports 2>/dev/null   # reports of module agents, if any ran
```

## 7. Exact next task

1. Implement the four specified modules, **one agent at a time**, cheapest first:
   `Workflow({scriptPath: "Scripts/workflows/core-modules.workflow.js", args: {modules: ["solver"]}})`,
   then `["volmesh"]`, `["meshing"]`, `["geometry"]` (or write them directly). Each agent uses
   its own build tree and writes `Documentation/reports/core-<module>.md`. Review each result
   (read the report, run its test target) and commit before starting the next.
2. Integrate: `Scripts/build-core.sh` must build every module, link `libAeroCore.dylib` with
   all glue files and pass all tests. Then run the real chain through the C API from a small
   host (a Python `ctypes` script under `/usr/bin/python3` can touch the T7; a native binary
   cannot until signing is solved): load `wing.stl` → validate → prepare mesh job → run Gmsh →
   mesh report → prepare solver job → run SU2 → status and forces.
3. Specify and implement the `results` module (VTK: read `flow.vtu` / `surface_flow.vtu`,
   field catalogue with units, surface, slice, streamlines, isosurface, probe, independent
   force integration). Field names observed: `Density`, `Pressure`, `Pressure_Coefficient`,
   `Velocity` (3 components); viscous runs add more.
4. CLI, then the Swift app (roadmap M3–M6).

## 8. Decisions and lessons that must not be lost

- `Documentation/DECISIONS.md` is binding: Swift/SwiftUI + Metal; C++ core behind the C API;
  Gmsh and SU2 as child processes; VTK headless; T7 first; surface patches along sharp edges
  are produced by the core; draft results are labelled indicative.
- CMake uses Unix Makefiles (Ninja is ad-hoc signed and cannot read the T7).
- SU2 8.6.0 builds only with the build directory inside the source root.
- Subagents are refused permission to run downloaded binaries and external build scripts;
  the lead session has to run Gmsh and SU2.
- Never fake results; lift from draft meshes is indicative, drag is not usable (V-1).
