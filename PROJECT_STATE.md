# AEROTRACE — Project State

_Authoritative current state. Updated at every checkpoint. Last update: 2026-11-10 (session 1, during research)._

## Stage

**Stage 0 — Environment audit complete, technology research in progress, repository initialised.**
No application code exists yet.

## Environment (audited 2026-11-10)

| Item | Value |
|---|---|
| Machine | Mac mini, Apple M4 (4 performance + 6 efficiency cores), 24 GB |
| OS | macOS 27.2.1 (26B131), arm64 |
| Xcode | 27.2 (27B52) at `/Applications/Xcode.app`, Swift 6.4.2, Apple clang 21.0.0, macOS 27.2 SDK |
| Command Line Tools | 27.2 installed |
| Python | system 3.9.6 (`/usr/bin/python3`), `venv` works |
| Homebrew | 7.0.9 at `/opt/homebrew` (internal disk) — **not used for AEROTRACE dependencies** |
| Not installed | cmake, ninja, meson, MPI, gfortran, Gmsh, SU2, VTK, Blender, ParaView |
| Rosetta 2 | available (not needed so far) |
| OpenGL.framework | still present in macOS 27 (deprecated; AEROTRACE renders with Metal) |
| Xcode MCP bridge | `xcrun mcpbridge` present |
| Network | reachable (gmsh.info, GitHub, PyPI) |

### Storage

| Volume | Filesystem | Free | Notes |
|---|---|---|---|
| Internal (`/System/Volumes/Data`) | APFS | **~12 GB** (95 % used) | Less than the ~25 GB assumed. Treat as full. |
| Samsung T7 (`/Volumes/Samsung T7 SSD`) | APFS, case-insensitive, unencrypted, owners enabled | ~120 GB | Workspace volume. Path contains spaces. |

- Workspace root and git repository: `/Volumes/Samsung T7 SSD/aerotrace`
- Space-free alias used by build tools: `/Users/theodor/T7/aerotrace` (`~/T7` is an existing symlink to the volume)
- Xcode's global DerivedData location is already redirected to `/Volumes/Samsung T7 SSD/Xcode/DerivedData`
- The T7 also holds the user's own data (`3d models/` with Blender/GLB cars and aircraft, photo libraries). It is never modified.

## Completed functionality

- Workspace folder layout, `.gitignore`, `Scripts/env.sh`, `Scripts/setup-workspace.sh`
- Recovery documents (`CLAUDE.md`, this file, `NEXT_SESSION.md`, `SESSION_LOG.md`)

## Current implementation

None yet.

## Active tasks

1. Technology research (SU2, Gmsh, VTK, Xcode/Swift platform) — four research agents running.
2. Then: architecture decision, toolchain bootstrap on the T7, vertical slice.

## Outstanding problems / risks

- SU2 must be built from source for arm64 unless an official arm64 binary exists (being researched).
- Path with spaces may break third-party builds; mitigated by the `~/T7` alias.
- 3D boundary-layer (prism) meshing in Gmsh is fragile; first slice may ship without prism layers and must label results accordingly.

## Known bugs

None (no code).

## Architectural decisions (tentative until research confirms; final list in `Documentation/DECISIONS.md`)

- Native Swift/SwiftUI app; Metal viewport; no Kotlin/Compose.
- Portable C++ core (`AeroCore`) behind a plain C API; VTK used headless for IO and filters.
- Gmsh and SU2 run as separate child processes driven by generated `.geo` / `.cfg` files.
- Workspace root == repository root; heavy folders are git-ignored.

## Build status

Nothing to build yet.

## Last successful test

None yet.

## Immediate next actions

See `NEXT_SESSION.md`.
