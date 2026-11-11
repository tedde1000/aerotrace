# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-11-11 ~11:40 CET (session 2, SU2 build in progress)._

## 1. What AEROTRACE currently contains

- Workspace + git repository on the T7 (`develop` branch), recovery documents, architecture,
  decisions, roadmap.
- **Toolchain on the T7:** CMake 4.4.4 (venv), VTK 9.7.2 minimal static build
  (`Libraries/vtk`), Gmsh 4.15.2 SDK (`MeshingTools/gmsh`), SU2 v8.6.0 **source**
  (`Dependencies/src/SU2`). SU2 is not installed yet (see 4).
- **Tested meshing recipes** (`Validation/tracer/*.geo`, `Validation/tools/make_wing_stl.py`,
  `Scripts/gmsh-run.py`, `Scripts/gmsh-meshcheck.py`): 3-D wing in a far-field box → 195,436
  tets → valid `.su2`; 2-D NACA 0012 with quad boundary layer.
- **AeroCore foundation** (`Source/Core`): C API contract (`include/aerocore.h`), modules
  `common`, `physics` (ISA atmosphere), `model` (case schema, validation, presets, placement
  matrix, flow state), `render` (render mesh, ray cast), C glue for those, doctest suites.
- Verified findings: `Documentation/research/{gmsh,vtk,su2,tracer-bullet}.md`.
- Graphify 0.9.106 knowledge graph of the code in `graphify-out/` (git-ignored; rebuild with
  `graphify update .`, no LLM cost).

No application (Swift) code exists yet. No simulation has been run yet.

## 2. Most recently implemented

Core foundation + its unit tests; SU2 arm64 build started from source.

## 3. What currently works

- `Scripts/build-core.sh` → configures (Unix Makefiles), builds, runs the 4 test suites
  (common, physics, model, render), installs `libAeroCore.dylib` to `Build/core/install`.
- Gmsh through `Scripts/gmsh-run.py` (runs Gmsh's API inside Apple's `/usr/bin/python3`).
- VTK links statically into the core (`find_package` succeeds).

## 4. Broken, blocked or incomplete

1. **macOS denies ad-hoc-signed programs file access on the T7** (`EPERM` on open/rename;
   Apple-signed and Developer-ID-signed programs are fine; the same ad-hoc program works on
   internal-disk files). Affects: Gmsh's own `bin/gmsh`, Ninja, a locally built `SU2_CFD`,
   our test binaries and CLI, probably the ad-hoc-signed app. Current workarounds:
   - Gmsh: `Scripts/gmsh-run.py` (Apple-signed Python host).
   - Core tests: `build-core.sh` stages test temp/data on the internal disk.
   - SU2: built and run in a scratch directory on the internal disk (temporary).
   **Real fix (needs the user):** a code-signing identity (free "Apple Development"
   certificate via Xcode ▸ Settings ▸ Accounts) so tools and app can be signed, then re-test.
   Unverified until an identity exists.
2. **SU2:** official macOS release binary is x86_64 only and unsigned. Building arm64 from
   source (serial, no MPI). Check `Solvers/su2/bin/SU2_CFD`; if missing, redo the build:
   see `Scripts/build-su2.sh` and section 6.
3. **Tracer bullet not run:** configs are ready in `Validation/tracer/` and checked against
   the SU2 source, but no solver run exists yet, so output field names, history header and
   convergence behaviour are still unobserved.
4. Core modules still missing: `geometry`, `domain`, `meshing`, `solver`, `results`, CLI.
5. Graphify's always-on `CLAUDE.md` section and post-commit hook are **not** installed (the
   permission classifier treats them as persistence; the user must OK them).
6. Vendored `third_party` headers dominate the Graphify graph; exclude them when convenient.

## 5. Most relevant files

- `Source/Core/include/aerocore.h` — the contract every module implements
- `Source/Core/src/model/case.hpp` — case schema (v1)
- `Source/Core/CMakeLists.txt` — per-module static libs, tests, shared lib; modules appear
  automatically when `src/<module>/*.cpp` exists; glue goes in `src/api/api_<module>.cpp`
- `Documentation/research/gmsh.md` — recipes, failure signatures, sizing rules of thumb
- `Documentation/research/tracer-bullet.md` — solver setup, expected CL ≈ 0.34, presets (provisional)
- `Documentation/DECISIONS.md`, `Documentation/ARCHITECTURE.md`

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"
git status && git log --oneline -10
source Scripts/env.sh
Scripts/build-core.sh                 # expect: 100% tests passed, 0 tests failed out of 4
ls Solvers/su2/bin/SU2_CFD            # is the solver installed?
```

## 7. Exact next task

1. Finish SU2: install the arm64 `SU2_CFD` to `Solvers/su2/bin`, run
   `Validation/tracer/wing_inc_euler.cfg` (mesh: `Validation/runs/tracer-mesh/wing.su2`),
   record CL/CD, the `.vtu` array names and the `history.csv` header in
   `Documentation/research/tracer-bullet.md`. Expected CL ≈ 0.30–0.42.
2. Implement core modules against `aerocore.h` (suggested split, disjoint directories):
   geometry (+ `api_geometry.cpp`), domain + meshing, solver + results; then the CLI.
3. Then the Swift app (see `Documentation/ROADMAP.md`, M3–M6).

## 8. Decisions and lessons that must not be lost

- Everything large on the T7; build paths via `~/T7/aerotrace` (no spaces).
- Swift/SwiftUI + Metal app; C++ core behind the C API; Gmsh and SU2 as child processes;
  VTK headless only. See `Documentation/DECISIONS.md`.
- **Ninja cannot be used on the T7** (ad-hoc binary). CMake uses Unix Makefiles.
- **Usage budget is the real schedule.** Stop stalled workflows explicitly (they retry after
  every limit reset and burn the allowance). Keep agent batches small, on cheaper models,
  writing reports to disk. Subagents are refused permission to run downloaded binaries and
  external build scripts; the lead session has to run those.
- Never fake results; label inviscid / under-resolved / unconverged results.
