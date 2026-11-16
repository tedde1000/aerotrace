# Core module report: `geometry`

Session 9 (2026-11-16), implemented directly by the session (Opus 5.5) from the `GEOMETRY` specification in
`Scripts/workflows/core-modules.workflow.js`. Not reviewed by agents.

## Result

| | |
|---|---|
| Status | done, not reviewed; commits `839ca0f`, `b1bc7e3`, then the D-016 changes (below) |
| Sources | `Source/Core/src/geometry/` (`trimesh_load`, `weld`, `trimesh_validate`, `surface_topology`, `trimesh_render`, `trimesh_placement`, `surface_patches`, `surface_export`), `src/api/api_geometry.cpp` |
| Tests | `tests/geometry/`: 37 cases, 872 assertions. All shapes generated in code (cube, UV sphere, NACA 0012 wing ported from `Validation/tools/make_wing_stl.py`); every format written to the test folder and read back |
| Verified | `Scripts/build-core.sh --tree geometry --target test_geometry` / `src/api/api_geometry.cpp.o`, and the full build: 100 % of 9 suites, no compiler warnings (the known `ignoring duplicate libraries` linker warning remains, now also naming `libaero_domain.a`) |
| C glue | linked; the domain and meshing glue is linked too (39 exported symbols, module list `common, physics, model, render, geometry, domain, meshing, volmesh, solver`). Run once through `ctypes` (below) |

## What it does

- `load_trimesh`: reader by lower-case extension (STL, OBJ, PLY: `vtkSTLReader` with merging off, because its
  default merging drops degenerate triangles (tested), `vtkOBJReader`,
  `vtkPLYReader`; glTF/GLB: `vtkGLTFReader`, every leaf of the default scene with node transforms applied),
  `vtkTriangleFilter`, VTK errors captured by an observer (not printed) and returned as `AERO_ERR_FORMAT`. Welding
  (`weld.hpp`): identical positions always merge (-0 = +0); otherwise a vertex merges with the nearest earlier kept
  vertex within the tolerance (option, or 1e-9 x box diagonal); kept vertices never move; unused points are dropped.
- `validate_trimesh`: the specified definitions on a sorted half-edge table; issues `open_edges`, `non_manifold_edges`,
  `inconsistent_orientation` (errors), `degenerate_triangles`, `duplicate_triangles`, `inward_orientation` (warnings),
  `multiple_components`, `self_intersections_not_checked` (info); JSON with `"selfIntersections": null`.
- `surface_render_mesh` (corners grouped across edges not sharper than the crease angle, area-weighted normals),
  `defect_edges_render_mesh` (`defectKind` 1/2/3; empty mesh with an empty field when there are no defects).
- `placed_bounds`; `projected_area` (D-016): 4096 row lines across the shorter side of the silhouette box; on each
  line the exact union of the projected triangles' intervals; area = strip height x total length.
- `export_surface_stl`: refuses unmeshable surfaces (`AERO_ERR_GEOMETRY` naming the defect counts) before writing;
  placement, degenerate/duplicate triangles dropped, reversed when the placed volume is negative; binary single solid,
  or ASCII `solid patch_N` per feature patch; without patches one ASCII solid `surface` (D-016: no binary STL, full
  precision always) (`surface_patches.hpp`: sharp edges, flood fill, covariance split of
  wrapped or closed regions, up to three rounds, ordered by decreasing area).

## Run through the C API (outside the tests; `ctypes` under `/usr/bin/python3`, default case)

| File (`Validation/runs/gmsh-dev/`) | Vertices | Triangles | Meshable | Volume | Area | Export |
|---|---|---|---|---|---|---|
| `wing.stl` (tracer wing, 1 solid) | 6,560 | 13,116 | yes, outward | 0.326740 | 8.32128 | ok, **4 patches, 0 unresolved** |
| `wing_split.stl` (4 solids) | 6,560 | 13,116 | yes, outward | 0.326740 | 8.32128 | ok |
| `wing_leaky.stl` | 6,560 | 13,113 | no: 5 open edges | | | refused with the defect count |
| `wing4412_bin.stl` (binary) | 6,560 | 13,116 | yes, outward | 0.327877 | 8.35581 | ok |

Tracer wing, default case: placed bounds [0, 1] x [-2, 2] x [-0.059989, 0.059989]; planform area 4.0 (exact);
frontal area 0.479913 = 4 x 0.119978 (with the first, grid-based version 0.476563, -0.70 %; replaced, D-016); estimate
76,706 cells. `aero_meshing_prepare` wrote `surface.stl`, `domain.geo`, `mesh-inputs.json`; Gmsh (job arguments,
wrapper) exited 0 in 1.8 s; the volmesh report: **acceptable**, 91,622 cells (the estimate is 0.84 of it), wall
volume -0.39 % against the STL, 4 cells below quality 0.1. The trailing edge survived re-meshing: 101 wall nodes lie
exactly on x = 1, z = 0 from y = -2 to 2, and no other wall node has x > 0.999. So the core's own patches (found from
the single-solid `wing.stl`) do what the hand-split `wing_split.stl` did in session 8.

## Deviations from the specification

1. **Interface addition (shared file `trimesh.hpp`)**: `TriMesh::weldTolerance` and `mergedWithinTolerance`, shown in
   the info JSON as `"weld":{"tolerance","mergedWithinTolerance"}`. Welding moves vertices; the honesty rule requires
   that to be visible, and `TriMesh` had no field for it. Documented in `aerocore.h`.
2. **Empty surfaces**: `watertight` requires at least one kept triangle (the literal definition calls a surface of only
   degenerate triangles watertight), with an extra error issue `no_valid_triangles`.
3. **Counting rules made explicit**: duplicates are triangles with the same vertex set in any order (a reversed copy
   counts); degenerate triangles are classified first and duplicates only among the rest, so `removedTriangles` =
   degenerate + duplicate. Area, volume and components (also in the info JSON) use the kept triangles.
4. **Silhouette areas, export format, reader warnings: changed by D-016** after the user's answers. Row lines with
   exact interval unions instead of the 2048-cell grid (error now only from the row sampling: below 0.05 % for a
   wing's frontal area, tested); no binary STL, the single-solid export is full-precision ASCII; VTK reader
   warnings are listed as info issues `reader_warning` and in the info JSON.
5. **Patch split details**: the covariance is the mean-subtracted, area-weighted covariance of the unit normals (for a
   closed region identical to the uncentred second moment); n . a <= 0 goes to the second half; after a split each
   half is re-filled across non-sharp edges only, as in step (b). Patch names are 1-based (`patch_1` the largest).
6. **Additions**: feature angle outside (0, 180) degrees is `AERO_ERR_INVALID_ARGUMENT`; non-finite coordinates are
   `AERO_ERR_FORMAT`; a folder or an unopenable file is `AERO_ERR_IO`; `unresolvedSharpEdges` is 0 for the binary
   export (no patches computed); render and defect meshes use only the kept triangles.

## Questions for the lead

All questions were answered by the user: D-016 (silhouettes, export format, reader warnings) and, for glTF files
whose texture image is missing, "load them": the glTF reader is a subclass that never reads texture images (the core
uses geometry only); a file that references images gets the reader warning "N texture image(s) was/were not read"
(tested with a missing `missing.png`).

## Not done or not tested

- No ordinary input made VTK warn (OBJ with unknown lines and a missing material file, glTF with
  an unknown extension), so the warning path is tested with warnings set directly, not through VTK.
- No review agents. Self-intersections are not detected (as specified; the report says so).
- glTF: only the default scene; skins, morph targets, sparse accessors, multiple scenes and textures untested.
- The C glue ran only in the `ctypes` run above; its error paths (null pointers, bad options JSON) are untested.
- Patches are tested on the cube, a UV sphere and the NACA 0012 wing only. Higher-genus shapes (a torus) can give
  annular patches that Gmsh may fail to parametrise.
- Load and validation time on large models (100k+ triangles) not measured.
