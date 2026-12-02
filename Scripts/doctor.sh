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
T7_MIRROR="${AEROTRACE_T7_MIRROR:-/Volumes/Samsung T7 SSD/aerotrace}"
if [ "$(cd "$T7_MIRROR" 2>/dev/null && pwd -P)" = "$(cd "$AEROTRACE_ROOT" && pwd -P)" ]; then
  line "T7 mirror" "this is the T7 copy: work in the primary, ~/Documents/aerotrace (D-029)"
elif [ -d "$T7_MIRROR/.git" ]; then
  line "T7 mirror" "$T7_MIRROR at $(git -C "$T7_MIRROR" rev-parse --short HEAD 2>/dev/null), $(df -h "$T7_MIRROR" | awk 'NR==2 {print $4}') free"
else
  line "T7 mirror" "not connected (Scripts/sync-t7.sh mirrors after commits)"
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
have "gmsh wrapper" "$AEROTRACE_MESHING/gmsh-run.py"
have "su2" "$AEROTRACE_SU2"
line "graphify" "$(command -v graphify >/dev/null 2>&1 && echo "ok ($(command -v graphify))" || echo "not on PATH")"

echo "== built pieces"
have "core dylib" "$AEROTRACE_CORE_PREFIX/lib/libAeroCore.0.dylib"
have "app (Debug)" "$R/Build/DerivedData/app/Build/Products/Debug/AeroTrace.app"
STAGE="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-app/AeroTrace.app"
have "staged app" "$STAGE"

echo "== file access (D-023)"
if pgrep -x fscxfenced >/dev/null 2>&1; then
  line "DeepGuard" "running: the staged app has a rule for the T7 prefix only; the primary needs the user's (NEXT_SESSION item 21)"
else
  line "DeepGuard" "not running"
fi
exit 0
