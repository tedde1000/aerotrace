#!/bin/bash
# Builds SU2 v8.6.0 from source and installs SU2_CFD into Solvers/su2/bin.
# Serial build: no MPI, OpenMP or AD; no TecIO, CGNS or Python wrapper; no -march flag (a portable binary).
#
#   Scripts/build-su2.sh                 build and install; stops before building if an SU2_CFD is installed
#   Scripts/build-su2.sh --build-only    build and report the binary, install nothing (a check of this script)
#   Scripts/build-su2.sh --replace       build and replace the installed SU2_CFD (the old one is kept beside it)
#   Scripts/build-su2.sh --keep-scratch  with any of the above: leave the scratch folder for inspection
#
# STATUS (2026-12-10, P16): run to completion on Linux x86_64 in a cloud session (--build-only, a first install,
# the refusal to overwrite, --replace). First Mac run, --build-only, passed 2026-12-16 07:24 CET (Apple clang
# 21.0.0, arm64, 52 s, 266 MB scratch, nothing installed). A first install and --replace are not run on the Mac.
# The SU2_CFD installed on the T7 was built by hand on 2026-11-11 (session 3) with the procedure this script
# follows; its exact options were not recorded, so a rebuilt binary is a new binary: every validation record
# (V-0 to V-10) belongs to the installed one. That is why nothing is overwritten without --replace.
#
# Why the build happens in a scratch folder on the internal disk and not in the workspace:
# - SU2 8.6.0 compiles only with the build folder directly inside the source root: one include of
#   SU2_CFD/src/interfaces/fsi/CFlowTractionInterface.cpp ("../../../Common/include/...") resolves only through
#   the include path <build>/SU2_CFD/src.
# - F-Secure DeepGuard (D-023) refuses programs it does not know every file on the T7. The build runs such
#   programs (the ninja SU2 builds for itself), so sources and build products must be on the internal disk; the
#   temp folder is not watched. Apple's cp and git may read and write the T7.
# What stays on the T7: the source clone (Dependencies/src/SU2), the log (Logs/su2-build.log) and the result.
# The scratch folder grew to 329 MB in the Linux runs (GCC 13; three to five minutes with 4 jobs) and is removed
# when the script ends, also after a failure (the user's rule, 2026-12-09: the internal disk holds only what
# cannot run from the T7, and only while it is needed). 3000 MB of free space are asked for, so the disk is not
# run full.
#
# Environment: AEROTRACE_SU2_SCRATCH_PARENT  folder that gets the scratch folder "aerotrace-su2-build"
#                                            (default: the user's temp folder; on the Mac never on the T7)
#              AEROTRACE_SU2_MIN_FREE_MB     free space required there before the copy (default 3000)
#              AEROTRACE_JOBS                parallel compile jobs (Scripts/env.sh sets the default)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source Scripts/env.sh
aerotrace_require_drive

MODE=install
KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --build-only) MODE=build-only ;;
    --replace) MODE=replace ;;
    --keep-scratch) KEEP=1 ;;
    *) echo "unknown option: $1 (see the head of Scripts/build-su2.sh)" >&2; exit 2 ;;
  esac
  shift
done

VERSION=8.6.0
SRC="$AEROTRACE_DEPS/src/SU2"
PFX="$AEROTRACE_SU2_HOME"
BIN="$AEROTRACE_SU2"
LOG="$AEROTRACE_LOGS/su2-build.log"
BUILD=aerotrace-build   # inside the source root, one level deep (see above)
# The options. -Dcpu-arch= (empty) drops SU2's default -march=native.
OPTIONS=(--buildtype=release
  -Dwith-mpi=disabled -Dwith-omp=false -Denable-autodiff=false -Denable-directdiff=false
  -Denable-pywrapper=false -Denable-tecio=false -Denable-cgns=false -Denable-tests=false
  -Denable-mpp=false -Denable-coolprop=false -Denable-mlpcpp=false
  -Dcpu-arch= -Dwerror=false)
# Of SU2's submodules a serial build without AD needs only these (the last two are its build tools).
SUBMODULES=(externals/eigen externals/mel externals/meson externals/ninja)

if [ "$MODE" = install ] && [ -e "$BIN" ]; then
  echo "SU2_CFD is already installed: $BIN"
  echo "Nothing built. --build-only checks this script without touching it; --replace installs a new build."
  exit 0
fi

PARENT="${AEROTRACE_SU2_SCRATCH_PARENT:-$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo "${TMPDIR:-/tmp}")}"
SCRATCH="${PARENT%/}/aerotrace-su2-build"
W="$SCRATCH/SU2"
MIN_FREE_MB="${AEROTRACE_SU2_MIN_FREE_MB:-3000}"

mkdir -p "$(dirname "$SRC")" "$AEROTRACE_LOGS" "$PARENT"
: > "$LOG"
say() { echo "$*"; echo "== $*" >> "$LOG"; }
fail() { echo "build-su2.sh: $*" >&2; echo "== FAILED: $*" >> "$LOG"; exit 1; }
sha256() { shasum -a 256 "$1" | awk '{print $1}'; }

# 1. The source: a shallow clone of the release tag, kept in the workspace.
if [ ! -d "$SRC/.git" ]; then
  say "cloning SU2 v$VERSION into $SRC"
  git clone --depth 1 --branch "v$VERSION" https://github.com/su2code/SU2.git "$SRC" >> "$LOG" 2>&1 \
    || fail "the clone failed (see $LOG)"
fi
grep -q "version: '$VERSION " "$SRC/meson.build" || fail "$SRC is not SU2 $VERSION (meson.build)"
git -C "$SRC" submodule update --init --depth 1 "${SUBMODULES[@]}" >> "$LOG" 2>&1 \
  || fail "the submodules could not be fetched (see $LOG)"
COMMIT="$(git -C "$SRC" rev-parse HEAD)"

# 2. The scratch copy. The .git folder goes along: SU2's preconfigure script asks git for the submodules' state.
FREE_MB="$(df -Pk "$PARENT" | awk 'NR==2 {print int($4 / 1024)}')"
[ "$FREE_MB" -ge "$MIN_FREE_MB" ] \
  || fail "only $FREE_MB MB free in $PARENT; $MIN_FREE_MB MB wanted (AEROTRACE_SU2_MIN_FREE_MB)"
rm -rf "$SCRATCH"
mkdir -p "$W" "$SCRATCH/tmp"
finish() {
  status=$?
  trap - EXIT
  if [ "$status" -ne 0 ] && [ -f "$W/$BUILD/meson-logs/meson-log.txt" ]; then
    cp "$W/$BUILD/meson-logs/meson-log.txt" "$AEROTRACE_LOGS/su2-meson-log.txt" || true
    echo "meson's own log: $AEROTRACE_LOGS/su2-meson-log.txt" >&2
  fi
  if [ "$KEEP" = 1 ]; then
    echo "scratch folder kept: $SCRATCH ($(du -sh "$SCRATCH" 2>/dev/null | cut -f1)); remove it when done"
  else
    rm -rf "$SCRATCH"
  fi
  exit "$status"
}
trap finish EXIT
say "copying the source to $W ($FREE_MB MB free there)"
cp -R "$SRC/." "$W/"
rm -rf "${W:?}/$BUILD"
cd "$W"
export TMPDIR="$SCRATCH/tmp"

# 3. SU2's preconfigure step, limited to what this build needs: it checks the four submodules, builds SU2's own
#    ninja into the source root and leaves the timestamp meson.build asks for. (./meson.py would run it with
#    every submodule switched on and fetch CoDiPack, MeDiPack, OpDiLib, Mutation++, CoolProp, FADO and MLPCpp.)
say "preconfigure (builds ninja)"
python3 preconfigure.py --with-own-meson --no-codi --no-medi --no-opdi --no-mpp --no-coolprop --no-fado \
  --no-mlpcpp >> "$LOG" 2>&1 || fail "preconfigure.py failed (see $LOG)"
"$W/ninja" --version >> "$LOG" 2>&1 || fail "preconfigure.py did not produce a working ninja (see $LOG)"
[ -f su2preconfig.timestamp ] || fail "preconfigure.py left no su2preconfig.timestamp"

# 4. Configure with SU2's own meson, compile, and install into the scratch folder.
say "meson setup"
NINJA="$W/ninja" python3 externals/meson/meson.py setup "$BUILD" --prefix="$SCRATCH/install" "${OPTIONS[@]}" \
  >> "$LOG" 2>&1 || fail "meson setup failed (see $LOG)"
say "compiling with $AEROTRACE_JOBS jobs (three to five minutes with 4 jobs on Linux, 2026-12-10)"
START=$(date +%s)
"$W/ninja" -C "$BUILD" -j "$AEROTRACE_JOBS" install >> "$LOG" 2>&1 \
  || { grep -n -E "error:|FAILED:" "$LOG" | head -20 >&2; fail "the build failed (see $LOG)"; }
SECONDS_TAKEN=$(( $(date +%s) - START ))

# 5. The result. The binary must start: --help prints SU2's usage and exits 0 without reading any file.
NEW="$SCRATCH/install/bin/SU2_CFD"
[ -x "$NEW" ] || fail "no SU2_CFD in $SCRATCH/install/bin"
"$NEW" --help >> "$LOG" 2>&1 || fail "the new SU2_CFD does not start (see $LOG)"
NEW_SHA="$(sha256 "$NEW")"
INFO="$SCRATCH/BUILD_INFO.txt"
{
  echo "SU2_CFD built by Scripts/build-su2.sh"
  echo "date:      $(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "source:    SU2 v$VERSION, commit $COMMIT (https://github.com/su2code/SU2)"
  echo "host:      $(uname -srm)"
  echo "compiler:  $(c++ --version 2>/dev/null | head -1)"
  echo "options:   ${OPTIONS[*]}"
  echo "submodules: ${SUBMODULES[*]}"
  echo "file:      $(file -b "$NEW")"
  echo "bytes:     $(wc -c < "$NEW" | tr -d ' ')"
  echo "sha256:    $NEW_SHA"
} > "$INFO"
cat "$INFO" >> "$LOG"
say "built in $SECONDS_TAKEN s; scratch folder $(du -sh "$SCRATCH" | cut -f1)"
echo "  $(file -b "$NEW")"
echo "  sha256 $NEW_SHA"
if [ -e "$BIN" ]; then echo "  installed binary: sha256 $(sha256 "$BIN") ($BIN)"; fi

if [ "$MODE" = build-only ]; then
  say "--build-only: nothing installed (log: $LOG)"
  exit 0
fi

# 6. Install with cp and mv (Apple's may write the T7). The new binary is copied beside the installed one and
#    checked before anything is renamed, and an installed binary is kept under a dated name.
mkdir -p "$PFX/bin"
cp "$NEW" "$BIN.new"
[ "$(sha256 "$BIN.new")" = "$NEW_SHA" ] \
  || { rm -f "$BIN.new"; fail "the copy in $PFX/bin differs from the built binary"; }
if [ -e "$BIN" ]; then
  OLD="$BIN.before-$(date +%Y%m%d-%H%M%S)"
  mv "$BIN" "$OLD"
  say "the installed SU2_CFD was kept as $OLD"
fi
mv "$BIN.new" "$BIN"
cp "$W/LICENSE.md" "$W/COPYING" "$PFX/"
cp "$INFO" "$PFX/BUILD_INFO.txt"
say "installed $BIN (build record: $PFX/BUILD_INFO.txt; log: $LOG)"
