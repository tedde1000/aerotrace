#!/bin/bash
# Builds and checks the macOS app headless (D-021; Documentation/reports/app-shell.md, section 3).
#
#   Scripts/build-app.sh             package tests, app build, staged self-test
#   Scripts/build-app.sh --no-test   app build and staged self-test only
#
# 1. AeroTraceKit's tests run hostless with xcodebuild from the T7 (Apple's test runner may use the T7).
# 2. The app builds with DerivedData in Build/DerivedData on the T7.
# 3. The app embeds libAeroCore.0.dylib, which F-Secure DeepGuard does not let it load from the T7 (D-023, D-018),
#    so it is copied to $(getconf DARWIN_USER_TEMP_DIR)aerotrace-app (about 31 MB) and `AeroTrace --self-test` runs
#    there.
# Nothing here opens a window, needs a click or a signing identity. Logs: Logs/build-app/.
# AEROTRACE_APP_CONFIG=Release builds the release configuration.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=env.sh
source "$ROOT/Scripts/env.sh"
aerotrace_require_drive

R="$AEROTRACE_NOSPACE_ROOT"
# DerivedData by its real path: through the ~/T7 alias Xcode calls its own files "outside the allowed root paths".
DD="$(cd "$R/Build" && pwd -P)/DerivedData"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
CONFIG="${AEROTRACE_APP_CONFIG:-Debug}"
STAGE="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-app"
LOG="$R/Logs/build-app"
DEST='platform=macOS,arch=arm64'
mkdir -p "$LOG"

run_tests=1
case "${1:-}" in
  "") ;;
  --no-test) run_tests=0 ;;
  *) echo "usage: Scripts/build-app.sh [--no-test]" >&2; exit 2 ;;
esac

if [ ! -e "$R/Build/core/install/lib/libAeroCore.0.dylib" ]; then
  echo "build-app.sh: Build/core/install/lib/libAeroCore.0.dylib is missing: run Scripts/build-core.sh first." >&2
  exit 1
fi

fail() {
  echo "build-app.sh: $1 (log: $2)" >&2
  tail -40 "$2" >&2
  exit 1
}

if [ "$run_tests" = 1 ]; then
  echo "== AeroTraceKit tests (hostless, from the T7)"
  (cd "$R/Source/App/Packages/AeroTraceKit" &&
    xcodebuild -scheme AeroTraceKit-Package -destination "$DEST" -derivedDataPath "$DD/kit" test) \
    > "$LOG/kit-test.log" 2>&1 || fail "the package tests failed" "$LOG/kit-test.log"
  grep -E "Test run with .* (passed|failed)|\*\* TEST" "$LOG/kit-test.log"
fi

echo "== AeroTrace.app ($CONFIG)"
xcodebuild -project "$R/Source/App/AeroTrace.xcodeproj" -scheme AeroTrace -configuration "$CONFIG" \
  -destination "$DEST" -derivedDataPath "$DD/app" build > "$LOG/app-build.log" 2>&1 ||
  fail "the app build failed" "$LOG/app-build.log"
grep -E "warning: " "$LOG/app-build.log" | grep -v "appintentsmetadataprocessor" | sort -u | head -20 || true
echo "built: $DD/app/Build/Products/$CONFIG/AeroTrace.app"

echo "== staged self-test"
APP="$DD/app/Build/Products/$CONFIG/AeroTrace.app"
mkdir -p "$STAGE"
rm -rf "$STAGE/AeroTrace.app.tmp"
/bin/cp -Rp "$APP" "$STAGE/AeroTrace.app.tmp"
rm -rf "$STAGE/AeroTrace.app"
/bin/mv "$STAGE/AeroTrace.app.tmp" "$STAGE/AeroTrace.app"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/aerotrace-selftest.XXXXXX")"
status=0
# --workspace: mesh.realGmsh meshes the draft wing with real Gmsh in a project under Temporary/self-test/ on the T7
# (P6 step f, approved by the user on 2026-11-30; app-meshing.md, section 5).
"$STAGE/AeroTrace.app/Contents/MacOS/AeroTrace" --self-test "$WORK" --report-storage "$AEROTRACE_ROOT" \
  --workspace "$AEROTRACE_ROOT" > "$LOG/self-test.json" 2> "$LOG/self-test.stderr" || status=$?
# The 3D view's offscreen renders (app-viewport.md, section 8), kept for looking at.
rm -f "$LOG"/viewport-*.png "$LOG"/results-*.png
for png in "$WORK"/viewport-*.png "$WORK"/results-*.png; do
  if [ -e "$png" ]; then /bin/cp "$png" "$LOG/"; fi
done
/usr/bin/python3 -I - "$LOG/self-test.json" <<'EOF' || status=1
import json, sys
doc = json.load(open(sys.argv[1]))
# A check that could not run (e.g. mesh.realGmsh without the wing or Gmsh's wrapper) says "skipped: why" and is
# shown as SKIP, never as a pass; the details of mesh.realGmsh (advisor, session 20) and of run.realSU2 and its CL
# band (P8) are always printed.
skipped = 0
for check in doc["checks"]:
    detail = check["detail"]
    if check["ok"] and detail.startswith("skipped"):
        skipped += 1
        print("  SKIP  " + check["name"] + ": " + detail)
    elif check["ok"]:
        print("  ok    " + check["name"] + (": " + detail if check["name"] in ("mesh.realGmsh", "run.realSU2", "run.realSU2.clBand") else ""))
    else:
        print("  FAIL  " + check["name"] + ": " + detail)
for name, value in sorted(doc.get("reported", {}).items()):
    print("  report " + name + ": " + json.dumps(value))
ran = len(doc["checks"]) - skipped
print("self-test: " + ("passed" if doc["ok"] else "FAILED")
      + f" ({sum(c['ok'] and not c['detail'].startswith('skipped') for c in doc['checks'])}/{ran}"
      + (f", {skipped} skipped" if skipped else "") + ")")
sys.exit(0 if doc["ok"] else 1)
EOF
if [ "$status" != 0 ]; then
  echo "build-app.sh: the self-test failed (exit $status; $LOG/self-test.json, $LOG/self-test.stderr; work dir $WORK)" >&2
  exit 1
fi
rm -rf "$WORK"
# Xcode registers the build on the T7 with LaunchServices, but that copy cannot start (D-021): point Finder and
# Spotlight at the staged copy instead.
"$LSREGISTER" -u "$APP" 2>/dev/null || true
"$LSREGISTER" -f "$STAGE/AeroTrace.app" 2>/dev/null || true
echo "staged: $STAGE/AeroTrace.app (open it with Scripts/run-app.sh)"
"$ROOT/Scripts/make-launcher.sh" || true
