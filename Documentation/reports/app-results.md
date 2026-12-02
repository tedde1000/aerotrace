# M6 — Results and analysis (PROMPT_PLAN steps P9-P11)

_Written 2026-12-02 (session 23) before any M6 code: the specification of M6 with slice 1 (P9) in detail and slices
2-3 (P10, P11) in outline. The advisor's amendments before writing are folded in (section 10). Progress: section 11._

## 1. Inputs and scope

- The prompt (P9): open a run's results and colour the wing's surface in the 3D view by any field the core offers,
  with colour maps, a legend and a range (automatic and manual). ROADMAP M6: surface and slice colouring by any
  field, colour maps, legends, ranges; streamlines; forces and coefficients with the pressure/viscous split,
  convergence plots; point probe; reopen saved results without rerunning.
- Binding: D-014 (every result carries its labels: draft mesh indicative, drag not reliable, not converged), "show only
  what the core returns" (every colour comes from a core field on SU2's output; no app-side physics), D-017 (where a
  streamline ends), D-020 (a fresh mesh's numbers vary), D-023 (the staged app reads the T7 workspace through its
  DeepGuard rule; run folders live in the project there), the P8 run folder layout (`app-solving.md` 3.3-3.5).
- Slice 1 (P9): sections 3-6. Slice 2 (P10) and slice 3 (P11): section 7.

## 2. Facts checked against the real core (session 23)

Captured with `Scripts/aerotrace.sh results info|surface` on the runs of `Scripts/cli-e2e.sh` (draft wing, inviscid,
α 5°, SU2 8.6.0) and on a copy of the pinned fixture.

1. `aero_results_info_json` on the converged run: 18,983 points, 91,343 cells, both files, `physics: inviscid`,
   `freeStream` (30 m/s, 1.225 kg/m³, 288.15 K, q 551.25 Pa, pressure scale 1102.5 Pa), `surface` (6,269 points,
   12,534 triangles, closed, one component), two issues verbatim: warning `totalPressureAboveFreeStream` ("The
   total-pressure coefficient reaches 1.333 and exceeds 1.02 at 198 of the 18983 nodes …") and info `inviscid`. 13
   fields, in this order: `pressure` [Pa], `pressureCoefficient`, `totalPressureCoefficient` (derived),
   `velocityMagnitude` (derived), `velocityX/Y/Z` [m/s], `density` [kg/m^3] (on both grids); `vorticityMagnitude`,
   `vorticityX/Y/Z` [1/s], `qCriterion` [1/s^2] (volume only, derived). Each has `label`, `unit`, `kind`, `group`,
   `range`, `onVolume`, `onSurface`, `source` and a `definition` sentence (Cp: "SU2's Pressure_Coefficient: (p - p_inf)
   / q_inf, with the free-stream dynamic pressure q_inf = 0.5 rho_inf V_inf^2 = 551.25 Pa.").
2. **The info's `range` covers both grids; the surface's own differs.** `velocityMagnitude`: info 0.5697-34.08 m/s,
   surface render mesh 0.5697-30.19 m/s. Cp is the same in both (−2.0132 to 1.1418). The automatic range of a surface
   colouring is therefore the **surface render mesh's** `aero_field_view.minimum/maximum`, never the info's range.
3. `aero_results_surface`: triangles; positions in **wind axes, metres** (bounds x 0…1, y −2…2, z ±0.06: the placed
   wing, like the domain box and the kept mesh's wall), so it is drawn without a placement matrix; unit normals from
   the core's node area vectors (zero for a wall point in no cell, `core-results.md` "Review"); outward winding for
   closed components; one field per `onSurface` field, in the info's order, under its id; `minimum`/`maximum` over
   finite values, **0 and 0 when a field has no finite value** (the info then says `"range": null`)
   (`render/render_mesh.cpp`).
4. `density` of an incompressible run is 1.225 to 1.225: a zero-width range.
5. The pinned fixture `Source/Core/tests/data/results/wing-draft/` (md5 of its VTU `3fae126050c8d96f3cae2ec33eb628fa`,
   checked unchanged) is real SU2 8.6.0 output of the draft wing, surface only (`files.volume: false`): 6,257 points,
   12,510 triangles, 8 fields (the 8 surface fields above), Cp −2.08534 to 1.06528, preset `draft`, physics `inviscid`.
   It opens in place; the self-test copies it first.
6. **Which iteration the files hold** (`core-results.md`: nothing in them says so). SU2 writes them every
   `OUTPUT_WRT_FREQ` iterations and once more when it stops. Checked on four CLI runs (`OUTPUT_WRT_FREQ= 250`): the three
   converged ones (37 iterations) and the one stopped by SIGTERM after 5 each have exactly one "File Writing Summary"
   in `solver.log`, after "All convergence criteria satisfied." or after "Interrupt signal (15) received, saving files
   and exiting.", then "Exit Success"; the result files and `history.csv` were last modified in the same second. So **a run that
   ended with exit code 0 and no signal** (finished, or cancelled with SU2 answering SIGTERM; `run.json`'s `exit`)
   holds the files of its last iteration. A run killed after the grace, failed or interrupted may hold an earlier
   iteration's files, or none (the core's open then fails with its own message).
7. P8 fact 5 holds: a run folder without `mesh.su2` opens.

## 3. Slice 1 (P9): surface colouring

### 3.1 The Results section

The sidebar's Results section (today a plain run list, `RunsView(title: "Results")`) becomes, top to bottom:
1. **Run**: a picker over the open project's runs, every case's, newest first: "<case>: <date>, <outcome>, <the core's
   state>". Only folders with a readable `run.json` (runs of this app) can be opened; others are listed under the
   picker as "not a run of this app" by name. Default: the newest run of the project. "Show in Finder".
2. **What the result can be trusted for**, always visible, never in a disclosure: the run's `RunLabels` lines verbatim
   (outcome, the core's status message, draft mesh, drag), the provenance line (3.2, step 3), the core's results
   issues verbatim (the info's `issues`, with their severity), and one line of the core's free stream
   ("Free stream (the core): 30 m/s, 1.225 kg/m^3, 288.15 K, q 551.25 Pa; inviscid").
3. **Field**: a picker over the core's surface fields (info order, grouped by the core's `group`), each "label
   [unit]" ("1" shown as "no unit"); under it the core's `definition` verbatim and its source ("written by SU2" or
   "computed by the core from SU2's values"). Default: `pressureCoefficient` when present, else the first; the choice
   is kept when another run has the same field.
4. **Colour map**: Cool to warm (default), Viridis, Grey (3.4). One choice for the view.
5. **Range**: Automatic (default) or Manual, per field id, kept while the app runs (so two runs compare on one manual
   range). Automatic shows "the surface's minimum and maximum: −2.08534 to 1.06528" (6 significant digits). Manual:
   two number fields, From and To, read with `NumberEntry` on Return or focus loss; both finite and From < To, or a
   line under the fields says why ("From must be below To.") and the previous range stays. A button "±
   largest" fills Manual with −m…m, m = max(|minimum|, |maximum|) of the automatic range (advisor: no third mode).
6. **Shading**: a toggle, off by default (advisor: lighting changes lightness, which is what Viridis and Grey encode),
   labelled "Shading (changes the colours' lightness)".
7. The view's buttons (Fit, Front, Side, Top, Isometric), the 3D view, and **the legend beside it** on the right
   (SwiftUI, not an overlay on the Metal view: advisor).

No runs: "No runs yet: run a case in the Simulation section." While opening: a progress line. Open failed: the core's
message in red (the labels stay above it). The Analysis section stays the plain run list until P11.

### 3.2 Opening a run

1. On selection (case ID and run ID) the app model opens the run folder off the main actor through
   `CoreAccess.resultsSurface(runDirectory:)`: `aero_results_open`, `aero_results_info_json`, `aero_results_surface`
   copied out (positions, normals, indices, bounds; every field's values with the core's `minimum` and `maximum`), the
   surface's render mesh kept by a `CoreSurface` for ray casts (the self-test's oracle now, the value pick in P10),
   and the results handle **released at once** (P10 keeps one open; section 7). The copies are checked as
   `CoreBridge.copy` checks a render mesh, and every field must hold one value per vertex.
2. The verdict: `status.json` of the run folder (P8). When it is missing or unreadable, the core's
   `aero_solver_status_json` on the run's `case.snapshot.json`, once at open, and the label lines are built again
   through `RunLabels.make` with that status (one path for the convergence line, advisor). When there is no status at
   all, `RunLabels.make` itself adds the warning "The core gave no verdict on this run: treat its results as not
   converged." (so the Runs list says it too). Colours are never shown without a convergence line.
3. The provenance line (fact 6): exit code 0 and no signal → "SU2 wrote these fields when it stopped, after N
   iterations (the core's count)."; otherwise → "These are the last result files SU2 wrote; they may be from an
   earlier iteration than its last."
4. Stale loads are dropped (a token, as `loadViewMeshes`); a run already shown is not opened again; the selection is
   cleared when its case or run leaves the project (refresh) and when the project closes. A run is opened only by the
   Results view or an explicit call, never by `refreshProjectContent` (advisor: every finished run would otherwise
   read its volume in the background).
5. Cost: `aero_results_open` reads the volume as well and computes vorticity and Q (`core-results.md`: 0.014 s for
   tiny, 0.38 s for a million tetrahedra, warm cache); the wing's open is measured by the self-test. Copying every
   surface field is a few hundred kilobytes for the wing (6,269 vertices × 8 fields × 4 bytes).

### 3.3 The colouring (display only)

- The value at a vertex is the core's. Inside a triangle the value is interpolated linearly (barycentric,
  perspective-correct, as the core's ray cast reports weights) and **mapped per fragment** (scalars interpolated before
  mapping: between two vertices the colours are the map's, not a blend of two colours).
- t = clamp((v − lo) / (hi − lo), 0, 1); the colour is the map's table at t, linear between its 256 entries. With a
  manual range, values below and above take the end colours, and the legend counts the vertices outside.
- **The GPU never divides** (the advisor's point on Float precision, resolved in step (b)): the app computes each
  vertex's map coordinate t = (v − lo) / (hi − lo) in Double, unclamped, and sends t as Float; the fragment
  interpolates t and clamps it. A manual range finer than Float spacing (101325 to 101325.001 Pa) is therefore a valid
  range; the core's Float values then fall on its ends or outside, which is what they hold.
- **Zero-width range** (hi ≤ lo, only automatic: density 1.225 to 1.225, or a field without finite values): t = 0.5
  for every vertex with a value, the table's middle colour, no division; the legend shows one swatch, "constant
  1.225 kg/m^3".
- **No value** (NaN or ±∞ at a vertex): the app sends 0 with a flag 0 for that vertex; a fragment whose interpolated
  flag is below 0.999 (just under 1, so rounding never marks a valid triangle) takes the no-value colour (magenta, in no
  map), so a triangle touching such a vertex is drawn as "no value"; the legend shows "No value: N vertices" in magenta
  when N > 0. A field with no finite value at all: the whole surface magenta, the legend "No finite values" (the core's
  0 and 0 are never used as a range).
- Counting finite values and vertices outside a range is display bookkeeping on the core's arrays; nothing is
  smoothed, averaged or derived.

### 3.4 Colour maps (one table function for the shader and the legend)

`ColorMap.color(at: t)` gives sRGB components 0…1; `table(256)` feeds both the GPU buffer and the legend's image, so
the legend shows exactly the surface's colours (advisor).
- **Cool to warm** (default): Moreland's diverging map ("Diverging Color Maps for Scientific Visualization", 2009),
  computed by the app from the paper's algorithm (interpolation in Msh between sRGB (59, 76, 192) and (180, 4, 38)
  through a white midpoint of M = 88, with the paper's hue adjustment); its middle is the grey 0.865. ParaView's
  default.
- **Viridis**: the matplotlib map (CC0), here as R's `viridis(10)` control points **written from memory** (#440154,
  #482878, #3E4A89, #31688E, #26828E, #1F9E89, #35B779, #6DCD59, #B4DE2C, #FDE725), linear in sRGB between them.
- **Grey**: sRGB 0 to 1.
- **Rainbow (Turbo)** (the user's answer to section 9, 2026-12-02; D-028): Google's Turbo (Mikhailov 2019,
  Apache-2.0) by its published polynomial approximation (Ruofei Du), coefficients written from memory and clamped to
  0…1; bright in the middle and dark at both ends, so it is offered, never the default. Its test checks the shape: dark
  ends, a bright middle, blue then green then red as the largest channel.
- Tests (advisor): CIELAB lightness strictly increasing over the 256 entries for Viridis and Grey; for Cool to warm
  rising to the middle and falling after, endpoints equal to the paper's colours within 1/255, middle 0.865 ± 0.005.
- A rainbow map shows bands that are not in the data; Turbo is offered at the user's request, not as the default.

### 3.5 The legend (beside the view)

A vertical bar drawn from the 256 table entries as an image (nearest-neighbour, sRGB); above it the field's label and
unit; five labels from lo to hi in equal steps (4 significant digits; the exact range is in the Range row); the range
mode ("Automatic: the surface's minimum and maximum" or "Manual"); with a manual range "N vertices below, M above
(drawn in the end colours)"; the no-value swatch with its count; for a zero-width range one swatch and the value.

### 3.6 Rendering

- A field pipeline (`field_vertex`, `field_fragment`) beside the surface and line pipelines, compiled from source like
  them: per-vertex position, normal, value and flag; uniforms lo, hi, zero width, shading on/off, the no-value colour;
  the table as a 256-entry `float4` buffer made once per map. Unlit: the table colour exactly. Shaded: the table colour
  × (0.45 + 0.55 |n·l|) with the view's head light, two-sided (zero normals take the light's direction, as now).
- The results surface's buffers (positions, normals, indices; values and flags of the shown field) belong to the
  Results view's controller and are **passed into `ViewportRenderer.draw`** as the domain box and the mesh wall are
  (advisor): the shared renderer's model buffers (`meshes`) are neither drawn nor changed in the Results view, and the
  window and the offscreen render use that one path.
- Placement: identity (fact 3). The camera frames the surface's bounds; Fit, the standard views, the triad and the
  mouse controls as in the Geometry view.
- **The Metal layer's colour space is set to sRGB** (`MTKView.colorspace`), so the window's colours equal the legend's
  and the PNG's on a wide-gamut display (advisor); this applies to the Geometry and Simulation views too.

## 4. Package and app split

- AeroModel (tested): `ResultsInfo` (the info JSON: counts, files, physics, free stream, surface summary, issues,
  fields with every key, `range` nil for null); `ColorMap` (the three maps, `color(at:)`, `table(_:)`, Moreland's
  Msh interpolation); `ColorRange` (automatic from the core's minimum and maximum, manual validated, zero width) and
  `ScalarColoring` (the values and flags sent to the GPU, the counts, the legend's labels); `ResultsProvenance` (the
  line of 3.2 step 3).
- AeroApp: `ResultsSurface` (the info, the surface `RenderMeshData`, the fields with the core's minimum and maximum,
  the raycaster), `RunRef`, the results state (`none`, `loading`, `loaded`, `failed(message)`), `AppModel`'s selection,
  `openResults`, field, map, shading and per-field ranges; `CoreAccess.resultsSurface(runDirectory:)` and
  `.solverStatus` reuse; `SurfaceRaycaster` gains `hit(origin:direction:)` with the triangle's vertices and weights.
- App target: `CoreBridge.resultsSurface`, `CoreSurface.hit`, the field pipeline in `ViewportRenderer`, the Results
  view's controller and `ResultsView` with the legend, `ResultsCheck` (self-test).

## 5. Tests and checks

Package:
- `ResultsInfo` parses the real info JSON of fact 1 (13 fields, 8 on the surface, 2 issues) and the fixture's; a field
  with `"range": null` parses.
- `ColorMap`: the lightness tests of 3.4; every entry within 0…1; `table(256)` equals `color(at:)` at its entries.
- `ColorRange` and `ScalarColoring`: automatic = the given minimum and maximum; manual refused when not finite or
  From ≥ To, the previous range kept; 101325 to 101325.001 is a range (t in Double); zero width gives t = 0.5 and one
  legend value; NaN and ±∞ give flag 0, value 0 and are counted; counts below and above a manual range; five legend
  labels with the exact ends.
- `ResultsProvenance`: exit 0 unsignalled (finished, cancelled) versus killed, failed, interrupted, no exit.
- `RunLabels.make` without a status adds the no-verdict warning.
- App model with a fake core: a selection opens the run once; a second selection while the first loads drops the
  first; the labels, the provenance line and the core's issues reach the state; a missing `status.json` uses the
  core's status (fake), and when that fails too, the warning line; the selection clears when the run leaves the
  project; a field's manual range is kept across a field change and another run.

Self-test (staged app, headless; `build-app.sh` copies `results-*.png` to `Logs/build-app/`):
- `results.fixtureColour` (the pinned fixture copied into DIR, opened through `CoreBridge.resultsSurface`): the fields
  equal the info's `onSurface` fields in order; each field's automatic range equals the minimum and maximum of its
  finite copied values (the core's surface range, not the info's). Rendered through the window's draw path, unlit,
  Top view, 320 × 240, Cp with a **step range** (lo = m − ε, hi = m + ε, ε = 1e-6 of the range) where m is the median
  of the oracle values over the sampled visible pixels (advisor). The oracle: a grid of rays (every 4th pixel), each
  cast by the core with the triangle's vertices and weights, the value interpolated with them. A sample counts only
  when its 3×3 pixel block is uniformly classified by hue (blue end versus red end; silhouette, contour and triad
  pixels drop out; the MSAA lesson). Required: at least 300 counted samples, each class at least 20 % of them, at most
  1 % disagreeing with the oracle. Then `velocityX` the same way: it must pass its own oracle and its class image must
  differ from Cp's in at least 10 % of the shared samples (an unwired picker fails). **Exact colours** (advisor: the
  step range proves order and vertex association, not the table, its interpolation or lo/hi): Cp with the automatic
  range, unlit; at grid samples whose 3×3 pixel block is flat (every pixel within 8/255 of the centre; as built in (d),
  instead of the first draft's neighbouring oracle values, which would cost four more rays per sample), the pixel
  equals the table's colour at the oracle value's t (`ColorMap.sample`) within 4/255 per channel; at least 200 such
  samples, at most 1 % outside. The flatness rule only selects where to compare and cannot make a wrong picture pass:
  wrong colours fail the comparison, and a noisy picture leaves fewer than 200 flat samples. **Shading** (advisor, at
  the done check): the same samples rendered shaded must stay between the ambient share (0.45) of the table's colour
  and the colour itself (4/255 slack), and at least 20 % of them must be darker than unlit by more than 4/255. **No
  magenta pixel** in any fixture render (the fixture has no NaN). The loop's time is reported. PNGs
  `results-fixture-cp.png`, `results-fixture-cp-step.png`, `results-fixture-vx-step.png`,
  `results-fixture-cp-shaded.png`.
- `results.noValue` (renderer, hand-built): two triangles sharing an edge, one vertex NaN: the centre of the triangle
  touching it is magenta, the other's is not; a zero-width range draws the middle colour. PNG `results-novalue.png`.
- `results.legendImage` (added in (f)): the legend's bar image, drawn back into an sRGB bitmap, equals the GPU's table
  within 1/255 for every map, the upper end at the top.
- `results.realRun`, **its own check line** after `run.realSU2` (advisor): `RealRunCheck` runs it before its project is
  removed and returns its outcome as a value, so a colouring failure cannot turn `run.realSU2` red; a failed results
  check keeps the project as evidence. The converged run opened through the app model's Results path; Cp the default
  field; `velocityMagnitude`'s automatic range equals its copied surface values' minimum and maximum (the info's range
  reported beside it, fact 2); rendered unlit (Isometric), 5-80 % covered, nothing on the border, no magenta; the
  labels hold the core's status message and "Draft mesh". Then the cancelled run opened: its "Cancelled after N
  iterations." and the core's not-converged message reach the results state. **Fact 6 checked on the app's own runs**
  (advisor: the rule alone would check itself): wherever the provenance line claims the last iteration, that run's
  `solver.log` must hold SU2's "Exit Success", for the converged and the cancelled run. PNG `results-wing-cp.png`; the
  time to open reported.
- Not checkable headless, so not seen by any check: the window's own draw path (`updateResults`, the first draw, a
  redraw after a resize), the controls and the Manual fields' focus behaviour, the legend's layout, whether the label
  box needs scrolling to show every line, and the sRGB layer on screen, which also applies to the Geometry and
  Simulation views now.

## 6. Build steps (one commit each, `build-app.sh` green, docs at each checkpoint)

- (a) This specification and the advisor's review.
- (b) Model: `ResultsInfo`, `ColorMap`, `ColorRange`, `ScalarColoring`, `ResultsProvenance`, with tests.
- (c) Bridge and app model: `resultsSurface`, the raycaster's hit with weights, the results state, selection, settings,
  with tests.
- (d) Renderer: the field pipeline, buffers passed into `draw`, the sRGB layer; `results.fixtureColour` and
  `results.noValue`.
- (e) `results.realRun` in `RealRunCheck`.
- (f) The Results section: run picker, labels, field, map, range, shading, the view and the legend. The piece to hand
  over if the window runs short (advisor).
- (g) Documents and the advisor's check. Slice 1 is display code: no review workflow (CLAUDE.md).

## 7. Slices 2 and 3 (outline; each gets its own detailed section before its code)

**P10, slice 2: slices, streamlines, point probe.** In detail: section 12 (it replaces this outline). A results handle stays open while a run is shown (opened once,
serialised by a lock, released on another run, project close or quit; memory measured on the wing first). Slice: a
plane normal to X, Y or Z with its position on a slider within the volume's bounds (or a typed origin and normal),
`aero_results_slice`, coloured by any volume field with slice 1's colouring; the body drawn beside it in grey.
Streamlines: the core's default seeds or a seed line the user places, direction, at most a few hundred seeds,
coloured by any field along them; a line ends short of the boundary (D-017), said in the legend. Point probe: a click
on a slice or a typed point, `aero_results_probe_json` (interpolated values and the nearest node's own), inside or
outside; a click on the surface reads the value from the core's ray-cast weights. Self-test: a slice and a probe of the
real wing run against the CLI's numbers.

**P11, slice 3: forces, convergence, reopening.** The Analysis section per run: SU2's coefficients with their
pressure, friction and momentum parts (`forces.json`) beside the core's own integration
(`aero_results_integrate_forces_json` with the run's snapshot) and their difference, the forces in N, the notes and
labels; the convergence plots of a saved run from `aero_solver_history_json` (P8's charts); everything read from the
run folder, never rerun. View settings (field, map, range) are kept only while the app runs (the user, D-028).

## 8. Not in M6

Animations and unsteady results, exports (images, VTK files), comparing runs side by side, isosurfaces (the core has
them; on request), live colouring while SU2 runs (the files change under it, fact 6), view settings saved on disk
(D-028).

## 9. Questions for the user (answered 2026-12-02, D-028)

- A rainbow map (Turbo)? **Yes, available** ("Rainbow (Turbo)", not the default).
- Remember field, map and range per case on disk, or only while the app runs? **Only while the app runs** (as slice 1
  does); P11 does not save them.

## 10. Review (advisor)

Before writing, the advisor reviewed the plan and asked for, all applied: the automatic range from the surface render
mesh, not the info (fact 2), with `velocityMagnitude` asserted in the real run; zero-width and no-finite-value rules; a
pixel check that can fail (the core's ray cast with weights as the oracle, the step at the median of the visible
samples, both classes present, a grid of rays, uniform blocks by hue, a second field, a hand-built no-value mesh); the
results surface passed into `draw`, not stored in the shared renderer; only runs with `run.json`, a convergence line
always; the iteration claim checked before it was written (fact 6); the real-run colouring on its own line, and the
cancelled run's labels; one table for shader and legend, an sRGB layer, the legend beside the view, unlit by default;
no symmetric mode; colour tables from memory said and tested; this build order.

The written specification, reviewed by the advisor (session 23): it holds; six edits, all applied: (1) the no-value
flag judged just under 1, and no magenta pixel allowed in any fixture render; (2) an exact-colour check with the
automatic range (the step range alone does not test the table, its interpolation or lo/hi); (3) zero width judged
after the conversion to Float (a manual range finer than Float spacing would divide by zero on the GPU); (4) fact 6
checked on the app's own runs ("Exit Success" in `solver.log` wherever the line claims the last iteration), the line
worded with the core's count; (5) `results.realRun` returned as its own value, a failure keeping the project, and runs
opened only by the Results view; (6) the fallback verdict through `RunLabels.make`, which adds the no-verdict warning
itself. If the Msh tests are not green quickly, check the hue adjustment's sign first.

## 11. Progress

- (a) Specification `12214e3`; the advisor's review applied (session 23).
- (b) Model: `AeroModel/ResultsInfo.swift` (`ResultsInfo`, `ValueRange`), `ColorMap.swift` (Cool to warm by Moreland's
  algorithm, Viridis, Grey; one table function; `sample` is the shader's rule), `ScalarColoring.swift` (`ColorRange`,
  `ScalarColoring` with t computed in Double, `ResultsProvenance`); `RunLabels.make` adds the no-verdict warning when
  there is no status. `ResultsModelTests.swift`, 4 tests on the real info JSON of both runs (`ResultsFixtures.swift`,
  generated from the CLI's output): the Moreland map passed its acceptance tests at once (ends within 1/255, middle
  0.865, lightness up then down); Viridis and Grey strictly increasing in L*. One test fix (an exact comparison of
  Doubles). 201 package tests. Deviation from section 3.3 as first reviewed: t is computed on the CPU in Double, so the
  Float zero-width rule is not needed (3.3).
- (c) `41a96d7` Bridge and app model: `CoreBridge.resultsSurface`, `SurfaceHit` (the core's vertices and weights;
  `raycast` now derives from `hit`), `AeroApp/AppResults.swift` (`ResultsField`, `ResultsSurfaceOutput`, `RunRef`,
  `ResultsDocument.open`, `ResultsState`, `ResultsRunItem`; `AppModel.openResults`, `showResults`, `reconcileResults`
  after every refresh, field and per-field manual ranges), the state in `AppModel`. `ResultsAppTests.swift`, 3 tests
  (opened once, labels and provenance, automatic and manual ranges kept across fields and runs, the stray folder; an
  overtaken open dropped, a broken run's message, the run leaving the project, close; the core's status when
  `status.json` is missing and the no-verdict warning). One compile fix (`try` inside `&&` in `#expect`). 204 package
  tests, self-test 20/20.
- (d) Renderer: the field pipeline (`field_vertex`/`field_fragment`: t interpolated then clamped and looked up, the
  no-value flag below 0.999, shading 0.45 + 0.55 |n·l| when on), `FieldGeometry`, `FieldColors`, `FieldLayer` passed
  into `draw` with `model: false`, the colour tables cached per map; the MTKView's colour space sRGB.
  `Viewport/ResultsCheck.swift`: `results.fixtureColour` (fixture opened in 0.01 s; every field's range the wall's own;
  Cp stepped at its visible median −0.2913: 600 counted samples, **0 disagree** with the core's ray cast; velocityX at
  25.2: 617, 0 disagree; the class changes at 496 of 542 shared samples; **exact colours at 545 flat samples, none
  beyond 4/255, worst 0.78/255**; no magenta; 692 rays in 0.17 s) and `results.noValue` (magenta only on the triangle
  touching the NaN vertex; zero width draws (221, 221, 221)). Passed on the first build. `build-app.sh` copies
  `results-*.png`; looked at: `results-fixture-cp.png` shows the suction side from above, the suction peak blue along
  the leading edge (top), recovery towards the trailing edge. Self-test 22/22.
- (e) `results.realRun`: `RealRunCheck` runs it after the cancelled run and returns its outcome for its own line (a
  failure keeps the project as evidence). First result (08:00): the converged run opened through the app model in
  0.06 s, 8 wall fields, Cp shown by default; `velocityMagnitude`'s range the wall's own, **max 30.27 m/s against the
  info's 34.46** (fact 2 on the app's own run); labels with the core's verdict and "Draft mesh"; the provenance claims
  the last iteration and `solver.log` holds "Exit Success"; `results-wing-cp.png` (Isometric, unlit) 9 % covered, no
  magenta, looked at: the suction peak blue behind the leading edge, the trailing edge warm. The cancelled run: "Cancelled
  after 8 iterations.", the core's not-converged message, files of the last iteration with "Exit Success" in its log
  (SU2 answered SIGTERM). Self-test 23/23.
- (f) `1d7c848` The Results section: `UI/ResultsViews.swift` (`ResultsView`: the run picker newest first, folders
  without `run.json` named, Show in Finder; the labels, provenance, the core's issues and free stream in a scroll box,
  always visible; the Field picker grouped by the core's groups, with the definition and source; Colours; Shading;
  `RangeRow`: Automatic shows the wall's minimum and maximum, Manual reads From and To with `NumberEntry` on Return or
  focus loss, "± largest"; Fit and the views; the controller's `updateResults` feeding the field layer; `ResultsLegend`
  beside the view: the bar from `barImage` (the same table), five labels, the mode, the counts outside a manual range
  and without a value). `results.legendImage` reads the bar back for every map (within 1/255, upper end at the top).
  The Analysis section stays the run list (P11). 204 package tests, self-test 24/24 (08:03, full `build-app.sh`, no
  warnings). **Slice 1 built and tested headless; not drawn on screen yet** (the user's look, `NEXT_SESSION.md`).
- (g) The advisor's check before calling P9 done: two gaps, both closed: the shaded branch had never run (now checked
  in `results.fixtureColour`: 545 of 545 flat samples darker than unlit, none outside the ambient share of the colour;
  `results-fixture-cp-shaded.png` looked at), and section 5 described an earlier draft of the checks (corrected above).
  Self-test 24/24. **P9 done headless.**
- (h) The user's answers (2026-12-02, D-028): "Rainbow (Turbo)" added to `ColorMap` (shape test; the legend, the GPU
  table and `results.legendImage` take every map), `Documentation/THIRD_PARTY_LICENSES.md` started with the colour
  maps' sources and Turbo's Apache-2.0 notice; view settings stay in memory only.

## 12. Slice 2 (P10): slices, streamlines and the point probe

_Written 2026-12-02 (session 23, continued in the same conversation at the user's request: "Start it here. Use and
follow graphify to save usage while not cheating out on work"). The advisor reviewed the plan before writing; its
points are folded in (12.7)._

### 12.1 Facts checked against the real core (`Scripts/aerotrace.sh results …` on the converged wing run of `cli-e2e.sh`)

1. `aero_results_slice` through y = 0 (normal +Y): 2,471 vertices, 4,674 triangles, all 13 volume fields; its bounds
   span the whole volume (x −20…41 m, z ±20 m) around the 4 m wing. Through x = 1.5 m (the wake): 1,875 vertices, 3,621
   triangles. A plane that misses the volume (x = 100 m): an empty mesh (0 vertices, every field 0…0). Vertex normals
   are the unit plane normal (`core-results.md`).
2. `aero_results_streamlines` with null options (the core's default: 40 seeds on a line a quarter body length upstream,
   at mid-height, across the span widened by 10 % each side, both directions): 3,485 line vertices, 3,405 segments
   (6,810 indices), 0.10 s; 15 fields (the 13 volume fields, `integrationTime` [s] and `seedIndex`); the lines reach
   x −20 and 41 m and end short of the boundary (D-017).
3. `aero_results_probe_json` at (1.5, 0, 0): `inside: true`, 13 interpolated values, `nearestNode` {distance 0.097 m,
   index, position, values}. Inside the body (0.5, 0, 0) and beyond the domain (100, 0, 0): `inside: false`,
   `values: {}`, `interpolated: false`, the nearest node still given (0.053 m and 59 m away).
4. A surface-only run (the pinned fixture): slice, probe and streamlines fail with NOT_FOUND "The run has no volume
   solution (flow.vtu is missing in …)".
5. Memory and time: `aerotrace results info` on the wing peaks at 25.9 MB resident against 6.6 MB for `aerotrace help`,
   so an open results handle of the wing costs about 19 MB; the open took 0.06 s.

### 12.2 What slice 2 builds

1. **A results handle per shown run.** `aero_results_surface`'s open (3.2) keeps its handle when the info says the run
   has a volume: a `CoreResults` object owns it, serialises every call with a lock (one thread at a time per handle) and
   releases it when the shown run's document goes (another run, a refresh that removes it, project close, quit). A
   surface-only run keeps none, and its slice, streamline and probe controls are hidden with one line saying why
   (fact 4).
2. **One "Colour by" field for the scene.** The picker lists every field the core reports (the wall's and the volume's,
   in the info's order, grouped). Each shown object takes it when it carries it: the wall when the field is
   `onSurface`, the slice and the streamlines when it is `onVolume`. An object without it is drawn in the view's neutral
   model colour, always shaded, and named in the legend ("Wall: no Q-criterion"); it never takes the no-value (magenta)
   path, and a flat grey would read as a value of the Grey map (advisor).
   - Range: automatic is **the wall's own minimum and maximum while only the wall is shown** (slice 1 unchanged); with
     a slice or streamlines shown, the union of the core's minimum and maximum over the shown objects that carry the
     field, and the legend says so and that it moves with the slice. Manual per field as before.
   - The legend's counts (no value; below and above a manual range) cover every shown object that carries the field.
3. **Slice.** Off by default; a normal along X, Y or Z; the position on a slider over the volume's bounds along that
   axis and in a typed field (`NumberEntry`), starting at the wall's centre; the core's slice for that plane, drawn
   through the field pipeline in wind axes, coloured as 2 says. A plane that misses the volume: "The plane misses the
   flow volume." Slices are made off the main actor; a newer request drops an older result (a token); a change of field
   or range recolours without a new slice (the slice carries every volume field).
4. **Camera.** Fit frames the wall; the clip planes cover every shown object (the slice and the lines reach the
   domain's boundaries): `ViewCamera` gets a clip box beside its framing sphere (display only).
5. **Point probe.** A click (no drag) casts the camera's ray in wind axes (results need no placement, so not the Geometry
   view's `pick`, advisor) at the wall and the slice with the core's ray cast on each render mesh; the nearer hit is the
   point. Or a typed point (X, Y, Z, Probe). `aero_results_probe_json` there, shown as a table: each volume field's
   interpolated value with its unit, and the nearest node's own values with its distance. When `inside` is false: "The
   point is not in the flow volume (inside the body or beyond the domain); the nearest mesh node is d m away", and the
   node's values labelled as the node's. A click on the wall also shows the wall field's value at the hit, interpolated
   with the core's ray-cast weights (surface file values). A marker shows the point.
6. **Streamlines.** A toggle; the core's default seeds (null options; advisor: no second definition of "default" in
   Swift) with a direction (both, forward, backward) passed as `{"direction":…}`; drawn through the field pipeline as
   lines (`FieldGeometry` carries its primitive, shading off: lines have no normals), coloured as 2 says. The legend:
   "Streamlines end at their last point inside the volume, up to half a cell short of the boundary (D-017)." Optional,
   dropped first if the window runs short: a typed seed line (from, to, count) passed verbatim, the core's option errors
   shown.

### 12.3 Package and app split

- AeroModel: `ProbeResult` (the probe JSON: inside, values, interpolated, nearest node with distance, index, position,
  values), `SliceAxis` (X, Y, Z: the normal, the slider's range from the volume's bounds, the start at the wall's
  centre).
- AeroApp: `ResultsVolume` (slice, streamlines and probe on the kept handle; `Sendable`); `ResultsSurfaceOutput.volume`;
  `SceneMesh` (a render mesh with its primitive, bounds and fields with the core's minimum and maximum, and its ray
  caster); the results state's slice, streamlines and probe parts; `AppModel` calls to set the slice, the streamlines,
  probe a point or a ray; the scene's range and counts.
- App target: `CoreResults`; `CoreBridge.resultsSurface` keeps it; `FieldGeometry.primitive`; the renderer draws several
  field layers and uniform layers; `ResultsView`'s controls and the probe table; `ResultsCheck` additions.

### 12.4 Tests and checks

Package: `ProbeResult` on the real outputs of fact 3 (inside, inside the body, beyond the domain); `SliceAxis`; the app
model with a fake volume: a slice uses the kept handle (no second open), a newer slice drops an older one, a missed
plane says so; the range is the wall's own with only the wall shown and the union with a slice or streamlines; a
volume-only field stays chosen across runs; a probe through the click path takes the nearer of the wall's and the
slice's hits; a surface-only run has no volume tools; the handle is released with its document.

Self-test on the real wing run (its own line, as `results.realRun`):
- **Slice** y = 0, rendered **alone**, unlit (advisor: from the side half the wing is in front of the plane), with a
  step range at the median of the oracle values: the core's ray cast on the slice's render mesh through a grid of
  pixels; samples within 0.1 % of the range from the median skipped (the free stream is nearly flat); uniform 3×3 blocks
  by hue; at least 300 counted, each class at least 20 %, at most 1 % disagreeing; no magenta; no border assertion
  (the slice crosses the frame).
- **Probe through the app model's click path** (pixel, ray, hit, point, the displayed value) at sampled pixels of that
  render: the interpolated value the app shows equals the slice oracle's value at that pixel within 1e-3 of the range
  (both are the linear interpolation in the same tetrahedron of the draft mesh).
- **Streamlines** (default seeds) rendered **alone**, unlit, with a step range at the median of the line vertices'
  values: at segment midpoints whose two ends lie on one side of the median by more than 0.1 % of the range, the pixel's
  hue class matches (at least 100 counted, at most 5 % disagreeing: lines are one pixel wide and cross).
- The fixture (surface only, in `results.fixtureColour`): the info says no volume, and the bridge's handle refuses a
  slice with the core's "no volume solution" (the document dropping that handle is checked with the fake).
- The uniform path (advisor, at the done check): the wall drawn without Q-criterion (volume only) beside the slice
  coloured by it, from the Top view: the wall's flat pixels between the ambient share and the model colour, no magenta.
  Forward streamlines: fewer vertices than both directions, more than none.
- Not checked: every Results control on screen (the slice slider and typed position, the streamline toggle and
  direction, the probe fields and table), the legend's counts over the shown objects (computed in the view), and the
  controller's choice of which layer is drawn uniform.

### 12.5 Build steps (vertical, advisor; one commit each with `build-app.sh` green)

- (a) This section.
- (b) The handle and the slice end to end: `CoreResults` kept with the document, `ResultsVolume.slice`, `SceneMesh`,
  the slice state and controls, the scene's range, several layers and the uniform layer in the renderer, the clip box;
  tests; the slice check.
- (c) The probe: `ProbeResult`, the click path, the typed point, the table; tests; the probe check.
- (d) Streamlines: `FieldGeometry.primitive`, lines through the field pipeline, the toggle and direction, the D-017
  note; tests; the lines check; then, optionally, the typed seed line.
- (e) Documents and the advisor's check before calling P10 done.

### 12.6 Not in slice 2

Isosurfaces, planes at any angle and a draggable plane, several slices at once, seed grids, exports.

### 12.7 The advisor before writing (session 23)

The plan holds; folded in: build vertically and call the advisor again only before calling P10 done; one "Colour by"
field must not break slice 1 (wall-only range unchanged, counts over all shown objects, the union range said to move, an
uncoloured object shaded and named, never magenta); lines need their primitive carried (the default's 6,810 indices
pass a "divisible by 3" test by coincidence); three facts checked first (12.1, 3-4); the core's default seeds only, a
typed line optional; the oracle renders show one object alone, skip near-median samples, assert no border, and the
probe is checked through the app's own click path, not the bridge.

### 12.8 Progress (P10)

- (a) This section (session 23).
- (b1) The kept handle and the slice in the model: `ResultsInfo` bounds, `SliceAxis`; `SceneMesh`, `ResultsVolume`,
  `SliceSettings`/`SliceState`, `ResultsField.hasFiniteValue`; `AppModel.showSlice` (a newer request drops an older
  one; the plane kept for another run; refused with the reason on a run without a volume), `resultsSceneRange` (the
  wall's own range while only the wall carries the field, else the union over the shown carriers) and
  `resultsSceneCarriers`; `CoreResults` (the handle kept with the document, a lock, released in `deinit`) and
  `CoreBridge.resultsSurface` keeping it; `aero_results_slice` copied with its fields and kept for ray casts. 2 tests (the
  kept handle used, union and wall-only ranges, an empty slice, the plane kept across runs, both handles released; a
  newer slice wins, a surface-only run keeps no handle). 206 package tests, self-test 24/24.
- (b2) The slice drawn: `ViewCamera.clipBox` (the clip planes cover the slice while Fit frames the wall; 1 test), the
  renderer draws several field layers in one pass (`fields:`), `FieldGeometry` carries its primitive (lines unshaded),
  a uniform layer (the model colour, shaded) for an object without the field; the view's controller makes a layer per
  object (wall, slice) and the clip box; `ResultsView`: "Colour by" over every field the core reports, the slice row
  (Off / normal to X, Y or Z, a slider over the volume's bounds, a typed position; hidden with the reason without a
  volume; "The plane misses the flow volume."), the range and legend from the scene (counts over every carrier, "it
  moves with the slice", the uncarried objects named). Self-test `results.realSlice` (its own line; a failure keeps the
  project): the converged wing run's slice y = 0 through `AppModel.showSlice`, rendered alone and unlit with Cp stepped
  at the visible median: **4,030 samples, 0 disagree** with the core's ray cast on the slice (4,265 rays in 0.07 s);
  `results-wing-slice.png` (wall and slice on one range, looked at: suction above the leading edge, stagnation at the
  nose). 207 package tests, self-test 25/25. Not drawn on screen; the slice controls never used by hand.
- (c) The point probe: `ProbeResult` (AeroModel) parsed from the real outputs of 12.1 fact 3 (1 test); `ResultsVolume.probe`,
  `ProbeOutcome`/`ProbeState`; `AppModel.probeResultsRay` (the camera's ray in wind axes at the wall's and the slice's
  ray casters, the nearer hit; at a wall click the wall's own value of the scene's field from the core's weights) and
  `probeResults(at:)` (a typed point; a newer probe wins; cleared with its run); 1 test; `CoreResults.probe`; the view's
  click sets the probe and a marker; `ProbeRow` (typed X, Y, Z and Probe; the point, its source, the wall's value, and a
  table of every volume field at the point and at the nearest node, or "not in the flow volume" with the node's
  distance). Self-test, in `results.realSlice`'s line: **118 clicks through the app model's click path on the real
  slice: the probe's Cp equals the slice oracle's within 1.3e-6 (7e-7 of the range)**; a click on the wing probed the
  wall's point (inside). 209 package tests, self-test 25/25 (14:27). The probe row never used by hand.
- (d) Streamlines: `StreamlineSettings` (the core's default seeds; the options carry the direction only),
  `StreamlineState`, `AppModel.showStreamlines` (off the main actor on the kept handle; a newer request wins; kept for
  another run; refused without a volume), the scene's range and carriers include the lines; 1 test; `CoreResults
  .streamlines`; the lines drawn through the field pipeline as `.line`, unshaded; the clip box covers the slice and
  the lines; `StreamlineRow` (on/off, direction) and the D-017 note under the view. The self-test line is now
  `results.realVolume` (slice, probe and streamlines): the real run's default streamlines rendered alone, velocity
  magnitude stepped at its median: **1,827 segment midpoints, 1 disagrees** (at most 5 % allowed);
  `results-wing-streamlines.png` looked at (Top view: lines bending round the tips, the wing faster above). 210 package
  tests, self-test 25/25 (14:30). The typed seed line (optional) is not built. The streamline row never used by hand.
- (e) The advisor's check before calling P10 done: five points, all closed: (1) the uniform (grey) path had never been
  drawn: now in `results.realVolume` (624 flat wall pixels, none outside); (2) 12.4 described checks that were not built
  (the surface-only bullet: now in `results.fixtureColour`; the legend's counts: moved to "not checked"); (3) a
  volume-only field fell back to Cp on a run switch: `openResults` now keeps any field the run reports (one assertion);
  (4) the streamline step now takes its median over the segments in view and prints the split (895 low, 904 high, 0
  disagree); (5) Forward streamlines checked on the real core (2,639 of 3,438 vertices). 210 package tests, self-test
  25/25 (14:35). **P10 done headless.**

## 13. Slice 3 (P11): forces, convergence, reopening

_Written 2026-12-02 (session 23's fork, at the user's request: "Continue now in a new fork"). The advisor reviewed the
plan before writing; its points are folded in (13.6)._

### 13.1 Facts checked against the real core (CLI)

1. The converged wing run (`cli-e2e.sh`, inviscid, draft): `solve forces` (SU2's `forces_breakdown.dat` through the
   core, source `solver`) and `results forces` (the core's own integration over the wall, source `integration`) agree
   on all nine coefficients within 5e-7 (SU2's file rounds to 6 decimals): CL 0.281358 against 0.2813583; lift
   620.3944 N against 620.3951 N (relative 1e-6). Reference values identical (area 4, length 1, origin (0.25, 0, 0),
   q 551.25 Pa). The integration adds `surface` (12,534 triangles, 8.307 m², enclosed 0.3255 m³, one component, none
   reversed). The history: 38 rows, 31 columns; its last CL equals the core's verdict (converged, 38 iterations).
2. **Without `forces_breakdown.dat`** (removed from a copy): `solve forces` gives source `history`, the totals from the
   last history row, the parts `null`, and the note "SU2 has not written forces_breakdown.dat, so these are the
   coefficients of the last row of history.csv (38 iterations) and their pressure, friction and momentum parts are
   not available." P8's `SolverForces.parse` required numbers for the parts, so such a run showed no forces: fixed in
   step (b), and the table shows "no value", never 0.
3. **A real laminar run** (5 iterations, not converged, the same mesh): totals and pressure parts agree within SU2's
   rounding; the friction parts agree to about 1e-6 (CD friction 1.9e-5 against 1.9026e-5), CL's friction differs by
   5.4e-7 (−2e-6 against −1.465e-6). The core's integration notes "The friction part integrates SU2's skin-friction
   coefficient (tangential wall stress only) and has not been checked against a viscous run." The app shows the
   difference and the notes and claims no agreement.

### 13.2 What slice 3 builds

1. **The Analysis section** (today the plain run list): a run picker of its own (the openable runs, newest first; it
   starts at the run the Results section shows, else the newest), then for that run:
   - the labels box (D-014, the verdict, the provenance) as in Results;
   - **the coefficients table**: rows CL, CD, CSF, CMx, CMy, CMz (CFx, CFy, CFz in a disclosure); columns SU2's total,
     pressure, friction and momentum parts (`forces.json`; "no value" where the core gives none), the core's
     integration total, and the difference (core − SU2). The note "SU2's file rounds to 6 decimals" only when the
     source is `solver`. **Drag marked inline**: when the labels say drag is not reliable, the CD row, L/D and the drag
     force carry "not reliable" (advisor);
   - forces in N (lift, drag, side) from both, L/D, the reference values (area, length, moment origin, q);
   - every note of both, verbatim, labelled by source; the integration's surface summary;
   - the convergence plots of the saved history (P8's `HistoryCharts`).
2. **Its own small loader** (advisor: failed and interrupted runs, whose result files may be missing, need their history
   most): `run.json`, the verdict (`status.json`, else the core's status), `forces.json` (else the core's
   `aero_solver_forces_json` once, as the status fallback does), the validation for the labels, the history
   (`aero_solver_history_json` from row 0) and the core's integration (`aero_results_integrate_forces_json` with the
   run's `case.snapshot.json`, through its own open of the results), each with its own failure: a missing VTU fails the
   integration only. Loaded only when the Analysis section shows a run; never by a refresh; dropped when overtaken.
3. **Reopening**: everything is read from the run folder; nothing is rerun or written. View settings stay in memory
   (D-028).

### 13.3 Package and app split

- AeroModel: `SolverForces` parts optional (null → nil), reference area, length and moment origin, the integration's
  `surface`; `ForcesComparison` (the rows: SU2's total and parts, the core's total, the difference; inline drag marks).
- AeroApp: `CoreAccess.integrateForces(runDirectory:caseJSON:)`; `AnalysisDocument` and its loader; `AppModel`'s
  analysis state and `showAnalysis(_:)`.
- App target: `CoreBridge.integrateForces`; `AnalysisView`; the self-test additions.

### 13.4 Tests and checks

Package: `SolverForces` on the real laminar output (parts differ, so a swapped column fails), on the no-breakdown
output (parts nil, totals kept) and the integration (surface parsed); `ForcesComparison` rows and differences on the
laminar pair; the drag marks follow the labels; the loader with fakes: `forces.json` missing → the core asked once; a
failing integration fails only itself.
Self-test on the real wing run (its own line `results.realAnalysis`): the rows the app builds compared with
`forces.json` read from disk and with a direct call of the core's integration (coefficients within 2e-6; forces in N
within 2e-6 q S, since they are the coefficients times q S and carry SU2's 6-decimal rounding: a relative 1e-5 failed on
the first run, drag −28.667 N against −28.668 N); the history's rows equal the verdict's iterations and its last CL the verdict's CL. **Reopen**
(advisor): a fresh `AppModel` (as a relaunch) opens the project and the run's analysis: the same rows; the run folder's
names, sizes and dates unchanged; no new folder under the engines' `runs`.
Also in `results.realAnalysis` (advisor, done check): a copy of the real run without `flow.vtu` and `surface_flow.vtu`
keeps its forces and history and only its integration fails, with the core's message; the cancelled run's Analysis
shows "Cancelled after N iterations." with its history.
Not checked: the Analysis view on screen; an overtaken analysis load being dropped (written like the Results section's,
which is tested, but without its own test: the package tests are blocked, NEXT_SESSION item 20); the null-parts path on a
real run (the cancelled run's forces came from SU2's file; it is tested on the CLI's real output in the package).

### 13.5 Build steps

- (a) This section. (b) Model. (c) Bridge, loader and app model. (d) The Analysis view. (e) The self-test lines.
  (f) Documents and the advisor's check. M6 stays unmarked in `ROADMAP.md` until the user's look (advisor); a review
  workflow at the end of M6 is the user's choice (CLAUDE.md allows it; weekly usage is at 80 %).

### 13.6 The advisor before writing

The plan holds with one change: Analysis has its own loader, not the VTU open (failed and interrupted runs need their
history most), the integration with its own failure. Two facts checked first (13.1, 2-3). Drag marked inline. Checks
that can fail: the laminar pair in the package (the inviscid run's friction and momentum are both 0, so a swapped column
would pass), the app's rows against the files, forces in N relatively, the rounding note only for source `solver`. The
reopen check with a fresh model, the folder unchanged and no new engine run. Commit the section first; record progress
after every step.

### 13.7 Progress (P11)

- (a) This section (session 23's fork).
- (b) Model: `SolverForces` parts optional (null → nil: a run without `forces_breakdown.dat` kept its forces only after
  this), reference area, length and moment origin, the integration's `Surface`; `ForcesComparison` (rows in the fixed
  order, SU2's parts, the core's total, the difference, CD marked when drag is not reliable). 1 test on the real
  laminar pair and the no-breakdown output. 211 package tests, self-test 25/25.
- (c) The loader and app model: `CoreAccess.integrateForces` (its own open, released at once), `AnalysisDocument.load`
  (run.json; the verdict from `status.json` or the core; `forces.json` or the core's forces once; the labels with the
  drag flag; the core's integration with its own failure; the history from row 0), `AnalysisState`,
  `AppModel.showAnalysis` (loaded only by the Analysis section; overtaken loads dropped; cleared when its run leaves the
  project or the project closes) and `analysisDefaultRun`. 1 test (the files read, the core asked once for missing
  forces, a broken run failing only its integration, null parts kept as "no value"). 212 package tests (17:32).
- (d) The Analysis view (`UI/AnalysisViews.swift`): the run picker, the labels, the coefficients table (SU2's total and
  parts, the core's integration, the difference; CD marked "not reliable" inline; CFx-CFz in a disclosure; the rounding
  note only for source `solver`), forces in N with the drag and L/D marks, the reference values, the integration's
  surface summary, every note labelled by its source, the saved history's charts. Not drawn on screen yet.
- (e) `results.realAnalysis` (its own line; a failure keeps the project): 9 rows whose SU2 columns equal `forces.json` and
  whose core column equals a direct integration, differences up to 4.4e-7; forces within 2e-6 q S (the first run's
  relative 1e-5 failed on drag: the forces carry SU2's 6-decimal rounding; that project was removed after the
  diagnosis); CD marked; the history's 38 rows end at the verdict's CL; reopened by a fresh `AppModel`: the same rows,
  the run folder unchanged, no new engine run. Self-test 26/26 (17:36, and again 17:44 after the Mac's crash).
- The Mac froze at about 17:38 during the commit of (c)-(e): nothing was committed, no file was truncated (every changed
  file checked), the progress lines above were lost and written again. **After the restart DeepGuard blocks Apple's
  `xctest` from loading the package's test bundles on the T7** (105 "Got block" lines in five minutes), so the package
  tests could not be rerun; none of the package's sources changed after their last passing run (17:32, 212 tests). The
  app build and the staged self-test (26/26) pass. A workaround outside the T7 was refused by the session's permission
  check; the fix is the user's (a DeepGuard rule, NEXT_SESSION section 4).
- (f) The advisor's check before calling P11 done: one more retry of the package tests (17:48: still blocked, item 20
  stays); the loader's purpose checked on real runs in `results.realAnalysis` (a run without its result files keeps its
  forces and 38 history rows, only the integration fails with the core's "not found"; the cancelled run: "Cancelled
  after 8 iterations.", 8 history rows, forces from SU2's file); 13.4's untested "overtaken loads" claim moved to "not
  checked". No package source changed after the 17:32 run. Self-test 26/26 (17:52). **P11 done headless; M6 built.**
- 18:02: with the user's leave, the package tests ran from a temporary copy on the internal disk (DeepGuard still blocks
  `xctest` on the T7; the rule dialog was greyed out): **212 passed** on the committed code; the copy deleted.
