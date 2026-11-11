# Gmsh 4.15.2 for AEROTRACE: install, recipes, failure signatures

Status 2026-11-11. Mac mini M4, macOS 27.2.1. R = /Users/theodor/T7/aerotrace.
All numbers below come from runs logged in `R/Logs/gmsh-*.log`.

## 1. Installation

```
cd R && source Scripts/env.sh
curl -L -o Dependencies/downloads/gmsh-4.15.2-MacOSARM-sdk.tgz \
     https://gmsh.info/bin/macOS/gmsh-4.15.2-MacOSARM-sdk.tgz
cd MeshingTools && tar xzf ../Dependencies/downloads/gmsh-4.15.2-MacOSARM-sdk.tgz
mv gmsh-4.15.2-MacOSARM-sdk gmsh
```

* Archive: 36,272,979 bytes, SHA-256
  `2ebbc7c241a1681fc21e1bd32fe7f6637449bf407dbd642cf4f8751d56d46b25`. 94 MB extracted.
* `bin/gmsh`: Mach-O 64-bit arm64, **ad-hoc, linker-signed** (codesign:
  `flags=0x20002(adhoc,linker-signed)`, no Team ID, no hardened runtime).
* `otool -L`: `@rpath/libgmsh.4.15.dylib` plus system libraries only (libz,
  libc++, libSystem, OpenGL, Cocoa, Accelerate LAPACK/BLAS). LC_RPATH lists the
  packager's build paths and `@executable_path/../lib`, so the SDK is
  self-contained as long as `bin/` and `lib/` stay side by side.
* `gmsh -info` (via the wrapper, see 1.1): Version 4.15.2, licence GPL, build
  20260324, FLTK 1.4.0, PETSc 3.17.4, OCC 7.8.1, MED 4.1.0. Build options include
  OpenCASCADE, OpenCASCADE-CAF, Hxt, Netgen, TetGen/BR, Metis, Mmg is NOT listed,
  Blossom, QuadMeshingTools, OptHom, Untangle, WinslowUntangler, OpenMP, Cgns,
  Med, Plugins, Parser, Fltk, ONELAB (full line in `Logs/gmsh-info.log`).

SDK contents: `bin/` (gmsh, onelab.py); `include/` (gmsh.h, gmshc.h,
gmsh.h_cwrap, gmsh.f90); `lib/` (libgmsh.4.15.2.dylib 82.7 MB + 2 symlinks,
gmsh.py, gmsh.jl, gmsh-4.15.2.dist-info); `share/doc/gmsh/` (README.txt,
LICENSE.txt, CREDITS.txt, CHANGELOG.txt, `tutorials/` t1-t21 .geo plus
c, c++, fortran, julia, python ports; `examples/` api, boolean,
post_processing, simple_geo, struct; images).

### 1.1 BLOCKER found: the SDK's `bin/gmsh` cannot run from the SSD

`bin/gmsh --version` aborts (exit 134) with
`dyld: Library not loaded: @rpath/libgmsh.4.15.dylib ... '.../MeshingTools/gmsh/lib/libgmsh.4.15.dylib' (open() failed with errno=1)`.
Diagnosis: every **ad-hoc-signed** process gets EPERM on `open()` of any file
on the external SSD. A 5-line clang-built test program could not `fopen`
`README.txt` either, inside or outside the Claude sandbox. Apple binaries
(`/usr/bin/python3`, `head`) and the Developer-ID-signed cmake from
`toolchain-venv` read the same files fine. Not fixed here (would need
quarantine/provenance or signing changes, which were not done). The app team
must check this on the shipping configuration (a properly signed app bundle
that embeds or spawns gmsh is likely fine; an ad-hoc dev build is not).

**Workaround in use:** `R/MeshingTools/gmsh-run.py` runs the real Gmsh
command line inside `/usr/bin/python3` through the SDK API
(`gmsh.initialize(argv, readConfigFiles=False, run=True)`), so it accepts
exactly the `gmsh` arguments:

```
/usr/bin/python3 -I R/MeshingTools/gmsh-run.py <file.geo> [options] -
```

It also (a) sets HOME/TMPDIR to `$AEROTRACE_TMP/gmsh-home` (storage rule),
(b) adds `-setnumber General.AbortOnError 3` so the first `Error` raises and
the exit code is 1 (the plain app exits 0 after errors, see 6),
(c) also returns 1 if the `-log` file contains a line starting with `Error`.
`AEROTRACE_GMSH_KEEPGOING=1` disables (b). `R/MeshingTools/gmsh-meshcheck.py
mesh.msh` prints parsable mesh/wall/quality metrics (section 5).

### 1.2 Licence (`share/doc/gmsh/LICENSE.txt`)

GNU GPL version 2 or later "with the following exception". The exception is
NOT a general linking exception: "The copyright holders of Gmsh give you
permission to combine Gmsh with code included in the standard release of
Netgen ..., METIS ..., OpenCASCADE ... and ParaView ... under their respective
licenses." Linking libgmsh into AEROTRACE would therefore put the app under the
GPL; running gmsh as a separate process (as the wrapper does) is the usual way
around it. Get this confirmed by whoever owns licensing.

## 2. Test geometry: `R/Validation/tools/make_wing_stl.py`

```
python3 make_wing_stl.py --naca 0012 --chord 1.0 --span 4.0 --points 80 \
        --stations 40 --out wing.stl [--binary] [--split-solids]
```
Standard library only. Closed TE (-0.1036), cosine spacing, flat tip caps
(ladder triangulation), shared vertices indexed once (bit-identical). Output
for the default wing: 13116 triangles, 6560 vertices, bbox (0,-2,-0.059989) to
(1,2,0.059989), planform area 4.000000 m^2, enclosed volume 0.326740 m^3,
watertight OK, exit 0. NACA 4412 binary: 13116 triangles, volume 0.327877.
`--split-solids` writes `solid upper|lower|tip_ymin|tip_ymax` blocks (ASCII),
needed by the 3D recipe (section 3.1). Test hooks: `--drop-triangles 3` prints
`watertight : FAIL (5 problems)` and exits 1; `--intersect-copy 0.3` makes a
watertight but self-intersecting double wing (exit 0, volume 0.653480).

## 3. 3D recipe: `R/Validation/tracer/wing_domain.geo`

```
cd R && source Scripts/env.sh
/usr/bin/python3 -I MeshingTools/gmsh-run.py Validation/tracer/wing_domain.geo \
    -nt 8 -log $PWD/Logs/gmsh-wing-final.log -
```
`-` = parse the script then exit (the script itself does `Mesh 3` and the
three `Save`s). Tunables are `If(!Exists(x)) x = ...; EndIf` so any of them can
be overridden with `-setnumber name value` / `-setstring name value`
(stl_file, out_dir, out_base, classify, lc_wall, lc_far, dist_min, dist_max,
lc_wake, wake_x0/x1/hy/hz/th, box extents in chords, nthreads, analyse).
CLI-driven variant: `-setnumber do_mesh 0 -3 -o wing.su2` (not separately
timed). Relative paths resolve from the .geo directory; outputs go to
`R/Validation/runs/gmsh-dev/` (wing.su2, wing.msh v4.1, wing.vtk).

Syntax notes learned the hard way: `Merge stl_file;` with a string variable is
a parse error ("Unknown variable") - use `Merge StrCat(stl_file);`. `-string
"Mesh.Algorithm3D=1;"` is parsed BEFORE the file, so the file's own setting
wins; make the option a variable instead.

Key choices and reasons:
* Box from built-in points/lines/plane surfaces: x -10..21 (10 chords before
  the LE, 20 after the TE), y -12..12, z -10..10. `Volume(1) = {box loop, wing
  loop}` makes the wing a hole.
* Physical Surface "wall" (all wing surfaces), "farfield" (6 faces), Physical
  Volume "fluid"; `Mesh.SaveAll = 0`, so only these are written and they become
  the SU2 markers.
* Sizes only from fields: `Mesh.MeshSizeFromPoints = 0`,
  `MeshSizeFromCurvature = 0`, `MeshSizeExtendFromBoundary = 0`,
  `MeshSizeMax = lc_far`. Field 1 Distance (wing surfaces, Sampling 100),
  field 2 Threshold (lc_wall to lc_far between dist_min 0.02 and dist_max 6 m,
  linear), field 3 Box wake (x 0.8..8, |y|<2.3, |z|<0.6, size lc_wake,
  Thickness 1.5), field 4 Min = background.
* `Mesh.Algorithm = 6` (Frontal-Delaunay remeshes the STL patches),
  `Mesh.Algorithm3D = 10` (HXT, multithreaded), `Mesh.Optimize = 1`.
* Plugin(AnalyseMeshQuality) runs after `Mesh 3` (analyse=1) for log stats.

### 3.1 STL surface handling: why `classify = 0` and `--split-solids`

ClassifySurfaces{40 deg, includeBoundary 1, forceParametrizablePatches 1,
curveAngle 180} on the single-solid wing (`classify = 1`): Gmsh found 32
surfaces / 78 curves. With forceParametrizable = 0 it found only 3 surfaces
(two caps of 158 triangles, one skin of 12800) and 2 curves: **the sharp TE
is NOT kept as a curve**, because a feature edge that does not separate two
regions (the skin wraps round the smooth LE back to the TE) is dropped. The
32 patches then come from splitting for parametrisation (log: "split in 2
parts because poincare characteristic 2 is not 0" / "parametrized triangles
are too small"), with patch borders at arbitrary places. Result: sliver
surface triangles (min wall edge 0.00013 m) and 49 tets with gamma < 0.1
(min gamma 0.0008).

Fix used by default: write the wing as 4 solids (`--split-solids`), merge, then
`CreateTopology; CreateGeometry;` (`classify = 0`). This gives 4 surfaces and
6 curves: TE (x=1, y -2..2), LE, and the 4 tip edges (upper/lower at each
tip). TE and tip edges are then mesh curves, so they stay sharp and both sides
are remeshed conformingly. Same sizes: min wall edge 0.0110 m, min gamma 0.1226,
0 tets below 0.1. For a user STL without patches, `classify = 1` is the
generic path, but expect the TE caveat above.

### 3.2 Results (defaults: lc_wall 0.03, lc_wake 0.12, lc_far 2.0, 8 threads)

`Logs/gmsh-wing-final.log`, `MeshingTools/gmsh-meshcheck.py`:
* 38048 nodes, 195436 tetrahedra; 3D step `Done meshing 3D (Wall 0.618366s,
  CPU 3.95562s)`, whole run about 1-4 s wall (sweep runs: 4 s).
* Wall remeshed: 22036 triangles on "wall" vs 13116 in the STL; wall edges
  0.0085 / 0.0296 / 0.0532 m (min/mean/max); wall area 8.3119 m^2; enclosed
  volume of the remeshed wall 0.326004 m^3 (STL 0.326740, -0.2 %); 134 wall
  nodes on the TE line (x = 1, |z| < 1e-6), wall x max = 1.000000000.
* Quality (all tets): gamma min 0.0616, 1st percentile 0.3473, mean 0.7384,
  2 tets below 0.1, none <= 0. Plugin: `ICN = 0.234, 0.786, 0.999`,
  `IGE = 0.205, 0.808, 1`, `minJ/maxJ = 1, 1, 1 (worst, avg, best)`.
* SU2 check (grep): `NDIME= 3`, `NELEM= 195436`, `NPOIN= 38048`, `NMARK= 2`,
  `MARKER_TAG= wall` / `MARKER_ELEMS= 22036`, `MARKER_TAG= farfield` /
  `MARKER_ELEMS= 2238`; element lines start with VTK type 10 (tetra).
  Files: wing.msh 9.8 MB, wing.su2 9.2 MB, wing.vtk 8.6 MB.
* Not deterministic to the element: two identical runs (lc_wall 0.04) gave
  12476 and 12486 wall triangles (multithreaded meshing).
* `gmsh wing.msh -check` (Logs/gmsh-check.log): coherence checks for duplicate
  nodes, duplicate elements and isolated nodes ran, no warnings, exit 0.

### 3.3 Size sweep (rules of thumb, `Logs/gmsh-sweep-*.log`)

| lc_wall | lc_wake | lc_far | wall tris | tets | nodes | 3D wall time | run |
|---|---|---|---|---|---|---|---|
| 0.04 | 0.16 | 2.0 | 12486 | 103045 | 20586 | 1.25 s | 2 s |
| 0.03 | 0.12 | 2.0 | 21948 | 195643 | 38025 | 2.45 s | 4 s |
| 0.025 | 0.12 | 2.0 | 31526 | 239498 | 47609 | 2.96 s | 4 s |
| 0.02 | 0.10 | 2.0 | 49170 | 391170 | 76669 | 4.75 s | 7 s |
| 0.015 | 0.08 | 2.0 | 86994 | 737388 | 142257 | 9.47 s | 13 s |
| 0.03 | 0.12 | 1.0 | 22156 | 380825 | 68972 | 2.12 s | 3 s |
| 0.03 | 0.12 | 4.0 | 21818 | 128983 | 27318 | 2.83 s | 4 s |

* Wall triangles ~ 20 / lc_wall^2 for this 8.3 m^2 wetted area, i.e. about
  2.4 x area / lc_wall^2 (0.04 -> 12.5k, 0.03 -> 22k, 0.015 -> 87k).
* Tets scale roughly with 1/lc_wall^2 near the wall plus the wake box; for
  this wing 8-9 tets per wall triangle at lc_far 2.
* Halving lc_far (2 -> 1) doubles the tets (196k -> 381k); doubling it
  (2 -> 4) removes a third (196k -> 129k). The far-field size is the main
  lever on total cell count, the wall size on surface resolution.
* Throughput on the M4 with HXT, 8 threads: about 78-82k tets per wall-second
  of 3D meshing; total run about 1.4x the 3D time. 400k tets in ~7 s, so the
  3-minute budget is far away; memory was not an issue.

## 4. Batch statistics and quality: parsable lines

From any meshing log (`-log file`, prefix `Info    : `):
* `Info    : <N> nodes <M> elements` - after each `Mesh n`; M counts all
  element types incl. points/lines/triangles.
* `Info    : Done meshing 3D (Wall <s>s, CPU <s>s)` (same for 1D, 2D).
* HXT: `Info    :  	Final tet. mesh contains <N> tetrahedra` - HXT's own
  count before Gmsh's optimisation; it differs from the saved count
  (127984 vs 105283 in one run). Use the SU2 header or meshcheck instead.
* `Info    : Writing <N> elements and <M> nodes` - SU2 writer, N = NELEM.
* Plugin(AnalyseMeshQuality) (needs `Mesh 3` first, `.DimensionOfElements = 3`,
  `.JacobianDeterminant/IGEMeasure/ICNMeasure = 1`, `.CreateView = 0`, `.Run`):
  `Info    : minJ      = 4.32e-06,    0.457,     31.2 (min, avg, max)`,
  `Info    : minJ/maxJ =        1,        1,        1 (worst, avg, best)`,
  `Info    : IGE       =    0.205,    0.808,        1 (worst, avg, best)`,
  `Info    : ICN       =    0.234,    0.786,    0.999 (worst, avg, best)`.
  Regex: `^Info\s*:\s*(minJ/maxJ|minJ|IGE|ICN)\s*=\s*(\S+),\s*(\S+),\s*(\S+)`.
* SU2 header: `^(NDIME|NELEM|NPOIN|NMARK|MARKER_TAG|MARKER_ELEMS)= ?(.*)$`.
* `R/MeshingTools/gmsh-meshcheck.py mesh.msh` prints `key: value` lines:
  `elements.Tetrahedron_4`, `elements.Prism_6`, `nodes`, `wall.triangles`,
  `wall.area`, `wall.volume`, `wall.te_nodes`, `wall.edge_min/mean/max`,
  `quality.{minSICN,minSIGE,gamma}.{min,p01,mean,below_0.1,negative}`.
* `-check` on a .msh: prints `Checking mesh coherence`, `Checking for duplicate
  nodes/elements`, `Checking for isolated nodes`, warnings only on problems.

## 5. Failure signatures (negative tests, classify = 1, wrapper default)

| Input | Exit code | What Gmsh says | What the mesh is |
|---|---|---|---|
| leaky STL (3 triangles dropped) | **0** (also 0 in keep-going mode) | no Error. `Info : Model has 0 non manifold mesh edges and 5 boundary mesh edges`; `Warning : 58 elements remain invalid in surface 12` (64 in a 2nd run); "Triangle not found for first derivative" Info lines | **A wrong mesh**: 250196 tets of which 7438 have centroids inside the wing (watertight run: 0). |
| self-intersecting (two overlapping wings) | 1 (wrapper); 0 from the plain app behaviour | `Error   : HXT 3D mesh failed`, keep-going adds `Warning : No elements in volume 1` | keep-going still writes an SU2 file with `NELEM= 0` / `NPOIN= 0` |
| BL top surface not recoverable (sec. 7, HXT) | 1 | `Info : Recovering 25 missing facet(s)`, `Info : failed to recover constrained lines/triangles`, `Error : HXT 3D mesh failed` | none |

Detection rules for the app: (1) check watertightness and orientation before
meshing (same edge test as make_wing_stl.py), because Gmsh will happily mesh
the inside of a leaky wing; (2) treat `boundary mesh edges` > 0 or `non
manifold mesh edges` > 0 in the classify log line as fatal; (3) any line
starting with `Error` = failure; (4) `NELEM= 0` in the SU2 = failure; (5)
compare `wall.volume` from meshcheck with the STL volume.

## 6. 2D recipe: `R/Validation/tracer/naca0012_2d.geo`

```
/usr/bin/python3 -I MeshingTools/gmsh-run.py Validation/tracer/naca0012_2d.geo \
    -nt 4 -log $PWD/Logs/gmsh-naca2d.log -
```
NACA 00xx generated in the script (For loops, closed TE coefficient -0.1036,
cosine spacing, npts = 200 per side, two splines upper TE->LE and lower
LE->TE), far-field circle radius r_far = 100 chords (4 arcs) centred at
mid-chord. Fields: Distance+Threshold on the airfoil (lc_af 0.005 c) and on
LE/TE points (lc_edge 0.001 c) up to lc_far 10 c. BoundaryLayer field: Size =
bl_first = 4e-6 c, Ratio = bl_ratio = 1.15, Thickness = 0.02 c, SizeFar =
lc_af, Quads = 1, FanPointsList = {TE} with Mesh.BoundaryLayerFanElements = 9;
Frontal-Delaunay triangles outside. Physical Curve "airfoil", "farfield",
Physical Surface "fluid".

Result (exit 0, about 1 s, no warnings): 26467 nodes, `Done meshing 2D (Wall
0.28 s)`. SU2: `NDIME= 2`, `NELEM= 30442` (21188 quads type 9, 9254 triangles
type 5), `NPOIN= 26068`, `NMARK= 2`, `MARKER_TAG= airfoil` `MARKER_ELEMS= 442`,
`MARKER_TAG= farfield` `MARKER_ELEMS= 64`; node lines are `x y index` (first:
`1 0 0`, the TE). Smallest edge in the mesh 1.263e-06 c (below bl_first, most
likely in the TE fan; the first-cell height on the airfoil was not measured
separately). minSICN min 0.0016 (stretched BL quads), none <= 0.
Not yet done: y+ check with a solver run, AoA rotation (done by the solver).

## 7. 3D prism boundary layer: `wing_domain_bl.geo` (experimental)

Pattern of examples/api/aneurysm.py in .geo form: `CreateTopology;
CreateGeometry;` on the split STL, `Geometry.ExtrudeReturnLateralEntities = 0`,
`bl[] = Extrude{ Surface{wing[]}; Layers{n[], h[]}; Recombine; };` (10 layers,
first 1e-4 m, ratio 1.25, total 3.3 mm), BL top surfaces (`bl[2i]`) form the
inner Surface Loop of the box volume; Physical Volume "fluid" = box volume +
BL volumes.

* HXT (`algo3d = 10`), extrusion along the STL normals (+1) and against (-1):
  both exit 1, `Error : HXT 3D mesh failed` after `Recovering 25 missing
  facet(s)` / `failed to recover constrained lines/triangles`.
* Delaunay (`-setnumber algo3d 1`), +1: exit 0, no warnings, 4 s.
  157652 nodes; 220300 prisms (22030 wall triangles x 10 layers) + 256981
  tets; SU2 `NELEM= 477281`, `MARKER_ELEMS= 22030` (wall) / 2240 (farfield),
  element types 10 and 13. No element with minSICN/gamma <= 0, gamma min
  0.0580 (62 below 0.1), no element centroid inside the wing.
* Honest assessment: a mesh is produced and no element is inverted, but
  validity at the sharp TE is NOT demonstrated. The extrusion uses one
  averaged node normal on the TE line (upper and lower normals are almost
  opposite), so the layers fold into a thin wedge behind the TE, and HXT
  could not recover 25 facets of the BL top surface - a sign of
  near-degenerate or touching facets there or at the tip corners. Not run
  through a solver. Treat as experimental; for production BL meshes on sharp
  TEs, consider the 2D approach (fan at TE) or an external BL mesher.

## 8. Files

* `R/MeshingTools/gmsh/` (SDK), `R/MeshingTools/gmsh-run.py`,
  `R/MeshingTools/gmsh-meshcheck.py`
* `R/Validation/tools/make_wing_stl.py`
* `R/Validation/tracer/wing_domain.geo`, `naca0012_2d.geo`, `wing_domain_bl.geo`
* `R/Validation/runs/gmsh-dev/`: wing.stl, wing_split.stl, wing4412_bin.stl,
  wing_leaky.stl, wing_selfint.stl, wing.{su2,msh,vtk}, wing_classify.*,
  naca0012_2d.{su2,msh}, wing_bl_del.{su2,msh}, neg_*, sweep/*.su2
* Logs: `R/Logs/gmsh-*.log`
