#!/bin/bash
# Meshes a prepared AEROTRACE mesh folder once with one change, for repeatability checks (V-2).
#
#   SRCDIR=<folder from `aerotrace mesh prepare`> mesh-once.sh NAME DIM THREADS "EXTRA GMSH LINES"
#   e.g. SRCDIR=$W/mesh mesh-once.sh fd_1 3 4 ""            # the recipe as written, 4 threads
#        SRCDIR=$W/mesh mesh-once.sh ma_1 2 1 "Mesh.Algorithm = 1;"
#
# Writes $OUT/NAME (default OUT: a folder in the user temp dir, internal disk), replaces the script's
# thread count, inserts the extra lines before "Mesh 3;", meshes to DIM (2: surf.msh, 3: mesh.su2) and
# prints the md5, the cell count and the time. Compare walls with wallhash.py (by coordinates).
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
OUT="${OUT:-$(getconf DARWIN_USER_TEMP_DIR)gmsh-repeat}"
name="$1"; dim="$2"; nt="$3"; extra="$4"
[ -n "$SRCDIR" ] && [ -f "$SRCDIR/domain.geo" ] || { echo "SRCDIR must hold domain.geo and surface.stl" >&2; exit 2; }
d="$OUT/$name"; rm -rf "$d"; mkdir -p "$d"; cp "$SRCDIR/surface.stl" "$d/"
out=mesh.su2; [ "$dim" = 2 ] && out=surf.msh
sed -e "s/^General.NumThreads = .*/General.NumThreads = $nt;/" \
    -e "s/^Mesh 3;/$extra\nMesh $dim;/" -e "s/^Save \"mesh.su2\";/Save \"$out\";/" "$SRCDIR/domain.geo" > "$d/domain.geo"
cd "$d" || exit 1
t0=$(/usr/bin/python3 -c 'import time;print(time.time())')
/usr/bin/python3 -I "$ROOT/MeshingTools/gmsh-run.py" domain.geo -nt "$nt" -log gmsh.log - >/dev/null 2>err.txt; rc=$?
t1=$(/usr/bin/python3 -c 'import time;print(time.time())')
cells=$(grep -m1 "^NELEM" "$out" 2>/dev/null | awk '{print $2}')
printf "%-14s rc=%s md5=%s cells=%s %.1fs\n" "$name" "$rc" "$(md5 -q "$out" 2>/dev/null)" "$cells" "$(echo "$t1-$t0" | bc)"
