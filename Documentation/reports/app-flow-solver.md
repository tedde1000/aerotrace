# M5 slice 3 — the flow, fluid and solver panels (PROMPT_PLAN step P7)

_Written 2026-12-01 (session 22) before any P7 code. Refines `app-simulation.md` section 6 (advisor-reviewed in session
16). Reviewed by the advisor: section 8. Progress: section 9._

## 1. Inputs and scope

- The prompt (P7, passed on by session 21 at the user's request, one P-step at a time): M5 slice 3, the flow, fluid and
  solver panels (basic and advanced), per `app-simulation.md`. Specification first, the advisor's review, then small
  steps, each committed on `develop` with its tests and `Scripts/build-app.sh` green. Every number field is a
  `CaseNumberField` (one write per entry); an action that reads the stored case first calls
  `await FieldEdits.shared.writeAll()`, as Mesh does.
- Binding: D-024 (the app edits `case.json` key by key, the core validates), D-014 (draft results indicative), D-025 and
  D-027 (reference values; mesh key), "show only what the core returns", no control for anything that does not work.
- Defaults of NEXT_SESSION item 18 (not answered by the user): viscous physics **offered and labelled**; no shortcuts.
- Not in P7: run, monitor, cancel and result labels (P8); boundary layers and unsteady time (the core: `false`,
  `steady` only); findings 3-6 of session 21 (`app-meshing.md` section 10).

## 2. Facts checked against the real core (session 22, `aerotrace case derived|validate` on the default case)

1. `aero_case_derived_json` gives the values in effect: `fluid` (temperature, pressure, density, dynamicViscosity,
   kinematicViscosity, speedOfSound), `speed`, `velocity`, `directions`, `mach`, `reynolds` (on `referenceLength`, the
   case's stored `reference.length`), `dynamicPressure`, `referenceLength`, `referenceArea`. Default case: Mach 0.0882,
   Re 2,053,784 on 1 m, q 551.25 Pa; the atmosphere's density 1.225000018… and viscosity 1.78938…e-5 differ from the
   case's stored manual defaults (1.225, 1.7894e-5) in the sixth digit.
2. `aero_case_validate_json` reports by path. Flow: speed > 0; |α| ≤ 90° (warning above 15°); |β| ≤ 90°. **Mach ≥ 0.7 is
   an error and Mach > 0.3 a warning, both at `case.flow.speed`, whatever changed the Mach number** (speed or fluid;
   300 m/s: "Mach 0.88: the flow is compressible…"). Fluid: atmosphere altitude −2,000…80,000 m, offset leaving T > 0 K;
   manual values > 0. Solver: iterations 1…1,000,000; output interval ≥ 1; residual reduction (0, 14]; coefficient
   tolerance > 0; window ≥ 10; CFL > 0 (warning above 200); limiter `none` or `venkatakrishnan`; linear iterations
   1…200. Notes: `inviscid_model` (info) at `case.solver.physics`; laminar above Re 5·10⁵ and RANS below 10⁵ warn there;
   **any viscous physics without prism layers warns `boundary_layer_unresolved` at `case.mesh.boundaryLayer`** (RANS-SA
   at 40 m/s: ok, that one warning).
3. The core reads integer keys only from whole numbers (`JsonReader::integer`: "expected an integer"), so 1000.5
   iterations is refused by the core; the app adds no check of its own.
4. `aero_capabilities_json`: `physics` (id, label, description, viscous, turbulent; four models), `timeModes`
   (`["steady"]`), `limiters` (`["none","venkatakrishnan"]`), `boundaryLayers` false. The fluid modes
   (`standardAtmosphere`, `manual`) are the case schema's, not in the capabilities.
5. The core's meshing reads no flow, fluid or solver key (no `alpha` in `src/meshing` or `src/domain`): these edits never
   change the mesh key, so kept meshes stay usable and nothing needs disabling while Gmsh runs.

## 3. What P7 builds

### 3.1 The groups (Simulation section, the shown case)

Order of the form: Case, **Flow**, **Fluid**, Domain, Reference values, Mesh, Kept meshes, **Solver** (P8's Run goes
under Solver).

**Flow.** Speed (m/s), angle of attack α (°), sideslip β (°). Read-outs from the core's derived values: Mach number,
Reynolds number "on the reference length L = <referenceLength> m", dynamic pressure (Pa). Notices: validation at
`case.flow`.

**Fluid.** Mode: "Standard atmosphere (ISA 1976)" or "Manual". Standard atmosphere: altitude (m), temperature offset (K).
Manual: temperature (K), pressure (Pa), density (kg/m³), dynamic viscosity (Pa·s). Read-outs "in effect (core)": in the
atmosphere mode temperature, pressure, density, dynamic and kinematic viscosity and speed of sound; in manual mode
kinematic viscosity and speed of sound (the other four are the fields). Notices at `case.fluid`.
**Switching to Manual writes the values in effect** into the four manual keys together with the mode, so the flow
conditions do not jump (the stored manual keys hold sea-level defaults, fact 1); the edit derives them from the stored
bytes through the core inside the edit (off the main actor, as a mesh-number edit normalises). The picker first calls
`FieldEdits.shared.writeAll()`, so a typed altitude is in the file before the values are taken. Switching back sets only
the mode (altitude and offset kept).

**Solver.** Physics: picker from `capabilities.physics` (label), the core's description below it; an id the list does not
have is shown as it is. Time: the label "Steady" while `timeModes` has one entry. Iterations (maximum), residual
reduction (orders of magnitude). **Advanced** (disclosure): start CFL number; adaptive CFL (toggle; the solver raises it
up to 20× while converging); second order (toggle); limiter (picker from `capabilities.limiters`: "None",
"Venkatakrishnan", an unknown id as it is); linear-solver iterations; write results every (iterations); coefficient
tolerance (change of CL and CD over the window); coefficient window (iterations). Notices at `case.solver` **and**
`case.mesh.boundaryLayer`.

**Viscous physics (item 18's default).** Laminar and both RANS models are offered. Their label is the core's own
`boundary_layer_unresolved` warning, shown in the Solver group whenever it applies (and in the Mesh group, by its path);
no app-written text. P8 carries the label to results.

All numbers: `CaseNumberField`. A refused edit shows the core's message under its group and the field the stored value.
Read-outs use the existing `Fmt.number`; the Reynolds number three significant digits in scientific notation.

### 3.2 Model (AeroModel, tested hostless)

- `CaseSetting` (enum): every P7 key with its JSON path in `case.json` (for example `["solver","numerics","cfl"]`), its
  kind (number, flag, choice), label, unit and group (flow, fluid, solver). Integer keys are numbers here (fact 3).
- `CaseSettings`: the values of every P7 key parsed from the core's normalised case (every key present; a missing or
  mistyped key fails, naming its path).
- `CaseSettingsChange`: `[CaseSetting: JSONValue]` merged along the paths key by key (D-024): a missing intermediate
  object is created, one that is not an object refuses the edit, unknown keys at every level are kept, numbers must be
  finite, a value's JSON type must match its setting's kind. One typed change for the three groups (`app-simulation.md`
  6.4's generic change, with paths from the enum so none can be mistyped); the existing per-group changes stay as they
  are.
- `FlowConditions`: `aero_case_derived_json` parsed (the six fluid values, speed, Mach, Reynolds, dynamic pressure,
  reference length).
- `SolverCapabilities`: physics options, time modes and limiters from `aero_capabilities_json`.

### 3.3 Bridge and app model (AeroApp, tested with `FakeCore`)

- `CoreAccess.derivedCaseJSON(_:)` → `aero_case_derived_json` (CoreBridge; `FakeCore` answers from a captured fixture).
- `CaseSummary` gains `settings: CaseSettings?` (from the normalised case, as `domain` and `mesh`) and
  `conditions: FlowConditions?` / `conditionsFailure: String?` (derived in every refresh, off the main actor).
- `CaseEditGroup` gains `flow`, `fluid`, `solver`.
- `AppModel.changeCaseSettings(caseID, change)`: refused by the core's errors at the group's path; flow and fluid edits by
  errors at **either** `case.flow` or `case.fluid` (fact 2: a fluid edit can cross the Mach limit, which the core reports
  at `case.flow.speed`). `CaseEdit` takes a list of prefixes.
- `AppModel.setFluidMode(caseID, mode)`: Manual derives the values in effect from the stored bytes in the edit (3.1).
- `AppModel.solverCapabilities` and its failure, read with the geometry formats and mesh presets.

### 3.4 Self-test (the staged app, the real core)

`simulation.flowFluidSolver` on the self-test project's case: speed 40 written, and the derived Reynolds number and
Mach scale by 40/30 (relative 1e-9); speed 300 refused with the core's Mach message, file unchanged; atmosphere →
Manual writes the values in effect, Mach and Reynolds unchanged (1e-9); manual temperature 5 K refused under Fluid (the
Mach error at `case.flow.speed`); physics `ransSA` written with the core's `boundary_layer_unresolved` among the
notices; iterations 1000.5 refused by the core; limiter `none` written with the other `solver.numerics` keys unchanged.

## 4. Tests (hostless)

AeroModel: every `CaseSetting` path exists in the real default case with a value of its kind; `CaseSettings` from the
real default case; a change keeps unknown keys at the root, in `solver` and in `solver.numerics`; creates a missing
`solver.numerics`; refuses a `solver` that is not an object, a non-finite number and a kind mismatch; `FlowConditions`
from the real derived output; `SolverCapabilities` from the real capabilities.
AeroApp (`FakeCore` with the derived fixture and rules: speed ≤ 0 an error at `case.flow.speed`, manual temperature
below 10 K an error at `case.flow.speed`): an accepted flow edit is written and the summary refreshed; a refused one
leaves the file and keeps the Flow failure, a good one clears it; a fluid edit refused by the error at
`case.flow.speed`; Manual writes the derived values; a nested solver edit; a failing derived call is kept as the
conditions' failure.

## 5. Build steps, one commit each

- (a) This specification and the advisor's review.
- (b) Model types and their tests (`AeroModel/CaseSettings.swift`).
- (c) Bridge, app model and their tests.
- (d) The three groups (`AeroTrace/UI/SolverViews.swift`, `SimulationView`) and the self-test check.
- (e) Docs checkpoint; at most one read-only review agent, only if usage allows.

Every step: `Scripts/build-app.sh` green, `graphify update .`, and `PROJECT_STATE.md`, `SESSION_LOG.md`,
`NEXT_SESSION.md` at each checkpoint.

## 6. Not in P7

Runs and their labels (P8); boundary layers and unsteady time (the core does not offer them); shortcuts; the open
findings 3-6 of session 21; NEXT_SESSION section 4's open items.

## 7. Question for the user (unchanged from item 18)

Viscous physics: offered with the core's under-resolved warning (built, the default) or hidden until boundary layers
and a viscous validation run (P13) exist?

## 8. Review (advisor, session 22)

_To be filled after the review._

## 9. Progress

_Nothing built yet._
