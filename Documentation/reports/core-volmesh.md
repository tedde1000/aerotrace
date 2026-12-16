# Core module report: `volmesh`

Session 7 (2026-11-12), implemented directly by the session (Opus 5.5) from the `VOLMESH`
specification in `Scripts/workflows/core-modules.workflow.js`, then reviewed by two review agents
(specification and mutation testing; adversarial correctness) and corrected.

## Result

| | |
|---|---|
| Status | done and reviewed; commits `83f84ed` (module), `b075ec6`, `c39def6`, `b22dbef` (review) |
| Sources | `Source/Core/src/volmesh/` (`su2_mesh`, `mesh_topology`, `quality`, `mesh_report`, `mesh_render`), `src/api/api_volmesh.cpp` |
| Tests | `Source/Core/tests/volmesh/`: 32 doctest cases, 15,524 assertions; expected values for `tiny.su2` from an independent Python computation (`tests/volmesh/reference_values.py`) |
| Verified | `Scripts/build-core.sh --tree volmesh --target test_volmesh` and the full `Scripts/build-core.sh`: 100 % of 6 suites, no compiler warnings |
| C glue | in `libAeroCore.dylib`, the five symbols exported (`nm`), and smoke-tested through the dylib with `ctypes` under `/usr/bin/python3`: report, open, boundary, slice, and the error paths (missing file, unknown marker, zero normal, null arguments). Not unit-tested (test executables link the static module only) |
| Speed | 8.8 MB file with 196,608 tetrahedra read in 0.047 s (Release). Whole report: 0.12 s for the 195k-cell tracer mesh (9 MB), 0.34 s for the 477k-cell boundary-layer mesh (30 MB) |

## What it does

- `read_su2_mesh` / `parse_su2_mesh`: single pass over a memory buffer, no per-token allocation.
  NELEM and NPOIN in either order; blank lines, `%` comments, spaces around `=`, CRLF; the
  trailing element/point index is ignored (as SU2 ignores it). Cells must be volume cells of the
  mesh's dimension, marker faces one dimension lower. Every malformed input is
  `AERO_ERR_FORMAT` with the line number and what was expected (missing sections, short or long
  blocks, unknown types, wrong node counts, non-numeric or negative tokens, glued text, non-finite
  coordinates, out-of-range node indices, duplicate sections or markers, unknown keywords);
  absurd counts are `AERO_ERR_UNSUPPORTED` instead of an allocation. A 2D mesh gets z = 0.
- `assess_cells`: radius ratio for tetrahedra (3 r/R) and triangles (2 r/R); minimum corner
  scaled Jacobian for hexahedra, prisms, pyramids and quadrilaterals, normalised as in Verdict so
  that the ideal cell scores 1 (x 2/sqrt 3 for prisms, x sqrt 2 for the four base corners of
  pyramids), clamped to [0, 1]. A cell is inverted when its signed volume (area in 2D) is not
  positive, with the node orders SU2 accepts without re-orienting
  (`CPhysicalGeometry::Check_IntElem_Orientation`); inverted cells get quality 0.
- `mesh_report(workDir)`: the specified JSON layout and verdict rules (top of `mesh_report.cpp`).
- `boundary_render_mesh` and `slice_render_mesh`: as specified; see deviations 5-7.

## Real meshes (not unit tests: too large, run with a throwaway driver on copies)

| Mesh (`Validation/runs/gmsh-dev/`) | Cells | Report |
|---|---|---|
| `neg_leaky.su2` (3 STL triangles dropped) | 250,196 tets | **unusable**: all 24,187 wall faces lie between two cells (the mesher filled the wing); wall volume 0, -100 % against the STL |
| `wing.su2` (= tracer mesh) | 195,436 tets | acceptable: 2 cells below 0.1; wall volume 0.32600 vs STL 0.32674 (-0.23 %) |
| `wing_bl_del.su2` (prism boundary layer) | 220,300 prisms + 256,981 tets | acceptable: 0 inverted, so the prism convention matches Gmsh's output; 62 cells below 0.1 |
| `naca0012_2d.su2` | 9,254 triangles + 21,188 quads | 0 inverted; **unusable** only because its wall marker is named `airfoil` |

The leaky-surface test is decisive only because faces are oriented by their cells: summed with
the file's own orientation, the leaky mesh's wall faces enclose 0.32587, within 0.24 % of the STL.

## Deviations from the specification

1. **Extra checks that make a mesh unusable**: marker faces that are not on the boundary (no cell
   has such a face, or it lies between two cells) and faces shared by more than two cells.
   Reported as `boundary.markerFacesNotOnBoundary` and `boundary.nonManifoldFaces`. The first is
   the clearest leak signature in the real leaky mesh.
2. **`wall.enclosedVolume`** is the volume on the side of the wall away from the fluid, with each
   face oriented by its cell; wall faces that are not boundary faces are left out. Positive for a
   body inside the domain, negative when the wall encloses the fluid, 0 when the mesher filled the
   body.
3. **Skipped checks are visible**: missing `mesh-inputs.json` or `gmsh.log` adds an `info` issue;
   an unreadable, incomplete or non-positive expected volume adds a `warning`. They do not change
   the verdict. Issues are sorted error, warning, info. Issue codes are snake_case like the case
   validator's.
4. **Verdict levels of issues**: conditions that make a mesh "poor" are warnings, the condition
   for "acceptable" (some cells below 0.1) is an info.
5. **Slice**: a cell is drawn when one node is on or behind the plane and one is in front
   (`min <= 0 < max`), so a plane through a layer of nodes still shows one layer. Each face has
   its own vertices and flat normal (out of its cell), so each cell shows its own value;
   `aerocore.h` said "averaged from the cells" and was corrected.
6. **Boundary of a 2D mesh**: line segments without normals (the C API said "triangles"; corrected).
   Normals follow the node order in the file.
7. Percentile 1 is the nearest-rank value; histogram bins are [i/20, (i+1)/20), the last one
   includes 1.
8. **Files SU2 would misread** (from the review). The specification allows spaces around `=` and
   blank or `%` lines anywhere; SU2's reader (`CSU2ASCIIMeshReaderBase.cpp`) finds keywords as
   `NAME=` and cuts them off by length, and reads point, cell and marker lines one after another.
   The parser stays lenient but records the first such line (`Su2Mesh::su2MisreadLine`), and the
   report makes the mesh unusable (`su2_would_misread`). Gmsh output never triggers it.
9. **Stricter than the specification** (from the review): marker names must be printable ASCII
   without spaces (SU2 deletes spaces from tags); hexadecimal coordinates are refused (SU2 reads
   `0x1p3` as 0); a marker face listed twice is `boundary.duplicateMarkerFaces` and unusable.

## Questions for the lead

_Answered by the user on 2026-12-15: `DECISIONS.md` D-037 (`housekeeping-p16.md` section 5)._

- **Leak tolerance (2 %).** Measured wall volume against STL volume: draft-like meshes -0.2 to
  -0.4 %; the tiny test mesh (wall size 0.12 chords, coarser than any preset) -2.49 %, so the
  rule calls a correct coarse mesh leaky (pinned by a test). The real leak gives -100 % and
  24,187 non-boundary wall faces. A looser tolerance (e.g. 10 %) would still catch it.
- **2D wall marker.** `Validation/tracer/naca0012_2d.geo` names the wall `airfoil`; the report
  requires `wall`. Either the 2D recipe or the rule should change before a 2D path exists.
- **Specification leniency.** Allowing spaces around `=` and comment lines inside blocks contradicts
  SU2's reader; deviation 8 flags such files. Simpler would be to drop the leniency from the
  specification.
- **SU2 re-orients cells** with a consistently negative node order instead of failing. The report
  follows the specification (not positive = inverted), which is right for Gmsh output (consistent
  orientation, so a negative cell is a tangled one) but would call a consistently mirrored mesh
  from another tool unusable.

## Review

Two agents, time-boxed to about 40 tool calls each, on commit `83f84ed`; then fixed in three
tiers, each committed.

- **Correctness lens** (scratch probes against the built libraries): no wrong result, three
  robustness problems, all fixed in `b075ec6`: a marker name or log line that is not UTF-8 turned
  the report into `AERO_ERR_INTERNAL` (issue messages now pass through a UTF-8 cleaner; names must
  be printable ASCII); duplicate marker faces went unnoticed and were counted twice in the wall
  volume; marker tags that SU2 reads differently were accepted (deviations 8 and 9). Also fixed:
  exact reserve for prism and hexahedron face sorts (229 MB less peak for 1M hexahedra), slice
  normals that underflow or overflow, hexadecimal coordinates, the wording of the inverted-cell
  message (SU2 turns such cells around; in Gmsh output they are tangled). Confirmed correct: face
  and corner tables against SU2's orientation tests, ideal cells score 1, volumes, radius ratio
  against an edge-product formula, histogram and percentile edges, integer bounds, C glue.
- **Specification and tests lens**: 43 mutants, 20 killed, 22 survived, 1 equivalent; no
  specification requirement missing. Tests for all 22 survivors added in `c39def6` (values checked
  by hand and in Python), e.g. unique-minimum corners, the 0.02/0.1/0.5 % verdict limits on a
  384-cell cube with separate poor cells, quadrilateral wall faces and slices, area-weighted
  normals. One former survivor re-run: now killed. `aerocore.h` now lists issue keys and errors.
