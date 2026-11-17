#!/bin/bash
# Configures, builds, tests and installs the C++ core (libAeroCore, aerotrace CLI).
#
#   Scripts/build-core.sh                          full build, all tests, install
#   Scripts/build-core.sh --target test_geometry   build one target, run its test
#   Scripts/build-core.sh --target src/api/api_geometry.cpp.o   compile one file only
#   Scripts/build-core.sh --tree NAME ...          use the build tree Build/core/NAME
#                                                  (parallel work: one tree per person)
#   Scripts/build-core.sh --no-tests               skip tests
#   Scripts/build-core.sh --debug                  Debug configuration
#
# Output goes to Logs/core[-NAME]-*.log; only a summary is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
aerotrace_require_drive

CONFIG=Release
RUN_TESTS=1
TREE=""
TARGETS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --no-tests) RUN_TESTS=0 ;;
    --debug) CONFIG=Debug ;;
    --tree) shift; TREE="$1" ;;
    --target) shift; TARGETS+=("$1") ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

SRC="$AEROTRACE_SOURCE/Core"
BLD="$AEROTRACE_BUILD/core/${TREE:-$CONFIG}"
TAG="core${TREE:+-$TREE}"
PREFIX="$AEROTRACE_CORE_PREFIX"
mkdir -p "$BLD" "$AEROTRACE_LOGS" "$AEROTRACE_TMP/$TAG"
export TMPDIR="$AEROTRACE_TMP/$TAG"

[ -s "$SRC/third_party/nlohmann/json.hpp" ] && [ -s "$SRC/third_party/doctest/doctest.h" ] \
  || Scripts/fetch-core-deps.sh

# Generator: Unix Makefiles by default. F-Secure DeepGuard does not know Ninja (from the
# PyPI wheel) and blocks it on the external volume ("loading 'build.ninja': Operation not
# permitted", D-023). Opt in with AEROTRACE_CMAKE_GENERATOR=Ninja only where that
# restriction does not apply.
GENERATOR="${AEROTRACE_CMAKE_GENERATOR:-Unix Makefiles}"
if [ -f "$BLD/CMakeCache.txt" ] && ! grep -q "^CMAKE_GENERATOR:INTERNAL=$GENERATOR\$" "$BLD/CMakeCache.txt"; then
  rm -rf "$BLD"   # generator changed: CMake cannot reuse the directory
  mkdir -p "$BLD"
fi

LOG="$AEROTRACE_LOGS/$TAG-configure.log"
if ! cmake -S "$SRC" -B "$BLD" -G "$GENERATOR" \
      -DCMAKE_BUILD_TYPE="$CONFIG" \
      -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_PREFIX_PATH="$AEROTRACE_VTK_PREFIX" > "$LOG" 2>&1; then
  echo "configure FAILED (see $LOG)"; tail -n 25 "$LOG"; exit 1
fi
grep "AeroCore:" "$LOG" || true

LOG="$AEROTRACE_LOGS/$TAG-build.log"
BUILD_ARGS=(--build "$BLD" -j "$AEROTRACE_JOBS")
if [ "${#TARGETS[@]}" -gt 0 ]; then BUILD_ARGS+=(--target "${TARGETS[@]}"); fi
if ! cmake "${BUILD_ARGS[@]}" > "$LOG" 2>&1; then
  echo "build FAILED (see $LOG)"
  grep -n -E "error:|Error [0-9]|undefined|ld:" "$LOG" | head -40
  exit 1
fi
echo "build ok ($(grep -c -E 'warning:' "$LOG" || true) warnings; log: $LOG)"
if grep -q -E 'warning:' "$LOG"; then grep -E 'warning:' "$LOG" | sort -u | head -15; fi

if [ "$RUN_TESTS" = 1 ]; then
  LOG="$AEROTRACE_LOGS/$TAG-test.log"
  CTEST_ARGS=(--test-dir "$BLD" --output-on-failure)
  if [ "${#TARGETS[@]}" -gt 0 ]; then
    # Run only the tests that belong to the requested test_<module> targets.
    PATTERN=""
    for t in "${TARGETS[@]}"; do
      case "$t" in test_*) PATTERN="${PATTERN:+$PATTERN|}^${t#test_}\$" ;; esac
    done
    if [ -z "$PATTERN" ]; then echo "no test targets requested"; exit 0; fi
    CTEST_ARGS+=(-R "$PATTERN")
  fi
  # F-Secure DeepGuard blocks programs it does not know (freshly built test binaries) on
  # external volumes (D-023). File-based tests therefore use a small staging directory on the
  # internal disk: scratch space plus a copy of tests/data. Removed afterwards.
  STAGE="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-$TAG-tests"
  rm -rf "$STAGE"
  mkdir -p "$STAGE/tmp" "$STAGE/data"
  if [ -d "$SRC/tests/data" ]; then cp -R "$SRC/tests/data/." "$STAGE/data/"; fi
  TEST_STATUS=0
  AERO_TEST_TMP_DIR="$STAGE/tmp" AERO_TEST_DATA_DIR="$STAGE/data" \
    ctest "${CTEST_ARGS[@]}" > "$LOG" 2>&1 || TEST_STATUS=$?
  rm -rf "$STAGE"
  if [ "$TEST_STATUS" != 0 ]; then
    echo "tests FAILED (see $LOG)"
    grep -n -E "ERROR|FAILED|failed|\*\*\*" "$LOG" | head -40
    exit 1
  fi
  grep -E "tests passed|Total Test time" "$LOG" || true
fi

if [ "${#TARGETS[@]}" -eq 0 ] && [ -z "$TREE" ]; then
  LOG="$AEROTRACE_LOGS/$TAG-install.log"
  cmake --install "$BLD" > "$LOG" 2>&1 || { echo "install FAILED (see $LOG)"; tail -n 15 "$LOG"; exit 1; }
  echo "installed to $PREFIX"
fi
