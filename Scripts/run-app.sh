#!/bin/bash
# Opens AeroTrace from its copy on the internal disk (D-021).
#
#   Scripts/run-app.sh
#
# The app built on the T7 cannot start from there: F-Secure DeepGuard does not let it read its embedded core library
# on the external drive, so it stops at launch ("Library missing", D-023, D-018). Scripts/build-app.sh builds, checks
# and stages the app; this script refreshes the staged copy when the build is newer and opens it. The workspace folder
# defaults to this workspace (AEROTRACE_ROOT); until DeepGuard has a rule for AeroTrace, the app reports that folder
# as not accessible, and projects to try it with must be in a folder DeepGuard does not watch (D-023).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=env.sh
source "$ROOT/Scripts/env.sh"
CONFIG="${AEROTRACE_APP_CONFIG:-Debug}"
BUILT="$ROOT/Build/DerivedData/app/Build/Products/$CONFIG/AeroTrace.app"
STAGE="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo /tmp/)aerotrace-app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

if [ ! -d "$BUILT" ]; then
  echo "run-app.sh: $BUILT is missing: run Scripts/build-app.sh first." >&2
  exit 1
fi
if [ ! -d "$STAGE/AeroTrace.app" ] || [ "$BUILT/Contents/MacOS/AeroTrace" -nt "$STAGE/AeroTrace.app/Contents/MacOS/AeroTrace" ]; then
  mkdir -p "$STAGE"
  rm -rf "$STAGE/AeroTrace.app.tmp"
  /bin/cp -Rp "$BUILT" "$STAGE/AeroTrace.app.tmp"
  rm -rf "$STAGE/AeroTrace.app"
  /bin/mv "$STAGE/AeroTrace.app.tmp" "$STAGE/AeroTrace.app"
fi
# Finder and Spotlight should find the copy that starts, not the one on the T7.
"$LSREGISTER" -u "$BUILT" 2>/dev/null || true
"$LSREGISTER" -f "$STAGE/AeroTrace.app" 2>/dev/null || true
exec /usr/bin/open --env "AEROTRACE_ROOT=$AEROTRACE_ROOT" "$STAGE/AeroTrace.app"
