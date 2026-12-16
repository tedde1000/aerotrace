# M5 slice 1 — the domain editor with live preview (PROMPT_PLAN step P5)

_Written 2026-11-18 (session 17) before any P5 code. Refines `app-simulation.md` section 4 (advisor-reviewed in
session 16) and implements D-025 as designed in `m4-closeout.md` section 3. Reviewed by the advisor: section 8._

## 1. Inputs

- The user's prompt (P5): M5 slice 1, the domain editor with live preview; item 11 decided as (a), D-025: core first.
- Binding: D-024 (the app edits `case.json` key by key, the core validates), D-025, D-026; "show only what the core
  returns"; no control for anything that does not work yet.
- Not in this slice: meshing (P6), flow/fluid/solver panels (P7), runs (P8). NEXT_SESSION section 4 open items are not
  acted on.

## 2. Step 0 — D-025 in the core

`prepare_run` (`src/solver/run.cpp`), behind `aero_solver_prepare`, after the case is validated and the mesh found,
before anything is written: when `case.reference.mode` is `auto`, `check_auto_reference(case, meshPath)`:
- reads `mesh-inputs.json` from the mesh's directory (`.` for a bare file name);
- missing → `AERO_ERR_INVALID_CASE` ("…was not made by AeroTrace…use manual reference values");
- not JSON, or without `case.reference.mode`, `domain.reference.length`, `domain.reference.momentOrigin` (3 numbers),
  `domain.planformArea`, `domain.frontalArea` → `AERO_ERR_FORMAT` naming the file;
- made in `manual` mode → `AERO_ERR_INVALID_CASE` ("…made with manual reference values; mesh again in auto mode or
  switch the case to manual");
- expected length and moment origin from `domain.reference`, area from `planformArea`/`frontalArea` by the **current**
  case's `areaKind`; equal when `|a − b| ≤ 1e-9 · max(|a|, |b|, L)` (L = expected length); any difference →
  `AERO_ERR_INVALID_CASE` naming the case's and the mesh's values and both remedies.
- manual mode: nothing read.
Tests in `tests/solver/test_run.cpp` (mesh-inputs.json written from `compute_domain` + `domain_to_json`, so the
format is the real one): auto matching passes; other area, other moment origin, other length fail with nothing
written; area kind changed after meshing compares against the other area; no file fails; manual-made mesh fails;
malformed file is a format error; manual without the file passes (existing tests). `aerocore.h` at `aero_domain_json`
and `aero_solver_prepare`. Gate: `build-core.sh` 11/11, `cli-e2e.sh` 19/19.

## 3. Model (AeroModel, tested)

- `CaseDomain` (kind, upstream, downstream, lateral, vertical) and `CaseReference` (mode, areaKind, length, area,
  momentOrigin) parsed from the core's normalised case, like `CaseGeometry`.
- `CaseDomainChange` (distances by key) and `CaseReferenceChange` (mode, areaKind, length, area, momentOrigin by
  component): merged key by key into the stored JSON; unknown keys kept. The merge helpers of `CaseGeometryChange`
  move to one shared `CaseJSONEdit` so the three changes cannot drift.
- `DomainReport.parse(aero_domain_json)`: body size, box min/max/size, reference in effect, frontal and planform
  area, blockage. Nothing derived in Swift except the blockage as percent (×100) for display.
- `CaseReferenceChange.autoValues(report:current:)`: the change that makes the case hold the core's derived values,
  or nil when they are equal by D-025's tolerance (so a JSON round trip never causes a write).

## 4. Core access and app model (AeroApp, tested with the fake core)

- `checkGeometry` (one load per model, D-024) also returns, per case using the model, `aero_domain_json` and
  `aero_domain_render_mesh` (line segments) or the core's error. `ModelItem.domains[caseID]`.
- `changeCaseDomain` / `changeCaseReference`: through the same serialised edit queue as geometry edits (renamed
  `applyCaseChange`); the core's validation refuses the edit when it reports an error at the change's path prefix
  (`case.domain`, `case.reference`); the file stays and the message is kept per case and group
  (`caseEditFailure(caseID, group)`), shown under the group, cleared by the next accepted edit of that group.
- Auto write-back: after the models are checked, every case in auto mode whose model's domain report is there gets
  `autoValues` applied (validated, logged "reference values from the core written (auto)"), then one more refresh
  without write-back, so a write can never loop. A case whose domain failed is not written.
- `simulationCaseID`: the case the Simulation section edits (first case by default; fixed up when cases change).
  Showing it points the 3D view at the case: `selectedModel` = its model, `viewCaseID` = it.
- `domainPreview(caseID)` → the box render mesh for the view, nil when there is none.

## 5. UI (app target)

Simulation section: case picker (when more than one case) above an `HSplitView`-free `VSplitView`: the 3D view
(`ViewportPanel` with `domainBox:` and the "Placed by" picker hidden; placeholder "This case uses no model" when the
case has none) and a form with
- **Case**: name, the core's validation, model, kept meshes, runs, Remove Case… (today's rows).
- **Domain**: kind ("Free air", a label while `capabilities.domainKinds` has one entry); upstream, downstream,
  lateral, vertical as number fields ("× largest body extent", committed on Return/focus loss, written only when
  really changed); read-outs from the core: body size, box size (m), largest extent, blockage (%); the core's
  validation warnings at `case.domain` under the group.
- **Reference values**: mode (Auto/Manual), area kind (Planform/Frontal); auto: length, area, moment origin read-only
  from the core, with "written to the case" or "not yet in the case" when the stored values differ; manual: the three
  editable; frontal and planform areas of the placed body as the core reports them.
Renderer: the box lines in wind axes (no placement matrix), depth-tested, one colour, legend key "Domain box"; the
view fits the domain box when one is shown. Self-test `simulation.domainPreview`: the real core's box for the 10 m
cube, 12 segments, the box contains the placed body bounds and equals `aero_domain_json`'s box.

## 6. Build order and gates

(a) core D-025 + tests + aerocore.h, commit; (b) AeroModel types + tests, commit; (c) bridge, fake, AppModel + tests,
commit; (d) UI, renderer, self-test, `build-app.sh`, commit; checkpoint documents. Each commit only with the gate
green.

## 7. Risks

- The auto write-back changes `case.json` without a click; it is logged and the group says so. It is what D-025
  needs (the file holds what the core will check).
- The Simulation section moves the Geometry section's model selection (one 3D view, one selection). Accepted: the
  view follows the case being edited.
- On-screen drawing still unchecked by a person (item 17).

## 8. Review (advisor, before code)

Approved with four amendments, all applied: (1) every caller of `aero_solver_prepare` checked first (the CLI test
`solve prepare copies the reference values in auto mode` used su2-tiny without a record: it now writes a real one;
cli-e2e, `smoke_solver.py` and the engine probe copy the values and mesh with `aero_meshing_prepare`); precedence
invalid case, missing mesh, D-025, run directory. (2) The write-back applies only to the exact case bytes the domain
was computed from (stale: skipped, tested), refusals are kept for the Reference group and logged once, never an alert;
it ends because `autoValues` is nil once the case holds the values (tested); opening a project whose auto case lacks the
values now writes them (and touches the manifest); each edit loads the model twice (the write changes the check key).
(3) The box is kept by each view controller and passed per draw, not stored on the shared renderer. (4) The self-test
draws the box offscreen and checks pixels. Non-blocking: auto mode without a domain says why; documents updated.

## 9. Report (session 17)

- (a) `222f9b2` core D-025: `check_auto_reference` in `src/solver/run.cpp`, 7 test cases, CLI test fixed, `aerocore.h`.
  `build-core.sh` 11/11. `cli-e2e.sh` 18/19 then 19/19: the miss was `run`'s fresh Gmsh mesh, CL 0.2676 (10.06 % under
  0.2975; D-020's known spread, a new low; the draft list was 0.2744-0.3080), not D-025 (all three solves prepared).
- (b) `5ab0f64` AeroModel: `CaseDomain`, `CaseReference`, `DomainReport`, the two changes, `CaseJSONEdit`; real cube
  domain fixture from the core (`aerotrace domain`).
- (c) `6935e02` AeroApp: domain per case in `checkGeometry`, one edit path with groups, auto write-back, Simulation
  case. 100 package tests.
- (d) `c935c0c` UI, renderer, self-test `simulation.domainPreview` (box 160 × 110 × 110 m around the 10 m cube,
  blockage 0.83 %, 12 of 12 edges drawn; `Logs/build-app/viewport-domain.png`). Self-test 14/14.
- Not done or not checked: the engine probe was not rerun (the session's permission check refused starting the staged
  app outside `Scripts/run-app.sh`; the probe copies the values and should pass, unverified). The on-screen window
  (editing, refit, the box in the live view) has not been looked at by a person. Domain kinds are not read from
  `capabilities.domainKinds` (one kind; the core refuses others): the kind is a label. One package-test run failed in
  two older tests at `newProject` (then an index-out-of-range crash); the rerun passed; not chased.

### Review (one read-only Sonnet agent and the advisor, end of session 17)

No high or medium finding. Fixed: an unreadable `mesh-inputs.json` stays `AERO_ERR_IO` (only a JSON parse error is
`AERO_ERR_FORMAT`); the Simulation section re-points the view when its case falls back after a removal and shows the
panel only while the view's model is the case's; the Area picker shows in Auto only (it only chooses the derived area);
closing a project clears the Simulation case and the kept refusals. Parked (low): the area tolerance uses
`max(|a|, |b|, L)` with L in metres (same on both sides, so no loop; loose for areas far below L²); while a model is
re-checked after an edit the domain is briefly absent (box flicker, "Checking…", two refits); the Simulation case moves
the Geometry section's model selection (accepted in section 7); a refusal stays shown until the next accepted edit of
its group; the self-test draws the cube at identity placement (its box is in wind axes; same for the default case).
Final: core 11/11, 100 package tests, self-test 14/14.
