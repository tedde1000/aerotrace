#!/bin/bash
# Runs the aerotrace command-line tool from a staged copy on the internal disk (D-018).
#
# F-Secure DeepGuard lets no program it does not know (anything built here) open files on the T7,
# not even libAeroCore.dylib (D-023), so the CLI, the one real dylib file and SU2_CFD are copied
# to the internal disk (about 43 MB, temporary, refreshed when the build on the T7 is newer).
# The CLI's own inputs and outputs
# must be on the internal disk as well; arguments that are existing paths on the T7 are
# refused here (best effort) and by the CLI itself.
#
#   Scripts/aerotrace.sh help
#   Scripts/aerotrace.sh results info "$TMPDIR/my-run"
#
# AEROTRACE_TOOLS (tools_json of aerocore.h) is set for this machine unless it is already set:
# Gmsh through Apple's Python and the gmsh-run.py wrapper (D-012), SU2 from the staged copy.
# AEROTRACE_CLI_STAGE names another staging folder. It is for Scripts/test-aerotrace-staging.sh:
# the tools that look for the staged CLI (cli-e2e.sh, the validation tools) expect the default.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
INSTALL="$ROOT/Build/core/install"
STAGE="${AEROTRACE_CLI_STAGE:-$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-cli}"

# Modification time in whole seconds (GNU stat's form first; macOS's stat refuses -c).
mtime_seconds() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

# newer SOURCE TARGET: SOURCE was modified in a later second than TARGET. Whole seconds on
# purpose: `cp -p` keeps a time only to the microsecond, so the staged copy of a file whose
# time has nanoseconds (SU2_CFD on the T7) stays 28 ns "older" than its source, and a test
# that sees nanoseconds (-nt in newer bash versions) staged it again on every call. When a
# time cannot be read the answer is yes: staging again is the safe side.
newer() {
  local a b
  a="$(mtime_seconds "$1")" && b="$(mtime_seconds "$2")" || return 0
  case "$a" in ''|*[!0-9]*) return 0 ;; esac
  case "$b" in ''|*[!0-9]*) return 0 ;; esac
  [ "$a" -gt "$b" ]
}

# stage SOURCE TARGET: copy when missing or older; never overwrite a signed binary in place.
stage() {
  local source="$1" target="$2"
  if [ ! -f "$source" ]; then
    echo "aerotrace.sh: $source is missing: build and install the core first (Scripts/build-core.sh)." >&2
    exit 1
  fi
  if [ ! -f "$target" ] || newer "$source" "$target"; then
    mkdir -p "$(dirname "$target")"
    /bin/cp -p "$source" "$target.tmp.$$"
    /bin/mv -f "$target.tmp.$$" "$target"
  fi
}

stage "$INSTALL/bin/aerotrace" "$STAGE/bin/aerotrace"
stage "$INSTALL/lib/libAeroCore.0.dylib" "$STAGE/lib/libAeroCore.0.dylib"
stage "$ROOT/Solvers/su2/bin/SU2_CFD" "$STAGE/su2/SU2_CFD"

if [ -z "${AEROTRACE_TOOLS:-}" ]; then
  # The space-free alias of the workspace, when it points here (Gmsh's wrapper is happier with it).
  TOOLROOT="$ROOT"
  if [ -d "$HOME/T7/aerotrace" ] && [ "$(cd "$HOME/T7/aerotrace" && pwd -P)" = "$ROOT" ]; then
    TOOLROOT="$HOME/T7/aerotrace"
  fi
  # Gmsh's mesh depends on its thread count; 4 is session 10's validated setting (V-2, D-019).
  THREADS="${AEROTRACE_JOBS:-4}"
  export AEROTRACE_TOOLS="{\"gmsh\":[\"/usr/bin/python3\",\"-I\",\"$TOOLROOT/MeshingTools/gmsh-run.py\"],\"su2\":\"$STAGE/su2/SU2_CFD\",\"threads\":$THREADS}"
fi

# Best effort: an existing path on the T7 cannot be opened by the CLI. Only words with a "/"
# count as paths: command words such as "results" may match a file in the working directory
# (macOS paths ignore case); the CLI's own check catches what this misses.
for arg in "$@"; do
  case "$arg" in --*) continue ;; */*) ;; *) continue ;; esac
  [ -e "$arg" ] || continue
  real="$(cd "$(dirname "$arg")" 2>/dev/null && pwd -P)/$(basename "$arg")"
  case "$real" in
    /Volumes/*|"$ROOT"/*)
      echo "aerotrace.sh: $arg is on the external drive, which the CLI cannot open (D-012, D-018): copy it to the internal disk first." >&2
      exit 2 ;;
  esac
done

exec "$STAGE/bin/aerotrace" "$@"
