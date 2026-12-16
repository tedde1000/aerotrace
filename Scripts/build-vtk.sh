#!/usr/bin/env bash
# Idempotent: download, configure, build and install a minimal headless static VTK 9.7.2 (arm64).
# NOTE: Ninja cannot read build.ninja on the T7 volume in the agent sandbox ("Operation not permitted"),
# so the Unix Makefiles generator is used.
# Usage: Scripts/build-vtk.sh        (re-run safely; finished steps are skipped)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE"
source Scripts/env.sh
R="$AEROTRACE_NOSPACE_ROOT"
VER=9.7.2
URL="https://www.vtk.org/files/release/9.7/VTK-$VER.tar.gz"
SHA256=fecef55df5caec6298ce190024060a90ce3bb515033c0f18968b9ab5c12bf796
TARBALL="$R/Dependencies/downloads/VTK-$VER.tar.gz"
SRC="$R/Dependencies/src/VTK-$VER"
BLD="$R/Build/vtk"
PFX="$R/Libraries/vtk"
mkdir -p "$R/Dependencies/downloads" "$R/Dependencies/src" "$BLD" "$PFX" "$AEROTRACE_LOGS" "$AEROTRACE_TMP/vtk"
export TMPDIR="$AEROTRACE_TMP/vtk"

# 1. download + extract
if [ ! -f "$TARBALL" ]; then curl -fL -o "$TARBALL" "$URL"; fi
echo "$SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null
if [ ! -f "$SRC/CMakeLists.txt" ]; then tar -xzf "$TARBALL" -C "$R/Dependencies/src"; fi

# 2. configure (modules that own the required classes; everything else off)
MODULES="CommonCore CommonDataModel CommonExecutionModel IOXML IOLegacy IOGeometry IOPLY
 FiltersCore FiltersGeneral FiltersGeometry FiltersFlowPaths FiltersVerdict FiltersParallel
 FiltersSources FiltersModeling"
MODARGS=()
for m in $MODULES; do MODARGS+=("-DVTK_MODULE_ENABLE_VTK_${m}=YES"); done
if [ ! -f "$BLD/Makefile" ]; then
  cmake -S "$SRC" -B "$BLD" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_INSTALL_PREFIX="$PFX" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DVTK_BUILD_TESTING=OFF \
    -DVTK_BUILD_EXAMPLES=OFF -DVTK_BUILD_DOCUMENTATION=OFF -DVTK_ENABLE_WRAPPING=OFF \
    -DVTK_WRAP_PYTHON=OFF -DVTK_WRAP_JAVA=OFF -DVTK_ENABLE_REMOTE_MODULES=OFF \
    -DVTK_SMP_IMPLEMENTATION_TYPE=STDThread -DVTK_USE_MPI=OFF -DVTK_USE_X=OFF \
    -DVTK_GROUP_ENABLE_StandAlone=DONT_WANT -DVTK_GROUP_ENABLE_Rendering=DONT_WANT \
    -DVTK_GROUP_ENABLE_Views=DONT_WANT -DVTK_GROUP_ENABLE_Qt=DONT_WANT \
    -DVTK_GROUP_ENABLE_Web=DONT_WANT -DVTK_GROUP_ENABLE_MPI=DONT_WANT \
    -DVTK_GROUP_ENABLE_Imaging=DONT_WANT \
    "${MODARGS[@]}" > "$AEROTRACE_LOGS/vtk-configure.log" 2>&1
fi

# 3. build + install
if [ ! -f "$BLD/.aerotrace-built" ]; then
  /usr/bin/time -p cmake --build "$BLD" -j 5 > "$AEROTRACE_LOGS/vtk-build.log" 2>&1
  touch "$BLD/.aerotrace-built"
fi
if [ ! -f "$PFX/.aerotrace-installed" ]; then
  cmake --install "$BLD" > "$AEROTRACE_LOGS/vtk-install.log" 2>&1
  touch "$PFX/.aerotrace-installed"
fi
# 4. smoke test (static link against the installed VTK; runs, exit 0 = pass)
SM="$R/Build/vtk-smoke"
if [ -f "$SM/smoke.cpp" ]; then
  cmake -S "$SM" -B "$SM/b" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_PREFIX_PATH="$PFX" > "$AEROTRACE_LOGS/vtk-smoke-configure.log" 2>&1
  cmake --build "$SM/b" -j 5 > "$AEROTRACE_LOGS/vtk-smoke-build.log" 2>&1
  mkdir -p "$AEROTRACE_TMP/vtk/smoke-io"
  "$SM/b/vtk_smoke" "$AEROTRACE_TMP/vtk/smoke-io" > "$AEROTRACE_LOGS/vtk-smoke-run.log" 2>&1 && echo "smoke test passed"
fi
echo "VTK $VER installed in $PFX ($(du -sh "$PFX" | cut -f1))"
