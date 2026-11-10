# AEROTRACE — Handover for the next session

_Rewritten at every checkpoint. Last update: 2026-11-10, session 1, during research._

## 1. What AEROTRACE currently contains

Only the workspace skeleton and the recovery documents. No application code, no toolchain installed.

## 2. Most recently implemented

Repository initialised; `Scripts/env.sh` (workspace layout + cache redirection) and `Scripts/setup-workspace.sh`.

## 3. What currently works

- `source Scripts/env.sh` sets `AEROTRACE_ROOT`, the space-free alias `AEROTRACE_NOSPACE_ROOT` and tool/cache paths.

## 4. Broken or incomplete

- Research results are not yet written down (four agents were running when this was written).
  If the session ended before they finished, redo the research: SU2 (arm64 build, incompressible
  config, outputs), Gmsh (macOS ARM SDK, STL→box-domain `.geo` recipe, SU2 export), VTK (minimal
  headless static build), Xcode 27 (pbxproj with synchronized groups, MCP bridge, signing).
- No toolchain: cmake, ninja, Gmsh, SU2, VTK all still to be installed under the workspace.

## 5. Most relevant files

- `CLAUDE.md` — session protocol and hard rules
- `PROJECT_STATE.md` — audit results and tentative decisions
- `Scripts/env.sh` — paths

## 6. Commands to run first

```bash
cd "/Volumes/Samsung T7 SSD/aerotrace"
git status && git log --oneline -15
source Scripts/env.sh && echo "$AEROTRACE_NOSPACE_ROOT"
df -h / "/Volumes/Samsung T7 SSD"
```

## 7. Exact next task

1. Finish/redo research, write `Documentation/DECISIONS.md` and `Documentation/ARCHITECTURE.md`.
2. Bootstrap the toolchain on the T7: Python venv with cmake + ninja; Gmsh macOS-ARM SDK; SU2 built
   from source (serial, arm64); VTK minimal static build.
3. Prove the physics pipeline by hand (wing STL → Gmsh → SU2 incompressible at 30 m/s, 5° → VTU),
   then encode it in the C++ core and CLI, then build the SwiftUI app on top.

## 8. Decisions that must not be reversed without justification

- Everything large lives on the T7; internal disk is effectively full (~12 GB).
- Native Swift/SwiftUI + Metal; C++ core behind a C API; Gmsh and SU2 as child processes
  (licence isolation + replaceable engines); VTK headless only.
- Results are never faked. Limitations (inviscid, unresolved boundary layer, unconverged) are labelled.
