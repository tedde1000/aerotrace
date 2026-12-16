#!/bin/bash
# Creates the unversioned workspace folders. Safe to run repeatedly.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd -P)"

for d in Applications Build Cache Dependencies Libraries MeshingTools Solvers \
         Temporary Projects Geometry Simulations Meshes Results Exports Logs \
         Validation/runs; do
  mkdir -p "$ROOT/$d"
done

# Gmsh's wrapper: Scripts/gmsh-run.py is the tracked master; engines are started through the copy in
# MeshingTools/ (not versioned), beside the SDK. Installed only when missing: an installed copy is never replaced.
if [ ! -e "$ROOT/MeshingTools/gmsh-run.py" ]; then
  cp "$ROOT/Scripts/gmsh-run.py" "$ROOT/MeshingTools/gmsh-run.py"
  echo "Installed MeshingTools/gmsh-run.py from Scripts/gmsh-run.py"
elif ! cmp -s "$ROOT/Scripts/gmsh-run.py" "$ROOT/MeshingTools/gmsh-run.py"; then
  echo "MeshingTools/gmsh-run.py differs from Scripts/gmsh-run.py: left as it is (compare them with diff)"
fi

echo "AEROTRACE workspace ready at: $ROOT"
df -h "$ROOT" | awk 'NR==2 {print "Free space on workspace volume: " $4}'
