# AEROTRACE — Roadmap

Status: ✅ done · 🚧 active · ⬜ not started. Dates are when the status last changed.

The guiding rule from the brief: a working end-to-end workflow beats many unfinished
features. Milestones M1–M6 are the vertical slice; everything after is breadth.

## Milestones

### M0 — Foundations ✅ (2026-11-11)
- ✅ Environment and storage audit
- ✅ Workspace layout on the T7, git repository, recovery documents
- ✅ CMake 4.4.4 + Ninja 1.13.2 in a virtual environment on the T7
- ✅ Architecture and decisions written down
- ✅ Engines on the T7: SU2 8.6.0 (arm64, built from source), Gmsh 4.15.2
- ✅ VTK 9.7.2 minimal headless static build
- 🚧 Engines and app may touch the T7 directly: a DeepGuard rule per program, the user's decision (D-023; a signing
  identity alone does not help). The app has one (2026-11-17); the engines, the CLI and the core tests do not

### M1 — Tracer bullet: the physics pipeline by hand ✅ (2026-11-11)
- ✅ Wing STL generator (NACA 4-digit, watertight)
- ✅ Tested Gmsh recipe: STL → far-field box → tetrahedral mesh → `.su2`
- ✅ SU2 incompressible inviscid run at 30 m/s, 5°: CL 0.305 (plausible), CD unphysical on the draft mesh
- ✅ Observed output fields, history columns, forces breakdown layout
- 🚧 Mesh refinement study
- ⬜ RANS-SA run; stop-signal test

### M2 — AeroCore v0 and the `aerotrace` CLI ✅
- ✅ C API and case schema; atmosphere, flow state, case validation; render-mesh types
- ✅ geometry, domain + meshing, mesh inspection, solver modules (built 2026-11-11 to 11-17)
- ✅ Geometry import (STL, OBJ, PLY, glTF/GLB), welding, validation report, transform
- ✅ Domain box, `.geo` generation, mesh statistics and quality
- ✅ ISA atmosphere, Reynolds / Mach, case validation
- ✅ SU2 config generation, history / forces parsing, convergence verdict
- ✅ Results: fields, surface extraction, slices, isosurfaces, streamlines, probe, force cross-check (session 11)
- ✅ CLI: stage A (every command without engines) and stage B (Gmsh/SU2 jobs, `mesh run`, `solve run`, `run`,
  end to end through the launcher, `Scripts/cli-e2e.sh`), session 11
- Open: the user's decisions in `NEXT_SESSION.md` section 4 (items 11–14)

### M3 — Application shell 🚧 (built and tested headless 2026-11-17; waits for the user to look at it)
- ✅ Xcode project, app lifecycle, navigation (Home, Projects, Geometry, Simulation, Results, Analysis, Settings)
- ✅ Project create / open / save (`.aerotrace` package; kept meshes per D-022)
- ✅ Settings registry, searchable Settings section, project overrides
- ✅ Storage monitor (drive presence, free space, access), logging
- ⬜ Looked at on the Mac (needs the user); the T7 workspace is usable since the user's DeepGuard rule (D-023)

### M4 — Viewport and geometry 🚧 (built and tested headless 2026-11-18; close-out P2 done the same day; **not marked done: waits for the user's first look at the app**, NEXT_SESSION.md section 4, item 17)
- ✅ Metal renderer, camera, wireframe, picking (slice 2, `reports/app-viewport.md`)
- ✅ Import, inspect, validation panel, scale / orientation (slice 1, `reports/app-geometry.md`); ✅ editing rotation and translation (P2, `reports/m4-closeout.md`)

### M5 — Simulation workflow 🔶 (slice 1, the domain editor, built 2026-11-18; P6-P8 open)
- ⬜ Domain editor with live preview
- ⬜ Mesh presets (Draft, Balanced, High quality, Custom), mesh preview, quality report, cost estimate
- ⬜ Fluid, flow and solver panels (basic / advanced)
- ⬜ Run, monitor (residuals, coefficients, log), cancel

### M6 — Results and analysis ⬜
- ✅ Surface and slice colouring by any available field, colour maps, legends, ranges (built and tested headless in P9 and P10, `reports/app-results.md`; not yet looked at on screen)
- ✅ Streamlines (P10, headless; the core's default seeds)
- ✅ Forces and coefficients with pressure / viscous split, convergence plots (P11, headless: SU2's beside the core's own integration)
- ✅ Point probe (P10, headless)
- ✅ Reopen saved results without rerunning (P11, headless: a fresh model reads the run folder unchanged)

### M7 — Validation 🚧 (validation 1, P13, done 2026-12-08)
- ✅ NACA 0012, 2-D RANS-SA vs NASA Turbulence Modeling Resource (CL, CD, Cp, Cf): VALIDATION.md V-7
- ⬜ Laminar flat plate vs Blasius
- ⬜ Mesh-independence and far-field-distance studies for the 3-D wing
- ⬜ `Documentation/VALIDATION.md` with conditions, references and honest error figures

### M8 — Packaging ⬜
- ⬜ Engines and core embedded in the `.app`; relocatable; licence texts shipped
- ⬜ Signing and notarisation path documented; DMG

## After the vertical slice

| Area | Items |
|---|---|
| Performance | MPI build of SU2 for multi-core runs; resource profiles; memory estimates |
| Meshing | Prism boundary layers in 3-D; refinement regions; ground-vehicle domain (moving ground, wheels) |
| Geometry | STEP (OpenCASCADE via Gmsh), 3MF, Blender `.blend` through Blender's command line; repair tools |
| Physics | Transient runs and pathlines; compressible solver; wall functions; DES where supported |
| Analysis | Angle-of-attack and speed sweeps, polars, run comparison, reports |
| Export | CSV, VTU, images, mesh formats, aerodynamic report |
| Platform | Windows application reusing AeroCore, the CLI and the project format |

## Schedule reality check

The brief's target was a working prototype in the week of 10–16 November 2026. Development
runs inside Claude Pro's 5-hour usage windows, which is the real pacing constraint. Order of
work therefore follows risk: engines and the physics pipeline first (M0–M1), then the core
with a headless end-to-end run (M2), then the application on top (M3–M6).
