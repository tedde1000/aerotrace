#!/bin/bash
# Regression test of the staging in Scripts/aerotrace.sh. Needs no build, no engines and no T7:
# it runs a copy of the launcher in a throwaway workspace with stand-in files, and its own
# staging folder (AEROTRACE_CLI_STAGE), so the real staged CLI is never touched.
#
#   Scripts/test-aerotrace-staging.sh    # a second; exits 0 only when every check passes
#
# The defect (SESSION_LOG 2026-12-09, "found in passing"): SU2_CFD was copied again on every
# call. `cp -p` keeps a modification time only to the microsecond, so the staged copy of a file
# whose time has nanoseconds (APFS) is a few nanoseconds older than its source for ever, and a
# comparison that sees nanoseconds calls the source newer each time.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PY="$(command -v /usr/bin/python3 || command -v python3)" || { echo "test-aerotrace-staging: python3 is missing" >&2; exit 1; }
# A launcher without the switch would stage the stand-ins over the real staged CLI: stop first.
grep -q 'STAGE="${AEROTRACE_CLI_STAGE:-' "$ROOT/Scripts/aerotrace.sh" || {
  echo "test-aerotrace-staging: Scripts/aerotrace.sh does not read AEROTRACE_CLI_STAGE; not run." >&2; exit 1; }
T="$(mktemp -d "$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo "${TMPDIR:-/tmp}/")aerotrace-staging-test.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT

# A workspace with a space in its path, like the T7's.
WS="$T/work space"
INSTALL="$WS/Build/core/install"
mkdir -p "$WS/Scripts" "$INSTALL/bin" "$INSTALL/lib" "$WS/Solvers/su2/bin" || exit 1
/bin/cp "$ROOT/Scripts/aerotrace.sh" "$WS/Scripts/aerotrace.sh" || exit 1
printf '#!/bin/sh\necho "stand-in aerotrace: $*"\n' > "$INSTALL/bin/aerotrace" && chmod +x "$INSTALL/bin/aerotrace" || exit 1
echo "stand-in library" > "$INSTALL/lib/libAeroCore.0.dylib"
echo "stand-in SU2, first build" > "$WS/Solvers/su2/bin/SU2_CFD"
CLI="$WS/Scripts/aerotrace.sh"
SOURCE="$WS/Solvers/su2/bin/SU2_CFD"
export AEROTRACE_CLI_STAGE="$T/stage"
STAGED="$AEROTRACE_CLI_STAGE/su2/SU2_CFD"

passed=0; failed=0
check() {  # check "description" command...
  local what="$1"; shift
  if "$@"; then passed=$((passed + 1)); echo "ok    $what"; else failed=$((failed + 1)); echo "FAIL  $what"; fi
}
inode() { ls -i "$1" | awk '{print $1}'; }
# set_mtime FILE SECONDS NANOSECONDS; mtime_ns FILE
set_mtime() { "$PY" -I -c 'import os, sys; t = int(sys.argv[2]) * 10**9 + int(sys.argv[3]); os.utime(sys.argv[1], ns=(t, t))' "$@"; }
mtime_ns() { "$PY" -I -c 'import os, sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"; }
same_bytes() { cmp -s "$1" "$2"; }

# 1. The first call stages the three files and runs the staged CLI with the arguments.
out="$("$CLI" one "two words" 2>&1)"; code=$?
check "first call: exit 0 ($code)" [ "$code" -eq 0 ]
check "first call: the staged CLI ran with the arguments ($out)" [ "$out" = "stand-in aerotrace: one two words" ]
check "first call: aerotrace, libAeroCore and SU2_CFD staged" [ -f "$AEROTRACE_CLI_STAGE/bin/aerotrace" -a -f "$AEROTRACE_CLI_STAGE/lib/libAeroCore.0.dylib" -a -f "$STAGED" ]
check "first call: the staged SU2_CFD has the source's bytes" same_bytes "$SOURCE" "$STAGED"

# 2. What `cp -p` leaves on the Mac: the staged copy 28 ns older than its source (the measured
#    difference). The launcher must not copy the file again.
BASE=1765270000
set_mtime "$SOURCE" "$BASE" 500000028
set_mtime "$STAGED" "$BASE" 500000000
difference=$(( $(mtime_ns "$SOURCE") - $(mtime_ns "$STAGED") ))
if [ "$difference" -eq 28 ]; then
  if [ "$SOURCE" -nt "$STAGED" ]; then sees="sees"; else sees="does not see"; fi
  echo "note  this bash (${BASH_VERSION}) $sees a 28 ns difference with -nt"
  before="$(inode "$STAGED")"
  "$CLI" again > /dev/null 2>&1
  check "a staged copy 28 ns older than its source is not copied again" [ "$(inode "$STAGED")" = "$before" ]
  "$CLI" again > /dev/null 2>&1
  check "nor on the call after that" [ "$(inode "$STAGED")" = "$before" ]
else
  failed=$((failed + 1))
  echo "FAIL  this folder's file system does not keep nanoseconds (difference $difference ns, wanted 28): the check cannot run here"
fi

# 3. A rebuilt source (new bytes, two seconds newer) is staged again.
echo "stand-in SU2, second build" > "$SOURCE"
set_mtime "$SOURCE" "$((BASE + 2))" 250000000
before="$(inode "$STAGED")"
"$CLI" rebuilt > /dev/null 2>&1
check "a source two seconds newer is staged again" [ "$(inode "$STAGED")" != "$before" ]
check "and the staged copy has the new bytes" same_bytes "$SOURCE" "$STAGED"

# 4. The same two checks with a `stat` that answers as macOS's does (no -c; -f %m prints the
#    seconds), so the launcher's second form is exercised on Linux too. On the Mac the checks
#    above already ran with the real one.
mkdir -p "$T/bsd" "$T/broken"
cat > "$T/bsd/stat" <<SHIM
#!/bin/sh
if [ "\$1" = "-f" ] && [ "\$2" = "%m" ] && [ -e "\$3" ]; then
  exec "$PY" -I -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "\$3"
fi
echo "stat: illegal option -- c" >&2
exit 1
SHIM
printf '#!/bin/sh\nexit 1\n' > "$T/broken/stat"
chmod +x "$T/bsd/stat" "$T/broken/stat"
set_mtime "$STAGED" "$((BASE + 2))" 249999000
before="$(inode "$STAGED")"
PATH="$T/bsd:$PATH" "$CLI" bsd > /dev/null 2>&1
check "macOS's stat form: a staged copy 1000 ns older is not copied again" [ "$(inode "$STAGED")" = "$before" ]
echo "stand-in SU2, third build" > "$SOURCE"
set_mtime "$SOURCE" "$((BASE + 5))" 0
PATH="$T/bsd:$PATH" "$CLI" bsd > /dev/null 2>&1
check "macOS's stat form: a source three seconds newer is staged again" same_bytes "$SOURCE" "$STAGED"

# 5. When the times cannot be read at all, the file is staged again: the safe side.
before="$(inode "$STAGED")"
out="$(PATH="$T/broken:$PATH" "$CLI" broken 2>&1)"; code=$?
check "no readable times: the launcher still runs the CLI ($code, $out)" [ "$code" -eq 0 -a "$out" = "stand-in aerotrace: broken" ]
check "no readable times: staged again" [ "$(inode "$STAGED")" != "$before" ]

# 6. A missing source stops the launcher with a message, before the CLI runs.
/bin/rm "$SOURCE"
out="$("$CLI" missing 2>&1)"; code=$?
check "a missing source: exit 1 ($code)" [ "$code" -eq 1 ]
check "a missing source: the message names it" [ -z "${out##*SU2_CFD is missing*}" ]

echo "== $passed of $((passed + failed)) checks passed"
[ "$failed" -eq 0 ]
