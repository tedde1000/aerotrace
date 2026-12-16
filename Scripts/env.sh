# AEROTRACE environment.  Source it:   source Scripts/env.sh
#
# Works from bash and zsh. Defines the workspace layout and pins every
# configurable cache to the external drive, because the internal disk of the
# development machine is nearly full. Nothing here needs administrator rights.

if [ -n "${BASH_SOURCE:-}" ]; then _aero_self="${BASH_SOURCE[0]}"; else _aero_self="$0"; fi
AEROTRACE_ROOT="$(cd "$(dirname "$_aero_self")/.." && pwd -P)"
export AEROTRACE_ROOT
unset _aero_self

# --- Space-free alias --------------------------------------------------------
# The T7 mounts at "/Volumes/Samsung T7 SSD". Several build systems (autotools,
# third-party code inside meson/CMake projects) mishandle spaces in paths.
# If a symlink to the volume exists (default: ~/T7) the build scripts use it.
# Override by exporting AEROTRACE_NOSPACE_ROOT before sourcing this file.
if [ -z "${AEROTRACE_NOSPACE_ROOT:-}" ]; then
  AEROTRACE_NOSPACE_ROOT="$AEROTRACE_ROOT"
  case "$AEROTRACE_ROOT" in
    *" "*)
      _aero_parent="$(dirname "$AEROTRACE_ROOT")"
      _aero_leaf="$(basename "$AEROTRACE_ROOT")"
      for _aero_cand in "$HOME/T7"; do
        if [ -e "$_aero_cand/$_aero_leaf" ] && \
           [ "$(cd "$_aero_cand" 2>/dev/null && pwd -P)" = "$_aero_parent" ]; then
          AEROTRACE_NOSPACE_ROOT="$_aero_cand/$_aero_leaf"
          break
        fi
      done
      unset _aero_parent _aero_leaf _aero_cand
      ;;
  esac
fi
export AEROTRACE_NOSPACE_ROOT

# --- Workspace layout (all on the external drive) ----------------------------
export AEROTRACE_SOURCE="$AEROTRACE_NOSPACE_ROOT/Source"
export AEROTRACE_DEPS="$AEROTRACE_NOSPACE_ROOT/Dependencies"
export AEROTRACE_BUILD="$AEROTRACE_NOSPACE_ROOT/Build"
export AEROTRACE_CACHE="$AEROTRACE_NOSPACE_ROOT/Cache"
export AEROTRACE_TMP="$AEROTRACE_NOSPACE_ROOT/Temporary"
export AEROTRACE_LIBS="$AEROTRACE_NOSPACE_ROOT/Libraries"
export AEROTRACE_SOLVERS="$AEROTRACE_NOSPACE_ROOT/Solvers"
export AEROTRACE_MESHING="$AEROTRACE_NOSPACE_ROOT/MeshingTools"
export AEROTRACE_LOGS="$AEROTRACE_NOSPACE_ROOT/Logs"

# --- Tool locations -----------------------------------------------------------
export AEROTRACE_VENV="$AEROTRACE_DEPS/toolchain-venv"      # cmake + ninja (pip wheels)
export AEROTRACE_GMSH="$AEROTRACE_MESHING/gmsh/bin/gmsh"
export AEROTRACE_SU2_HOME="$AEROTRACE_SOLVERS/su2"
export AEROTRACE_SU2="$AEROTRACE_SU2_HOME/bin/SU2_CFD"
export AEROTRACE_VTK_PREFIX="$AEROTRACE_LIBS/vtk"
export AEROTRACE_CORE_PREFIX="$AEROTRACE_BUILD/core/install"
export AEROTRACE_DERIVED_DATA="$AEROTRACE_BUILD/DerivedData"

# --- Caches -> external drive -------------------------------------------------
export PIP_CACHE_DIR="$AEROTRACE_CACHE/pip"
export PIP_DISABLE_PIP_VERSION_CHECK=1
export PYTHONPYCACHEPREFIX="$AEROTRACE_CACHE/pycache"

case ":$PATH:" in
  *":$AEROTRACE_VENV/bin:"*) ;;
  *) [ -d "$AEROTRACE_VENV/bin" ] && PATH="$AEROTRACE_VENV/bin:$PATH" ;;
esac
export PATH

# Number of parallel build jobs: leave two cores for the system/UI.
_aero_ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
export AEROTRACE_JOBS="${AEROTRACE_JOBS:-$(( _aero_ncpu > 3 ? _aero_ncpu - 2 : 2 ))}"
unset _aero_ncpu

# Refuse to continue silently if the external drive vanished.
aerotrace_require_drive() {
  if [ ! -d "$AEROTRACE_ROOT/Source" ]; then
    echo "AEROTRACE: workspace not reachable at $AEROTRACE_ROOT (external drive disconnected?)" >&2
    return 1
  fi
}
