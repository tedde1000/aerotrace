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
