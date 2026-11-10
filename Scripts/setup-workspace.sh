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

echo "AEROTRACE workspace ready at: $ROOT"
df -h "$ROOT" | awk 'NR==2 {print "Free space on workspace volume: " $4}'
