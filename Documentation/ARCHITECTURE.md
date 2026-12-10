# AEROTRACE — Architecture

_Describes the intended architecture and, section by section, what exists today.
Status markers: ✅ implemented · 🚧 in progress · ⬜ planned. Last update: 2026-11-11._

## 1. Overview

```
┌────────────────────────── AeroTrace.app  (Swift 6 · SwiftUI · macOS 15+) ───────────────────────┐
│  UI            Home · Projects · Geometry · Simulation · Results · Analysis · Settings          │
│  Viewport      Metal renderer: scalar-mapped surfaces, slices, streamlines, picking             │
│  Services      ProjectStore · SettingsStore · JobRunner · StorageMonitor · Log                  │
│  Core bridge   Swift wrapper over the C API (handles → classes, buffers → Metal buffers)        │
└──────────────▲──────────────────────────────────────────────────────────────────────────────────┘
               │  C API  (aerocore.h): opaque handles · JSON for structured data · raw buffers
┌──────────────┴─────────── libAeroCore  (C++17 · CMake · portable) ──────────────────────────────┐
│  geometry   import STL/OBJ/PLY/glTF/GLB · weld · validate · transform · export watertight STL    │
│  domain     model bounds → far-field box · reference length / area                              │
│  meshing    Gmsh .geo generation · mesh statistics and quality                                  │
│  physics    ISA atmosphere · Sutherland viscosity · Reynolds / Mach · case validation           │
│  solver     SU2 .cfg generation · history / forces parsing · convergence verdict                │
│  results    VTU reading · field catalogue · derived fields · surfaces · slices · streamlines ·  │
│             point probing · independent force integration                                       │
│  private dependencies: VTK 9.7 (headless, static), nlohmann/json                                │
└──────────────┬──────────────────────────────────────────────────────────────────────────────────┘
               │  files in a run directory
        ┌──────┴───────┐   mesh.su2   ┌───────────────┐   flow.vtu · surface_flow.vtu
        │ gmsh process │ ───────────▶ │ SU2_CFD process│ ─▶ history.csv · forces_breakdown.dat
        └──────────────┘              └───────────────┘
```

A second host of the same core is the **`aerotrace` command-line tool** (C++): it runs the
whole pipeline headless and is what validation and regression runs use.

## 2. Modules

| Module | Responsibility | Location | Language | Status |
|---|---|---|---|---|
| App / UI | Windows, navigation, panels, toolbars | `Source/App/AeroTrace/UI` | Swift / SwiftUI | ✅ M3 |
| Viewport | Metal renderer, camera, picking, overlays | `Source/App/AeroTrace/Viewport` | Swift + Metal | ⬜ |
| Core bridge | Swift wrapper over `aerocore.h` | `Source/App/AeroTrace/CoreBridge` | Swift | ✅ M3 |
| Model | Codable project / case / settings types | `Source/App/Packages/AeroTraceKit` (`AeroModel`) | Swift | ✅ M3 |
| Services | Project store, settings store, job runner, storage monitor, logging, mesh store | `AeroTraceKit` (`AeroServices`) | Swift | ✅ M3 |
| App state | Lifecycle, navigation, open project, recents (D-021) | `AeroTraceKit` (`AeroApp`) | Swift | ✅ M3 |
| Geometry, domain, meshing, physics, solver, results | see diagram | `Source/Core` | C++17 | ⬜ |
| CLI | Headless pipeline | `Source/Core/cli` | C++17 | ✅ |
| Engines | Gmsh 4.15.2, SU2 8.6.0 (external executables) | `MeshingTools/`, `Solvers/` | — | 🚧 |

`AeroModel` and `AeroServices` are pure Swift with no C dependency, so they build and test
with `swift build` / `swift test` without the Xcode project. Anything touching the C API or
Metal lives in the app target.

## 3. Contracts between modules

**C API (`Source/Core/include/aerocore.h`).** Rules: every function returns a status code and
reports details through `aero_last_error()`; structured inputs and outputs are UTF-8 JSON
strings; bulk data is exposed as pointers + counts that stay valid until the owning handle is
released; no C++ types, no VTK types, no exceptions cross the boundary; the library is
thread-safe per handle.

**Case model (`case.json`).** One JSON document describes a simulation completely: geometry
reference and transform, reference values, fluid, flow, domain, mesh settings, solver
settings. The app edits it, the project stores it, the core consumes it. Schema is versioned
(`"schema": 1`); the core validates it and returns structured issues (errors, warnings).

**Engine adapters.** For each engine the core offers `prepare` (write inputs into a run
directory and return a *job spec*: executable role, arguments, working directory,
environment, expected outputs) and `parse` functions (progress, history, results). The host
runs the process. Adding an engine means adding an adapter; UI and project format do not change.

**Render data.** The core returns *render meshes*: float32 positions and normals, uint32
indices (triangles or line segments) and named float32 per-vertex scalar arrays with their
ranges. The viewport knows nothing about solvers or VTK.

## 4. Life of a simulation

1. **Import.** Core reads the file, welds vertices, triangulates, computes bounds and a
   validation report (open edges, non-manifold edges, inconsistent orientation, degenerate
   and duplicate triangles, components, enclosed volume).
2. **Prepare.** User sets unit scale, orientation (which model axis is forward / up),
   position; the app previews through the same transform the core will apply.
3. **Domain.** Core computes the far-field box from the body's bounds in the model frame
   (the placement without its rotation, D-032) and the upstream / downstream / lateral /
   vertical distances.
4. **Mesh.** Core writes the watertight STL (model frame) and the `.geo` script; the host runs
   Gmsh; the core reads the mesh and reports counts and quality, flagging unsuitable elements.
5. **Solve.** Core writes the SU2 config from `case.json`, with the free stream turned into the
   mesh frame when the case has a rotation; the host runs `SU2_CFD`, tails `history.csv`
   through the core's parser and shows residuals and force coefficients live, on the case's
   wind axes.
6. **Results.** Core opens the VTU files (turned to wind axes when the run records a
   rotation), lists the available fields with units and ranges, and produces surfaces,
   slices, streamlines and probes on request. Forces come from the solver's breakdown and
   are cross-checked by an independent surface integration.
7. **Persist.** Every run folder is immutable and self-describing (exact config, engine
   versions, timings, convergence verdict), so results reopen without rerunning.

## 5. Conventions

- **Units:** SI internally and on disk. Display units are a presentation setting.
- **Axes:** X downstream, Y spanwise, Z up; right-handed. Angle of attack rotates the
  freestream in the X–Z plane, sideslip in the X–Y plane.
- **Frames (D-032, `Documentation/CFD_METHODS.md` section 1):** two frames.
  - *Wind axes* hold everything shown to the user: the case's α, β and moment origin, the
    placed surface (P = T·R·A·S, `aero_case_placement_matrix`), forces, coefficients and
    results.
  - *The model frame* (= the mesh frame, M = T·A·S: the placement without its rotation R)
    holds `surface.stl`, `domain.geo`, the mesh and SU2's own files. The rotation is the
    model's attitude, computed as a flow angle: SU2 gets the free stream turned by Rᵀ.
  - W = T·R·T⁻¹ maps the mesh frame to wind axes. The core applies it to the domain box and
    to results at open; hosts apply it to kept-mesh previews (`aero_case_mesh_to_wind_matrix`).
    At zero rotation the frames coincide and nothing is converted.
- **Coefficients:** forces are non-dimensionalised with ½ρV²·S_ref; moments additionally with
  L_ref about the stated origin. `S_ref`, `L_ref` and the origin are stored with every result.
- **Honesty flags:** every result carries the physics model, the convergence verdict and,
  for viscous runs, the achieved y+ range; the UI shows these next to the numbers.

## 6. Project format

```
Name.aerotrace/
  manifest.json                 format id, schema version, project id, name, dates, cases
  geometry/                     imported originals + normalised surface
  cases/<case-id>/
    case.json                   the case model
    meshes/<mesh-id>/           kept meshes (D-022): surface.stl, domain.geo, mesh-inputs.json, mesh.su2,
                                gmsh.log, mesh-report.json, mesh-key.json; immutable once committed
    meshes/.staging/            the mesher's working directory while a mesh is prepared or made
    runs/<run-id>/              config.cfg, case.snapshot.json, solver.log, history.csv,
                                flow.vtu, surface_flow.vtu, forces_breakdown.dat, run.json
  views/                        camera, active field, colour map, slices, streamline seeds
  exports/
```

## 7. Viewport

`MTKView` hosted in SwiftUI. Draws render meshes with a shared colour-map texture; field,
range and colour map are uniforms. Orbit / pan / zoom camera with fit-to-bounds and standard
views; 4× MSAA; wireframe overlay; transparent surfaces; line rendering for streamlines and
feature edges. Picking casts a ray in the app, and the core returns the field values at the
hit point together with whether they are nodal or interpolated. Legends, axis triad labels
and probe read-outs are SwiftUI overlays.

## 8. Settings and storage

Settings are declared once in a registry (key, category, title, description, type, default,
range, unit, scope). The Settings section, search, tooltips, reset and the project-override
mechanism are all generated from it. Global values live in the user's preferences; project
overrides live in the project manifest.

The **workspace root** (default: this folder on the T7) holds projects, caches, temporary
files, logs and engines. `StorageMonitor` watches mount/unmount and free space, warns before
large operations, stops jobs whose storage disappeared and never silently falls back to the
internal disk.

## 9. Concurrency

Swift 6 strict concurrency. UI state is `@MainActor` and `@Observable`. Long work (core calls,
file IO) runs off the main actor; jobs are child processes surfaced as `AsyncStream`s of
events and are cancellable. Each core handle is used from one task at a time.

## 10. Build

- `Scripts/setup-workspace.sh` — the unversioned folders and Gmsh's wrapper; `Scripts/build-vtk.sh` and
  `Scripts/build-su2.sh` — VTK and SU2 from source. The Gmsh SDK (`Documentation/research/gmsh.md` has the
  commands) and the CMake venv have no script.
- `Scripts/build-core.sh` — CMake + Unix Makefiles (D-023) → `Build/core/install` (`libAeroCore.dylib`,
  `aerocore.h`, `aerotrace` CLI).
- `Source/App/AeroTrace.xcodeproj` — the app; links and embeds `libAeroCore.0.dylib`.
  `Scripts/build-app.sh` tests the package `AeroTraceKit` hostless, builds the app (DerivedData `Build/DerivedData`
  on the T7) and runs `AeroTrace --self-test` from a copy staged on the internal disk (D-021);
  `Scripts/run-app.sh` stages and opens the app.
- `Scripts/doctor.sh` — verifies drive, free space and every tool.

## 11. Testing

- **Core:** doctest unit tests (geometry validation on known-bad meshes, ISA values, config
  generation golden files, history parsing) + end-to-end pipeline tests driven by the CLI.
- **Swift:** Swift Testing for `AeroModel` / `AeroServices` (Codable round-trips, settings
  registry, project store, job runner against a fake executable).
- **Rendering:** off-screen render to PNG for visual checks.
- **Physics:** `Documentation/VALIDATION.md` cases run through the CLI.

## 12. Future Windows application

Reuses `libAeroCore`, the CLI, the project format and the engines (Gmsh and SU2 both ship
Windows builds). Needs its own UI and renderer. Nothing in `Source/Core` may include an Apple
header.
