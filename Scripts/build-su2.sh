#!/bin/bash
# build-su2.sh - idempotent from-source build of SU2 v8.6.0 (serial, no MPI/OpenMP/AD) for arm64 macOS.
# Installs to $AEROTRACE_SOLVERS/su2.
# STATUS: UNTESTED - never executed to completion (the run was blocked by the permission classifier).
set -euo pipefail
cd /Users/theodor/T7/aerotrace
source Scripts/env.sh
SRC="$AEROTRACE_DEPS/src/SU2"
BLD="$AEROTRACE_BUILD/su2"
PFX="$AEROTRACE_SOLVERS/su2"
LOG="$AEROTRACE_LOGS/su2-build.log"
mkdir -p "$AEROTRACE_TMP/su2" "$AEROTRACE_LOGS" "$(dirname "$SRC")"
export TMPDIR="$AEROTRACE_TMP/su2"
if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 --branch v8.6.0 https://github.com/su2code/SU2.git "$SRC" >> "$LOG" 2>&1
fi
# only the submodules needed for a plain serial build
( cd "$SRC" && git submodule update --init --depth 1 externals/eigen externals/mel externals/meson >> "$LOG" 2>&1 )
export NINJA="$(command -v ninja)"
cd "$SRC"
if [ ! -f "$BLD/build.ninja" ]; then
  python3 ./meson.py setup "$BLD" --prefix="$PFX" --buildtype=release \
    -Dwith-mpi=disabled -Dwith-omp=false -Denable-autodiff=false -Denable-directdiff=false \
    -Denable-pywrapper=false -Denable-tecio=false -Denable-cgns=false -Denable-tests=false \
    -Dcpu-arch= -Dwerror=false >> "$LOG" 2>&1
fi
"$NINJA" -C "$BLD" -j 5 >> "$LOG" 2>&1
"$NINJA" -C "$BLD" install >> "$LOG" 2>&1
cp -f "$SRC/LICENSE.md" "$PFX/LICENSE.md"
file "$PFX/bin/SU2_CFD"
