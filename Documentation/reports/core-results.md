# Core module `results` — report (stages A and B)

_Session 11, 2026-11-17, two parts. Implemented directly by the lead session (Opus 5.5), advisor consulted before
coding and at each decision. Specification: `RESULTS` + `PRE` in `Scripts/workflows/core-modules.workflow.js`.
Stage A: opening, fields, info, orientation, forces, glue. Stage B: the core's vorticity and Q-criterion, slice,
streamlines, isosurface, probe, timings._

## Status

Stages A and B are complete: items 1–12 and every test tagged [A] or [B]. Deviations 11–15 below are stage B's;
deviation 11 (where a streamline ends) is a decision for the user.

```
Scripts/build-core.sh --target test_results   ->  100% tests passed out of 1
doctest (direct run):  test cases: 50 | 50 passed | 0 failed | 1 skipped (timings, opt-in);  assertions: 43691 | 43691 passed;  stderr: 0 lines
Scripts/build-core.sh                         ->  100% tests passed out of 10 (only the known duplicate-library linker warning)
```

Through the installed `libAeroCore.dylib` (`ctypes`, `/usr/bin/python3`):
- stage A: wing-draft opens (surface only), the info lists `totalPressureAboveFreeStream` and `inviscid`, and the
  integration gives CL 0.297477, CD −0.013366, CMy −0.021295 (SU2's own values);
- stage B, on su2-tiny: `aero_results_slice` at x = 0.5 gives 530 vertices with 13 fields;
  `aero_results_isosurface("qCriterion", 0)` gives 1667 vertices; `aero_results_streamlines(NULL)` gives
  1676 line vertices with 15 fields (the 13 plus `integrationTime` and `seedIndex`);
  `{"direction":"up"}` gives `AERO_ERR_INVALID_ARGUMENT` with "options.direction: must be …" and a null mesh;
  the probe at (0.5, 0, 1) is inside, Cp −0.089283.

| Item | State |
|---|---|
| 1 Opening (`results_data.*`) | tested |
| 2 Fields (`fields.*`), solver and derived fields without vorticity/Q | tested (conversion rows tested on generated grids; see "not checked") |
| 2 [B] own vorticity and Q-criterion (`fields.cpp`, `vtkGradientFilter`) | tested (analytic fields only) |
| 3 `aero_results_info_json` (`results_info.*`) | tested |
| 4 Orientation and `aero_results_surface` (`surface_topology.*`, `results_info.*`) | tested |
| 5 slice (`volume_extracts.*`) | tested |
| 6 streamlines (`streamlines.*`) | tested (where a line ends: deviation 11); the 20-million-vertex refusal untested |
| 7 isosurface (`volume_extracts.*`) | tested |
| 8 probe (`volume_extracts.*`) | tested |
| 9 `aero_results_integrate_forces_json` (`force_integration.*`) | tested |
| 10 C glue (`src/api/api_results.cpp`) | tested (compiled into `test_results` by `tests/results/test_api.cpp`; full build and dylib link clean; every call through the dylib) |
| 11 tests [A] and [B] | all written and passing |
| 12 timings (`tests/results/test_timings.cpp`, opt-in) | measured once (see "Facts") |

## What the module does

- **Open.** `open_results(runDir)` reads `case.snapshot.json`, then `flow.vtu` and `surface_flow.vtu` (either may be
  missing; neither is `AERO_ERR_NOT_FOUND` naming `solver.outputEvery`). One `vtkCommand` observer is attached to the
  reader, to its executive, and through `SetReaderErrorObserver`/`SetParserErrorObserver` to the XML parser: a
  garbage file and a real file cut off inside its binary data both give `AERO_ERR_FORMAT` with VTK's words and
  nothing reaches stderr (checked by running the test binary with stderr captured: 0 lines). Failure is decided by
  the observer, not by the returned grid. Cell types other than triangles/quadrilaterals (wall) and
  tetrahedra/prisms/pyramids/hexahedra (volume) are `AERO_ERR_UNSUPPORTED`; corner counts, point indices and array
  lengths are checked (`AERO_ERR_FORMAT`).
- **Which iteration.** SU2 rewrites both files during a run (every `solver.outputEvery` iterations and at the end)
  and nothing in them says which iteration they hold. This module cannot tell; hosts must label results with
  `aero_solver_status_json`.
- **Fields.** SU2's arrays are converted in double and stored as float under the field id, and SU2's arrays are
  removed (the field arrays are the only copy); the volume also carries `aero:velocity` [m/s] for stage B's filters.
  The F3 test runs on the raw values before conversion. Wall quantities come from `surface_flow.vtu` only; their
  copies in `flow.vtu` are dropped and the definitions say so. Every array AeroCore does not know is an `su2:*`
  field, unchanged. NaN is kept, counted per field and reported (`nonFiniteValues`).
- **Wall topology.** Directed-edge check (every edge once in each direction), components by union-find over shared
  edges, each closed component oriented by the sign of its enclosed volume. Node area vectors follow SU2's own
  boundary dual faces (`CPhysicalGeometry::SetBoundControlVolume`): in every cell, the polygon vertex – edge midpoint
  – cell centroid – edge midpoint. For a triangle that is exactly one third of its area vector (the F4 rule); for a
  quadrilateral it is what SU2 integrates with.
- **Forces.** F4 pressure part, friction part (1/S) Σ Cf_i |A_i| when SU2 wrote `Skin_Friction_Coefficient`,
  momentum 0, projections on `flow_state`'s axes, the run's own reference values, notes in the specified order.
  tiny and wing-draft reproduce SU2's nine totals within 2e-6; reversed winding gives the same totals within 1e-9.
- **Vorticity and Q (stage B).** `vtkGradientFilter` on a copy of the volume's structure carrying only
  `aero:velocity` (gradient off, vorticity and Q on, exact gradients), own output names. Fields `vorticityMagnitude`,
  `vorticityX/Y/Z` [1/s] and `qCriterion` [1/s²] = ½(‖Ω‖² − ‖S‖²), volume only, `source: derived`, after
  `temperature` in the table. A rigid rotation gives vorticity (0, 0, 6) and Q = 9, a pure strain 0 and −9 (1e-5).
  The cell and point locators (`vtkStaticCellLocator`, `vtkStaticPointLocator`) are built at open.
- **Slice.** `vtkCutter` with a `vtkPlane`, then `vtkTriangleFilter`; every volume field travels with it,
  interpolated linearly in the cells; every vertex normal is the unit plane normal; a plane missing the volume gives
  an empty mesh.
- **Isosurface.** `vtkContourFilter` on any volume field by id; merged vertices carrying every volume field;
  area-weighted vertex normals whose side is not defined. A value outside the range gives an empty mesh.
- **Probe.** The containing cell from the shared cell locator (squared tolerance (1e-9 · diagonal)²), values
  interpolated with that cell's own weights, plus the solver's values at the nearest node; NaN is written as `null`.
- **Streamlines.** `vtkStreamTracer` on `aero:velocity` with a static cell locator (the volume has a hole where the
  body is), Runge–Kutta 4-5, steps in cell lengths (initial 0.2, minimum 0.01, maximum 0.5), at most 20000 steps,
  `maxLength` or the volume's diagonal per direction, terminal speed 1e-6 V_inf. Seeds: the default line (40 points
  a quarter body length upstream of the wall, at its middle height, across its span widened by 10 % each side),
  a line, a grid or a list of points; 1 to 10000, kept in the caller's order. Output: segments
  (`AERO_PRIMITIVE_LINES`) with every volume field, `integrationTime` [s] (negative backward) and `seedIndex` (from
  VTK's cell array `SeedIds`, which indexes the source points). "both" gives a forward and a backward line per seed.
  Option errors name the key (`options.seed.count: …`); no seed inside the volume is `AERO_ERR_INVALID_ARGUMENT`;
  more than 20 million vertices is `AERO_ERR_UNSUPPORTED`, refused before the mesh is built.

## Deviations from the specification

1. `su2:<Name>:magnitude` has `"source":"derived"`, not `"solver"`: the core computes it, and `aerocore.h` defines
   `source` as who computed the field. Its components keep `"solver"`.
2. Unknown arrays with neither 1 nor 3 components become `su2:<Name>:0 … :n-1` (the specification covers 1 and 3).
   Known arrays with an unexpected component count (e.g. a 2-component `Velocity`) are `AERO_ERR_FORMAT`.
3. Quadrilateral walls use SU2's dual construction for the node area vectors (see above); the triangle split of
   item 4 is used for the edge check, the enclosed volume, the area and the render triangles.
4. Additional issue codes: `nonFiniteValues` (one per affected field) and `vtkWarning` (VTK reader warnings,
   with the file name). An empty grid (0 points or 0 cells) is `AERO_ERR_FORMAT`.
5. The info JSON's `"surface"` is `null` without a wall file. The open time is kept in `ResultsData::openSeconds`
   but not added to the info JSON (not among the documented added keys).
6. The forces get one more note, last, when wall nodes have no finite pressure coefficient (their totals are
   then `null`).
7. VTK's executive notice "Algorithm … returned failure for request: <request dump>" is dropped from the
   `AERO_ERR_FORMAT` message when the reader or parser already described the failure (it repeated the failure with
   pointer addresses); it is replaced by a short sentence when it is the only error.
8. `wallShearStress` has kind `magnitude` (it is |Cf| q_inf). The render triangles of a reversed component are
   flipped as well, so winding and normals agree (a host may cull by winding); triangles of an open wall keep the
   file's winding.
9. Definitions state the free-stream factor used (e.g. "times rho_inf V_inf^2 = 1102.5 Pa"); numbers are written
   with `format_significant` (6 significant digits, locale independent), added to `fields.hpp`.
10. The `su2:*` definitions are sentences: "Written by SU2 as Name, non-dimensional, not converted (unknown to
   AeroCore)." (capital, final period); components add "(component x)".

Stage B:

11. **Where a streamline ends (decision for the user).** The specification's test expected a line to end on the
   outflow face with its last `integrationTime` equal to (xmax − x_seed)/V within 1 %. VTK drops the step that would
   leave the volume and has no closing step to the boundary, so a line ends at its last point inside, up to half a
   cell length (the largest step) short of the face, and its last time is the time to that point. Measured in
   uniform 3 m/s flow on the unit cube: 0.0206 m short at 10 and at 20 cells a side, so the last time was 2.6 %
   below (xmax − x_seed)/3 at 10 cells; refining far enough for 1 % would need about 100 cells a side (millions of
   tetrahedra). The tests instead check what holds exactly: 3 |t| equals the distance travelled at every vertex
   (1e-5), and the gap to the face lies between 0 and half a cell diagonal (0.5·√3/n), forward and backward, at
   n = 10 and n = 20; `maxLength` stops a line at exactly that length. `aerocore.h` and `streamlines.hpp` say where a
   line ends. Options: accept this, or add a closing sub-step to the boundary (new numerical code, not built).
12. `parse_json` (common) now maps nlohmann's number overflow (`1e999`, an `out_of_range` exception it did not
   catch) to `AERO_ERR_INVALID_JSON`, for every caller; tested in `test_common`. Non-finite numbers therefore cannot
   arrive through JSON text: the specification's "non-finite → `AERO_ERR_INVALID_ARGUMENT` naming the key" is
   unreachable, and the finite checks stay as guards.
13. With no wall file the specification's default seed (body = volume bounds) lies upstream of the whole volume, so
   the call fails with "None of the 40 seeds lies inside the flow volume." plus a sentence asking for a `"seed"`.
   No other default was invented.
14. `count`, `countU` and `countV` are optional, defaulting to 40, 8 and 8 (the values in `aerocore.h`'s example);
   `countU · countV` above 10000 is refused naming `countU`.
15. VTK 9.7 deprecates `SetInterpolatorTypeToCellLocator`; the tracer uses `SetCellLocatorToStaticCellLocator`
   (the same locator class). The tracer builds its own locator rather than sharing the one built at open.

## Not checked (written but untested, or unverifiable here)

- No viscous SU2 run has been read: every viscous/turbulent conversion row is tested on generated grids only, and
  its definition ends with "Conversion not yet checked against a real viscous run." The friction integral is tested
  on a generated box only.
- Quadrilateral walls are not checked against an SU2 run (the box test is exact for any rule with a linear Cp).
- Tested only in part: the two F3 triggers (Pressure vs Cp/2, median Density) fire together in the one mismatch
  test; `"range": null` (a field with no finite value) and `"liftToDrag": null` (cd = 0) are not exercised.
- Written but untested: corner-count and point-index checks, non-numeric arrays, arrays shorter than the point
  count (VTK's reader fails first, so these only guard in-memory inconsistencies), `vtkWarning` issues (no file
  that makes VTK warn was found), values beyond float's range, an unknown array whose component counts differ
  between the two files, the "undefined" forces note.
- Stage B, tested on tetrahedra only: the probe's weights and the tracer in prism, pyramid and hexahedron cells
  (SU2 boundary-layer meshes will have prisms). Vorticity and Q are checked on analytic fields, not against another
  tool on a real run; tiny's streamlines are checked only to stay inside the volume's bounds.
- Stage B, written but untested: the 20-million-vertex refusal (needs a result that large), the terminal-speed stop,
  the "VTK did not carry the field" and "returned no IntegrationTime or SeedIds" internal errors, and
  `check_filter`'s `AERO_ERR_INTERNAL` for slice, isosurface and streamlines (no input found that makes those
  filters report an error), a seed inside the volume that yields no line (an empty mesh with `AERO_OK`), and a
  `flow.vtu` without `Velocity` (the `AERO_ERR_NOT_FOUND` branch of streamlines).

## Review

One read-only review agent (Sonnet, about 18 tool calls, after the code was committed) re-derived F3, F4, the dual
area vectors, closedness, orientation, note order and JSON key order: no physics, sign or normalisation bug. Fixed:
a non-finite skin-friction coefficient now gets its own "undefined" note; the turbulence definitions end with
"Conversion not yet checked against a real viscous run." (the turbulence sentence now comes before it);
`aero_results_info_json` nulls its output first; tests strengthened (total-pressure counts and maximum computed
from the arrays, info range over both grids, Cf with three non-zero components and its moments, SU2's sideslip
angle in the note, the "differs" rule on area, length and origin, a 2-component Velocity, the wall-less surface
through the glue). Parked (stage B session or later): a closed component with near-zero enclosed volume gets an
arbitrary orientation without a warning; a wall point in no cell gets a zero normal and is skipped silently; the
normal test checks the sign at one vertex per wall. These three are still open after stage B.

Stage B had no independent review agent; the advisor (Fable) was consulted before the code and on the streamline
end-point question, which changed the test from a widened tolerance to the exact checks of deviation 11.

## Facts observed (keep)

- tiny: Cp + |V/V_inf|² reaches 1.515; above 1.02 at 40 of 1242 volume nodes and 20 of 741 wall nodes. The warning
  fires on tiny and on wing-draft (V-3).
- A box corner's dual area vector is a quarter of each adjacent face's: Σ|A_i| over the box is 14, not its area 22,
  so a nodal friction integral (SU2's and this one) undercounts shear at sharp corners on coarse walls.
- VTK 9.7's XML reader reports parse errors on its internal parser object (caught only through
  `SetParserErrorObserver`) and pipeline failures on the executive.
- VTK's `vtkStreamTracer` puts `SeedIds` (and `ReasonForTermination`) in cell data and makes a line only from two
  points or more (observed); for "both" it traces every seed forward, then every seed backward (read in
  `vtkStreamTracer.cxx`, not asserted by a test).
- Timings (Release build, this Mac, one run of `test_timings.cpp`; wall clock):

  | Run | open | slice | isosurface | 40 seeds | 100 probes |
  |---|---|---|---|---|---|
  | su2-tiny, 1242 nodes, 4267 cells | 0.014 s | 0.003 s (700 tri) | 0.002 s (1801 tri) | 0.009 s (1676 vertices) | 0.003 s |
  | generated unit cube, 175616 nodes, 998250 tets | 0.38 s | 0.006 s (24200 tri) | 0.005 s (24200 tri) | 0.11 s (2540 vertices) | 0.10 s |

  The open includes reading, the field table with vorticity and Q, and both locators. The 1M-tet file had just
  been written to the internal disk (0.04 s to generate and write; removed afterwards), so its open is a
  warm-cache read, not a cold read from the T7.

## Files

- `Source/Core/src/results/`: `results_data.hpp/.cpp`, `fields.hpp/.cpp`, `surface_topology.hpp/.cpp`,
  `force_integration.hpp/.cpp`, `results_info.hpp/.cpp`, `volume_extracts.hpp/.cpp`, `streamlines.hpp/.cpp`,
  `vtk_messages.hpp` (internal: the VTK error observer)
- `Source/Core/src/api/api_results.cpp`; `Source/Core/include/aerocore.h` (streamline documentation);
  `Source/Core/src/common/json_util.cpp` (deviation 12)
- `Source/Core/tests/results/`: `results_test_support.hpp`, `test_open.cpp`, `test_fields.cpp`,
  `test_surface.cpp`, `test_forces.cpp`, `test_api.cpp` (includes the glue source; no CMake change),
  `test_extracts.cpp`, `test_streamlines.cpp`, `test_timings.cpp` (skipped unless `--no-skip`)
- `Source/Core/tests/data/results/tiny/` (su2-tiny's two VTU files, copied with `cp`); `wing-draft/` unchanged
  (md5 `3fae126050c8d96f3cae2ec33eb628fa` verified after the work)

## Next

- The hosts: the CLI (`aerotrace results …`) and the Swift layer can now call every `aero_results_*` function.
- Deviation 11 is the user's call (accept, or a closing sub-step to the boundary).
- Before trusting results on SU2 boundary-layer meshes: run the probe and the tracer on prism cells, and read a
  viscous run (every viscous conversion row is still checked on generated grids only).
