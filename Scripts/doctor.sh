#!/bin/bash
# Start-of-session check (CLAUDE.md, step 3): the drive, free space, the toolchain and the built pieces.
#
#   Scripts/doctor.sh
#
# Read-only. Prints one line per item and exits 1 only when the workspace itself is not reachable.
# It does not run any tests (build-core.sh, build-app.sh and cli-e2e.sh do).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=env.sh
source "$ROOT/Scripts/env.sh"
aerotrace_require_drive || exit 1
R="$AEROTRACE_NOSPACE_ROOT"

line() { printf '  %-22s %s\n' "$1" "$2"; }
have() { if [ -e "$2" ]; then line "$1" "ok ($2)"; else line "$1" "MISSING: $2"; fi; }

echo "== drive and space"
line "workspace" "$AEROTRACE_ROOT"
line "build alias" "$AEROTRACE_NOSPACE_ROOT"
line "workspace disk free" "$(df -h "$AEROTRACE_ROOT" | awk 'NR==2 {print $4}')"
# D-034: the T7 copy is the workspace; GitHub (origin) keeps the off-site copy of what git tracks.
if git -C "$ROOT" remote get-url origin >/dev/null 2>&1; then
  ahead="$(git -C "$ROOT" rev-list --count origin/develop..develop 2>/dev/null || echo '?')"
  line "github (origin)" "$(git -C "$ROOT" remote get-url origin); develop $ahead commit(s) not pushed (last fetch)"
else
  line "github (origin)" "no remote 'origin' (D-034 expects tedde1000/aerotrace)"
fi
line "internal disk free" "$(df -h / | awk 'NR==2 {print $4}') (treat as full below ~10G)"

echo "== repository"
line "branch" "$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null)"
line "uncommitted" "$(git -C "$ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ') path(s)"

echo "== toolchain"
line "xcode" "$(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
line "swift" "$(swift --version 2>/dev/null | head -1 | sed 's/.*Swift version \([^ ]*\).*/\1/')"
line "cmake" "$(cmake --version 2>/dev/null | head -1)"
line "python3" "$(/usr/bin/python3 --version 2>&1)"
have "vtk" "$AEROTRACE_VTK_PREFIX/lib/cmake"
have "gmsh sdk" "$AEROTRACE_MESHING/gmsh"
# The installed wrapper is a copy of the tracked Scripts/gmsh-run.py (MeshingTools/ is not versioned).
if [ ! -e "$AEROTRACE_MESHING/gmsh-run.py" ]; then
  line "gmsh wrapper" "MISSING: $AEROTRACE_MESHING/gmsh-run.py (Scripts/setup-workspace.sh installs it)"
elif cmp -s "$ROOT/Scripts/gmsh-run.py" "$AEROTRACE_MESHING/gmsh-run.py"; then
  line "gmsh wrapper" "ok ($AEROTRACE_MESHING/gmsh-run.py, same as Scripts/gmsh-run.py)"
else
  line "gmsh wrapper" "ok ($AEROTRACE_MESHING/gmsh-run.py), DIFFERS from the tracked Scripts/gmsh-run.py: diff them"
fi
have "su2" "$AEROTRACE_SU2"
line "graphify" "$(command -v graphify >/dev/null 2>&1 && echo "ok ($(command -v graphify))" || echo "not on PATH")"

echo "== built pieces"
have "core dylib" "$AEROTRACE_CORE_PREFIX/lib/libAeroCore.0.dylib"
have "app (Debug)" "$R/Build/DerivedData/app/Build/Products/Debug/AeroTrace.app"
STAGE="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-app/AeroTrace.app"
have "staged app" "$STAGE"

echo "== file access (D-023)"
if pgrep -x fscxfenced >/dev/null 2>&1; then
  line "DeepGuard" "running: the staged app is allowed under the T7 prefix (D-023); xctest on the T7 waits for the user's rule (NEXT_SESSION item 20)"
else
  line "DeepGuard" "not running"
fi
exit 0
