# Core module `results` — report (stage A)

_Session 11, 2026-11-17. Implemented directly by the lead session (Opus 5.5), advisor consulted before
coding. Specification: `RESULTS` + `PRE` in `Scripts/workflows/core-modules.workflow.js`. Stage B
(gradients, slice, streamlines, isosurface, probe, timings) continues from this report._

## Status

Stage A is complete: items 1, 2 (without vorticity and Q-criterion), 3, 4, 9 and 10, and every test tagged [A].

```
Scripts/build-core.sh --target test_results   ->  100% tests passed out of 1
doctest (direct run):  test cases: 34 | 34 passed | assertions: 25826 | 25826 passed;  stderr: 0 lines
Scripts/build-core.sh                         ->  100% tests passed out of 10 (only the known duplicate-library linker warning)
```

Through the installed `libAeroCore.dylib` (`ctypes`, `/usr/bin/python3`): wing-draft opens (surface only), the info
lists `totalPressureAboveFreeStream` and `inviscid`, the integration gives CL 0.297477, CD −0.013366,
CMy −0.021295 (SU2's own values), and `aero_results_slice` returns 6 with "Slicing the volume solution is not
implemented yet."

| Item | State |
|---|---|
| 1 Opening (`results_data.*`) | tested |
| 2 Fields (`fields.*`), solver and derived fields without vorticity/Q | tested (conversion rows tested on generated grids; see "not checked") |
| 2 [B] own vorticity and Q-criterion (`vtkGradientFilter`) | not started |
| 3 `aero_results_info_json` (`results_info.*`) | tested |
| 4 Orientation and `aero_results_surface` (`surface_topology.*`, `results_info.*`) | tested |
| 5 slice, 6 streamlines, 7 isosurface, 8 probe | not started (glue returns `AERO_ERR_UNSUPPORTED`, tested) |
| 9 `aero_results_integrate_forces_json` (`force_integration.*`) | tested |
| 10 C glue (`src/api/api_results.cpp`) | tested (compiled into `test_results` by `tests/results/test_api.cpp`; single-object target and dylib link clean) |
| 11 tests [A] | all written and passing; [B] not started |
| 12 timings | not started (open of tiny, both files with fields and wall topology: 0.005–0.007 s) |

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
10. The `su2:*` definitions are sentences: "Written by SU2 as Name, non-dimensional, not converted (unknown to
   AeroCore)." (capital, final period); components add "(component x)".
9. Definitions state the free-stream factor used (e.g. "times rho_inf V_inf^2 = 1102.5 Pa"); numbers are written
   with `format_significant` (6 significant digits, locale independent), added to `fields.hpp`.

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
normal test checks the sign at one vertex per wall.

## Facts observed (keep)

- tiny: Cp + |V/V_inf|² reaches 1.515; above 1.02 at 40 of 1242 volume nodes and 20 of 741 wall nodes. The warning
  fires on tiny and on wing-draft (V-3).
- A box corner's dual area vector is a quarter of each adjacent face's: Σ|A_i| over the box is 14, not its area 22,
  so a nodal friction integral (SU2's and this one) undercounts shear at sharp corners on coarse walls.
- VTK 9.7's XML reader reports parse errors on its internal parser object (caught only through
  `SetParserErrorObserver`) and pipeline failures on the executive.

## Files

- `Source/Core/src/results/`: `results_data.hpp/.cpp`, `fields.hpp/.cpp`, `surface_topology.hpp/.cpp`,
  `force_integration.hpp/.cpp`, `results_info.hpp/.cpp`
- `Source/Core/src/api/api_results.cpp`
- `Source/Core/tests/results/`: `results_test_support.hpp`, `test_open.cpp`, `test_fields.cpp`,
  `test_surface.cpp`, `test_forces.cpp`, `test_api.cpp` (includes the glue source; no CMake change)
- `Source/Core/tests/data/results/tiny/` (su2-tiny's two VTU files, copied with `cp`); `wing-draft/` unchanged
  (md5 `3fae126050c8d96f3cae2ec33eb628fa` verified after the work)

## For stage B

- `struct aero_results` holds only `ResultsData`; add the volume's cell locator (`BuildCellLocator` at open) and the
  point locator there or in `ResultsData`.
- The volume already has `aero:velocity`; field arrays are named by field id, so filters can pick inputs with
  `SetInputArrayToProcess` and carry every field. The core's vorticity/Q fields go between `temperature` and
  `skinFrictionMagnitude` in the table order (`add_known_fields` in `fields.cpp`).
- `tests/results/results_test_support.hpp` already has `tet_box(n, lo, hi)` (Freudenthal tetrahedra),
  `set_point_array`, `set_su2_arrays`, `write_grid` (SU2's format) and `generated_case()` (density 2, speed 3).
