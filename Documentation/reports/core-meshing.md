# Core module report: `domain` and `meshing`

Session 8 (2026-11-12), implemented directly by the session (Opus 5.5, advisor Fable 5.2) from the
`MESHING` specification in `Scripts/workflows/core-modules.workflow.js`. Not reviewed by agents.

## Result

| | |
|---|---|
| Status | done, not reviewed; commits `b6ac731` (domain, CMake), `e405162` (meshing), plus this report's commit |
| Sources | `Source/Core/src/domain/`, `src/meshing/` (`mesh_plan`, `gmsh_script`, `gmsh_output`, `mesh_job`, `mesh_names`), `src/api/api_domain.cpp`, `src/api/api_meshing.cpp` |
| Tests | `tests/domain/`: 10 cases, 181 assertions. `tests/meshing/`: 36 cases, 1,879 assertions, on three real Gmsh logs (`tests/data/su2-tiny/gmsh.log`, `tests/data/meshing/`) |
| Verified | `Scripts/build-core.sh --tree meshing --target test_domain` / `test_meshing` / `src/api/api_domain.cpp.o` / `src/api/api_meshing.cpp.o`, and the full build: 100 % of 8 suites, no compiler warnings (the known `ignoring duplicate libraries` linker warning remains) |
| C glue | **compiled, not linked**: it calls the geometry module, which does not exist yet (see deviation 2). Unexecuted until then |
| Manual Gmsh run | the generated script meshed the tracer wing through `MeshingTools/gmsh-run.py`; volmesh judged the result acceptable (below) |

## What it does

- `compute_domain`: box = body bounds + distances x D (largest extent); reference values (auto: x extent,
  planform or frontal area, quarter-length moment origin; manual: the case's); blockage. `domain_to_json`,
  `domain_box_render_mesh` (12 edges, 8 vertices, 24 indices).
- `plan_mesh`: the specified size rules; `plan_to_json` adds `unusedSettings` (`case.mesh.minSize`,
  `case.mesh.curvatureElements`: the recipe has neither a minimum size nor curvature sizing).
- `gmsh_script`: `Validation/tracer/wing_domain.geo` with every number inline (`format_number`, locale
  independent, -0 written as 0), `General.AbortOnError = 3` first, `Merge "surface.stl"`, CreateTopology +
  CreateGeometry (remesh) or the kept triangles, box, volume, groups `wall` / `farfield` / `fluid`, fields,
  `Mesh 3`, `Save "mesh.su2"`.
- `mesh_estimate`, `parse_gmsh_output` (events; same line rules as the volmesh report), `require_meshable`,
  `mesh_job_spec`, `prepare_mesh_directory`, `write_mesh_inputs`: everything `aero_meshing_prepare` does except
  the two geometry calls, so it is tested without the geometry module.

## Manual Gmsh run (outside the tests; evidence in `Validation/runs/meshing-check/`, git-ignored)

The module spec forbids running Gmsh, which the advisor read as a rule for module agents and tests; a
script typo would be invisible to substring tests. A throwaway driver wrote the job for the tracer wing
like for like with the recipe (sizes 0.03 / 2.0 / 0.12, box 2.5 / 5 / 2.5 / 2.5 spans, wake length 7,
growth rate for DistMax 6.0); Gmsh 4.15.2 ran with the job spec's arguments.

| `remeshSurface` | Exit | Tetrahedra | Wall faces | 3D time | Wall volume vs STL | volmesh verdict |
|---|---|---|---|---|---|---|
| true (`wing_split.stl`, 4 patches) | 0 | 189,345 | 22,062 | 0.56 s | -0.22 % | acceptable (4 cells below 0.1) |
| false (`wing.stl`, 1 solid) | 0 | 171,938 | 13,116 = STL facets | 12.2 s | 0.000002 % | **poor**: 2,868 cells (1.67 %) below 0.1, worst 0.00027 |

The recipe's own run gave 195,436 tetrahedra; the 3 % difference fits the wake box being 7 % smaller in
volume (deviation 3). The estimate for these sizes is 188,403 cells (0.995 of this run). `parse_gmsh_output`
gave the six progress events and nothing else for both logs.

## Deviations from the specification

1. **Estimate without the wake term.** gmsh.md 3.3's "8-9 tets per wall triangle" is total tetrahedra over
   wall triangles, measured with the recipe's wake box, so adding the wake box volume / regular tetrahedron
   counts the wake twice: like for like, 1.8-2.3x the measured counts on six of seven sweep rows (only the
   lc_far 1 row within 1.5). Rows 2 and 3 confirm it: same wake, wall triangles x1.44 but tetrahedra only
   x1.22. Without the term, all seven rows are 0.84-1.13x (each pinned in `test_plan.cpp`). Consequence: the
   estimate ignores the wake settings and the domain distances; it is calibrated at the recipe's box
   (10 / 20 / 10 / 10 chords), wake and DistMax 6.0. Stated in `aerocore.h`.
2. **CMake (shared file).** The glue calls geometry functions that have no implementation, so adding the
   domain module would have broken the dylib link. `AERO_API_NEEDS_<module>` (domain, meshing: geometry):
   glue whose needs are not built is compiled in the OBJECT library `aero_api_pending` (same flags, so
   `--target src/api/api_<m>.cpp.o` works and every full build compiles it) but not linked, and the module
   is left out of `aero_build_info_json`'s module list (checked: `common, physics, model, render, volmesh,
   solver`; 26 exported symbols, unchanged). Both flip by themselves when `src/geometry/*.cpp` exists.
3. **Recipe differences** (documented in the tests): wake z = body z range +-0.5 L (+-0.56 for the wing; the
   recipe's +-0.6 is measured from the chord line); box z from the body surface (+-10.06 vs +-10);
   DistMax follows the growth rate (default 1.30 gives 6.59 L, the recipe's 6.0 is rate 1.3294); the
   default wake length is 2 (recipe 7); the default distances 5 / 10 / 5 / 5 x D give the wing a box 7x the
   recipe's volume.
4. **`General.AbortOnError = 3`**, the value the wrapper uses and the only one with run evidence (4 would
   exit inside the wrapper's Python, skipping `gmsh.finalize()`, which flushes the log). Expected but not
   tested: the script's value overrides the wrapper's command line, so `AEROTRACE_GMSH_KEEPGOING=1` no longer
   keeps AeroCore's scripts going. Unverified: the plain `gmsh` app with 3 (uncaught exception). Hosts must
   treat `error` events as failure, not only the exit code.
5. **`remeshSurface = false`**: run once by hand (table above). It meshes and keeps the exported triangles
   exactly, but near-wall cells inherit their shape; poor on the tracer STL. The script comment says so.
6. **Additions**: `prepare_mesh_directory` removes an earlier run's `mesh.su2` / `gmsh.log` (so a failed
   rerun cannot leave an old mesh that volmesh would judge as new) and refuses, with `AERO_ERR_IO` and before
   changing anything, when such files exist without `mesh-inputs.json` (as the solver refuses foreign
   meshes); `mesh-inputs.json` gains `previousOutputsRemoved`. The job spec is built before anything is
   written. NULL `case_json` is `AERO_ERR_INVALID_ARGUMENT` in the four geometry-based functions (as in the
   solver glue). Extra errors: non-finite or inverted bounds, auto reference without x extent or area, a box
   that overflows (`AERO_ERR_GEOMETRY`); unusable sizes (`AERO_ERR_INVALID_CASE`); absurd estimates
   (`AERO_ERR_UNSUPPORTED`).
7. **Log events**: progress fractions read as "the end of a stage is the start of the next" (1D 0.1 to 0.3,
   2D to 0.6, 3D to 0.9); `Model has 0 ... and 0 ...` is an `info` event (the contract lists `info`); lines
   are trimmed and "Model has" is found anywhere, exactly as the volmesh report does; messages have invalid
   UTF-8 and control characters replaced and are cut to 2,000 bytes on a character boundary.
8. Script variable `body[]` instead of the recipe's `wing[]` (checked in the manual run).

## Marker names

The 3D script writes `wall` and `farfield`, which volmesh requires. The 2D recipe's `airfoil` stays a
question for when a 2D path exists (volmesh report).

## Questions for the lead

_Answered by the user on 2026-12-15: `DECISIONS.md` D-037 (`housekeeping-p16.md` section 5)._

- **Estimate model**: accept the calibrated-at-the-recipe estimate? A model that follows the wake and the
  box needs a short Gmsh sweep varying wake length, wake size and distances (about 5 s per run).
- **Domain scale**: distances are multiples of the largest extent, the span for a wing, so the defaults give
  the tracer wing 20 chords upstream and 40 downstream (recipe: 10 / 20). Intended?
- **`AEROTRACE_GMSH_KEEPGOING`**: keep the in-script abort (the spec's intent) or make it overridable?
- **`remeshSurface = false`**: offer it only with a warning, or after the mesh report, given the result above?

## Not done or not tested

- The glue is unexecuted (not linked); the first `ctypes` run belongs to the integration task.
- The geometry-side inputs (real `placed_bounds`, projected areas, `export_surface_stl`) are untested here;
  the manual run used existing STL files and approximate areas.
- No review agents (weekly allowance above 90 %).
