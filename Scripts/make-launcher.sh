#!/bin/bash
# Makes Applications/AeroTrace.app: a double-click launcher that runs Scripts/run-app.sh, which opens the newest build
# from its staged copy on the internal disk (D-021, D-023). A plain bundle whose executable is a shell script (no
# AppleScript applet: no "Press Run" screen, no resource lookups). The icon is the one the built app carries (the
# user's logo, Design/AppIcon). Scripts/build-app.sh refreshes it after each build. Applications/ is git-ignored.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
OUT="$ROOT/Applications/AeroTrace.app"
ICNS="$ROOT/Build/DerivedData/app/Build/Products/${AEROTRACE_APP_CONFIG:-Debug}/AeroTrace.app/Contents/Resources/AeroTrace.icns"
TMP="$ROOT/Applications/.AeroTrace.app.tmp"
rm -rf "$TMP"
mkdir -p "$TMP/Contents/MacOS" "$TMP/Contents/Resources"
cat > "$TMP/Contents/MacOS/AeroTraceLauncher" <<SH
#!/bin/bash
LOG="\${TMPDIR:-/tmp/}aerotrace-launcher.log"
if ! /bin/bash "$ROOT/Scripts/run-app.sh" >"\$LOG" 2>&1; then
  /usr/bin/osascript -e "display alert \"AeroTrace could not start\" message (do shell script \"tail -5 \" & quoted form of \"\$LOG\")" >/dev/null 2>&1
fi
SH
chmod +x "$TMP/Contents/MacOS/AeroTraceLauncher"
cat > "$TMP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>AeroTraceLauncher</string>
  <key>CFBundleIdentifier</key><string>local.aerotrace.launcher</string>
  <key>CFBundleName</key><string>AeroTrace</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AeroTrace</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PL
[ -f "$ICNS" ] && cp "$ICNS" "$TMP/Contents/Resources/AeroTrace.icns"
rm -rf "$OUT"
mv "$TMP" "$OUT"
touch "$OUT"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$OUT" 2>/dev/null || true
echo "launcher: $OUT"
