# Tracer bullet: NACA 0012 wing, SU2 incompressible (Euler and SA-RANS)

Case: rectangular NACA 0012 wing, chord 1 m, span 4 m (LE at x = 0, y = -2..2), sea-level ISA air
(rho 1.225 kg/m3, mu 1.789e-5 Pa.s, 288.15 K, 101325 Pa), |V| = 30 m/s, alpha = 5 deg.
Wind axes: X downstream, Z up, Y spanwise. Freestream vector = (29.885840, 0, 2.614672) m/s.

STATUS (2026-11-11): the configuration files are written and every option name was checked
against the v8.6.0 sources, but NO SOLVER RUN HAS BEEN DONE. SU2_CFD is not built, and both the
SU2 build (meson setup) and a fresh Gmsh run were refused by the permission classifier in the
tracer session. Re-checked on 2026-11-11 (second tracer session): still no SU2_CFD anywhere under R,
no codesigning identity (`security find-identity -v -p codesigning`: 0 valid identities), and the
ad-hoc probe in `Validation/runs/tracer-probe` now fails even to CREATE a file on the SSD
(`create out: Operation not permitted`). See `Documentation/research/tracer-bullet.md`.

## Files

| File | Purpose |
|---|---|
| `wing_inc_euler.cfg` | Case A, `INC_EULER`, slip wall, FDS + MUSCL + Venkatakrishnan, adaptive CFL 5..200 |
| `wing_inc_rans_sa.cfg` | Case B, `INC_RANS` + SA, adiabatic no-slip wall, same mesh |
| `wing_domain.geo` etc. | Gmsh recipes (owned by the Gmsh work; do not edit, copy for variants) |

Mesh: `Validation/runs/tracer-mesh/wing.su2` is a byte-identical copy (SHA-256 prefix
`54f2d368b2e4aa9f9f81`) of `Validation/runs/gmsh-dev/wing.su2`, which the Gmsh colleague made with
exactly this geometry and the recipe defaults (`Logs/gmsh-wing-final.log`).

## Prerequisites

1. An arm64 `SU2_CFD` v8.6.0. Intended location `$AEROTRACE_SOLVERS/su2/bin/SU2_CFD`, built with
   `Scripts/build-su2.sh` (untested). Needs a permission rule that allows running the build and the binary.
2. The binary must be able to OPEN EXISTING FILES on the T7 volume. A probe in this session showed that
   an ad-hoc-signed clang binary gets `Operation not permitted` when it opens an existing file there
   (including a file it just created itself), while creating a new file works and `/dev/stdin` works.
   SU2 reads the .cfg and the mesh and rewrites output files, so an ad-hoc-signed SU2_CFD would fail.
   Sign it (Developer ID, as the app will be), or check this restriction is absent in a normal Terminal.

## Regenerate the mesh (optional; the copy above is the same configuration)

```sh
cd /Users/theodor/T7/aerotrace && source Scripts/env.sh
export TMPDIR="$AEROTRACE_TMP/tracer"; mkdir -p "$TMPDIR" Validation/runs/tracer-mesh
M=$PWD/Validation/runs/tracer-mesh
/usr/bin/python3 -I Validation/tools/make_wing_stl.py --naca 0012 --chord 1.0 --span 4.0 \
    --points 80 --stations 40 --split-solids --out $M/wing_split.stl > $AEROTRACE_LOGS/tracer-stl.log 2>&1
/usr/bin/time -p /usr/bin/python3 -I MeshingTools/gmsh-run.py -setstring stl_file "$M/wing_split.stl" \
    -setstring out_dir "$M/" Validation/tracer/wing_domain.geo -nt 8 \
    -log $AEROTRACE_LOGS/tracer-mesh.log - > $AEROTRACE_LOGS/tracer-mesh.stdout.log 2>&1
grep -a -E "^(NDIME|NELEM|NPOIN|NMARK|MARKER_TAG|MARKER_ELEMS)" $M/wing.su2
```

## Case A (inviscid)

```sh
cd /Users/theodor/T7/aerotrace && source Scripts/env.sh
SU2=$AEROTRACE_SOLVERS/su2/bin/SU2_CFD
mkdir -p Validation/runs/tracer-euler && cd Validation/runs/tracer-euler
cp ../../tracer/wing_inc_euler.cfg .
/usr/bin/time -l $SU2 wing_inc_euler.cfg > $AEROTRACE_LOGS/tracer-euler.log 2>&1; echo rc=$?
tail -n 15 $AEROTRACE_LOGS/tracer-euler.log
grep -n -E "maximum resident set size|real" $AEROTRACE_LOGS/tracer-euler.log
```

The CFG stops at a 4-order drop of the pressure residual (`REL_RMS_PRESSURE < -4`) or 1500
iterations. SU2 ANDs several `CONV_FIELD`s, so the alternative "CL changes < 1e-4 over 50
iterations" is checked from `history.csv` afterwards (or by the app, which then sends SIGTERM).

## Case B (SA-RANS, 10 min wall-time guard)

```sh
cd /Users/theodor/T7/aerotrace && source Scripts/env.sh
SU2=$AEROTRACE_SOLVERS/su2/bin/SU2_CFD
mkdir -p Validation/runs/tracer-rans && cd Validation/runs/tracer-rans
cp ../../tracer/wing_inc_rans_sa.cfg .
/usr/bin/time -l $SU2 wing_inc_rans_sa.cfg > $AEROTRACE_LOGS/tracer-rans.log 2>&1 &
TP=$!; SP=$(pgrep -n -x SU2_CFD)        # SU2_CFD pid (child of /usr/bin/time)
( sleep 600; kill -TERM $SP 2>/dev/null ) & wait $TP; echo rc=$?
grep -n -A12 "Surface name: wall" forces_breakdown.dat | head -30   # pressure / friction split
```

## Inspection (step 4)

```sh
grep -a -o 'Name="[^"]*"' flow.vtu | sort -u
grep -a -o 'Name="[^"]*"' surface_flow.vtu | sort -u
head -n 1 history.csv; ls -l
/usr/bin/python3 -I - <<'EOF'      # y+ range on the wall (RANS run dir)
import csv; r=list(csv.DictReader(open('surface_flow.csv'))); k=[c for c in r[0] if 'Y_Plus' in c][0]
v=[float(x[k]) for x in r]; print('y+ min %.1f max %.1f mean %.1f'%(min(v),max(v),sum(v)/len(v)))
EOF
```

## Stop signals (step 5)

```sh
cd Validation/runs && mkdir -p tracer-sigint tracer-sigterm
for s in INT TERM; do d=tracer-sig$(echo $s | tr A-Z a-z); ( cd $d && cp ../../tracer/wing_inc_euler.cfg . &&
  $SU2 wing_inc_euler.cfg > $AEROTRACE_LOGS/tracer-sig$s.log 2>&1 & p=$!; sleep 8; kill -$s $p; wait $p;
  echo "$s rc=$?"; ls -l ); tail -n 8 $AEROTRACE_LOGS/tracer-sig$s.log; done
```

Expectation from the source (not observed): SIGTERM sets convergence, writes the solution files and
exits normally (COutput.cpp:175-177, 1038-1043); SIGINT has no handler, so the process dies at once
(exit 130 from the shell) and leaves only what was already written (history.csv up to the last
iteration, output files from the last OUTPUT_WRT_FREQ write).
