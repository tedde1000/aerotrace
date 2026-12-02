# P13 — NACA 0012, 2-D RANS-SA, against the NASA Turbulence Modeling Resource

_Specification, reviewed by the advisor (session 23, 2026-12-02 19:55; section 6). Decisions A and C made, B open.
No SU2 run yet, and nothing here is evidence._

## 1. The task

PROMPT_PLAN P13: "M7 validation 1, NACA 0012 2-D RANS-SA against the NASA Turbulence Modeling Resource (CL, CD, Cp)
with honest error figures in VALIDATION.md. Run long solver jobs in the background."

The reference is TMR's 2-D NACA 0012 validation case: M 0.15, Re 6 million, α = 0, 10 and 15°. Every reference
number, the airfoil definition, the grid extent and the definition of TMR's "SA" are to be **read from TMR's pages**,
never written from memory (CLAUDE.md, "No fabricated physics").

`Documentation/CFD_METHODS.md`, which CLAUDE.md names, does not exist, so this report carries its own method
statement (section 4).

## 2. Facts found (a `solve prepare` probe through the CLI, and the core's sources, 2026-12-02)

The probe ran the core's own preparation on the earlier development mesh (`Validation/runs/gmsh-dev/naca0012_2d.su2`,
2 MB, `NDIME= 2`) in a temp folder. It made no SU2 run.

1. **The mesh recipe.** `Validation/tracer/naca0012_2d.geo` makes a NACA 0012 with a closed trailing edge in a circular
   far field of 100 chords: quad boundary layer (first cell 4e-6 chord, ratio 1.15, 0.02 chord thick), a 9-element
   fan at the trailing edge, triangles outside. Its markers are `airfoil` and `farfield`. The first cell gives y+
   about 1 at Re 6 million, by estimate only (to be read from SU2's output).
2. **The core accepts a 2-D mesh.** `solve prepare` does not check `NDIME`. It writes:
   - `SOLVER= INC_RANS`, `KIND_TURB_MODEL= SA` with no `SA_OPTIONS`. SU2 8.6.0's default is `NONE`, the model without
     the ft2 term (`WITHFT2` adds it; `Dependencies/src/SU2`). This must be compared with TMR's definition of the SA
     results it lists.
   - `FREESTREAM_NU_FACTOR= 3`, constant density and viscosity.
   - FDS with MUSCL and Venkatakrishnan; first-order upwind for SA; CFL 10, adaptive.
   - **What stops a run** (`su2_config.cpp`, `status.cpp`):
     - `ITER` is the case's iterations (1000 by default).
     - `CONV_FIELD= REL_RMS_PRESSURE` with `CONV_RESIDUAL_MINVAL` = minus the case's `residualReduction` (4 by
       default). SU2 stops when the relative pressure residual has dropped that many orders, or at `ITER`.
     - The config's Cauchy lines (1e-4 over 50) are inactive, because `CONV_FIELD` names no coefficient.
     - The core judges the run afterwards. "Converged" needs the residual drop and, with enough rows, CL and CD
       changes below `coefficientTolerance` (1e-5) over `coefficientWindow` (100) iterations. Otherwise the verdict
       says NOT converged.
3. **Re 6 million from the case's own inputs.** The values are manual fluid (density 1.225 kg/m³, viscosity 1.042145e-5
   Pa s), speed 51.0438 m/s (M 0.15 at 288.15 K) and chord 1 m. The standard atmosphere would give about 3.49 million.
   The value is to be read back from SU2's log.
4. **Wall marker.** The core writes `wall` and `farfield`; the recipe's mesh says `airfoil`, so SU2 would stop.
5. **Angle of attack: the core cannot run this case at α ≠ 0 as it stands.** The core's wind axes have Z up. At
   α = 10° it writes `INC_VELOCITY_INIT= ( 50.268, 0, 8.864 )` and `AOA= 10`. A 2-D mesh lies in the XY plane, so SU2
   would take (50.268, 0): the flow at α = 0 with less speed, while still turning the coefficients by AOA.
6. **Incompressible against M 0.15.** The core has only the incompressible solvers (`INC_*`); TMR's codes are
   compressible at M 0.15. The raw incompressible numbers are the result. The expected bias is about 1 % in CL by
   Prandtl-Glauert (1/√(1-0.15²) = 1.0114). It is stated as context, never applied as a correction.
7. **Which numbers count.** The core's own force integration and the app's Analysis use the Z-up wind axes, so in 2-D
   they would give no lift. P13's coefficients therefore come from SU2's own output (`history.csv`,
   `forces_breakdown.dat`). The core's integration is not part of P13.
8. **Where Cp comes from.** The unchanged config writes `OUTPUT_FILES= ( RESTART, PARAVIEW, SURFACE_PARAVIEW )`, so
   `surface_flow.vtu` holds SU2's wall values, `Pressure_Coefficient` among them. The core's surface reader builds only
   triangles and quadrilaterals (`results_data.cpp`). A 2-D wall is made of line cells, so P13's own tool reads it. No
   config change is needed for Cp.

## 3. Decisions

**A. How α ≠ 0 runs through the core's chain. Decided 2026-12-02 by the user: "Rotate the airfoil" (D-030).**
- Each angle has its own mesh, with the airfoil rotated nose-up by α about the quarter chord (0.25 c, 0). With X
  downstream and Y up, that is clockwise in the XY plane. The moment reference stays in place.
- The core's config is used unchanged at α = 0, byte for byte.
- One cross-check at α = 10° uses one mesh with the core's config changed in one line (`INC_VELOCITY_INIT` written in
  XY). It measures the confound of one mesh per angle (TMR rotates the freestream on one grid).
- Not chosen: 2-D support in the core. It stays open for later.

**B. Reference data (open).** Reading TMR's pages is allowed. Downloading its data files needs the user's yes, asked
once with file names, source and sizes: the SA results, and the experimental CL, CD and Cp it lists, each with its
Reynolds number and trip state. The files are kept in the repo with their URL and date.

**C. Review. Decided 2026-12-02 by the user: "review it in the way you want to. Use Fable 5.2 as an advisor if you
want."** The advisor reviewed this specification (section 6). That covers the specification only. The review of the
results at the end of P13 is still due under CLAUDE.md, and is decided then.

## 4. Method and runs

### 4.1 The mesh recipe (before any run)
- **New tunables**, with defaults unchanged so earlier evidence still matches its recipe:
  - `alpha_deg` (0): the rotation of decision A;
  - `wall_name` (`airfoil`): P13 passes `wall`.
- **Wake.** Any size field tied to the chord line (a wake region) stays aligned with the freestream (+X), not with
  the rotated airfoil.
- **Match TMR rather than note the difference.** `r_far` is set to TMR's grid extent. If TMR's airfoil definition
  differs from the recipe's closed-trailing-edge formula, a tunable adds it (default unchanged). Both come from TMR's
  pages.
- **Three mesh levels**, L1 coarse, L2 medium and L3 fine, as written parameter sets:
  - `lc_af`, `lc_edge` and `lc_far` are scaled by about 1.5 per level;
  - the boundary layer keeps its first cell at y+ about 1;
  - the exact sets are written here before the runs.
- **Provenance.** Each mesh is kept with its SHA-256, its parameters and the Gmsh version.
- **Rotation sense.** Checked from the mesh coordinates (at α = 10° the leading edge lies above the trailing edge) and
  from CL > 0 at 10°.

### 4.2 Case settings (through the case JSON, so the config stays the core's)
- **Settings that differ from the app's defaults.** These are what P13 validates:
  - physics `ransSA`;
  - manual fluid (density 1.225, viscosity 1.042145e-5) and speed 51.0438 m/s;
  - α = 0, since the airfoil is rotated (D-030);
  - manual reference values: length 1, area 1, moment origin (0.25, 0, 0);
  - `iterations` 30000 and `residualReduction` 8.
- **Kept at the app's defaults:** the coefficient test (1e-5 over 100) and the numerics (FDS, MUSCL, Venkatakrishnan,
  CFL 10 adaptive).
- **Iteration limit.** A run that ends at the limit is NOT converged and is reported so. Its numbers are not used for
  error figures.
- **If a run does not converge,** the first change is `limiter: none` (a case option). It is recorded per run as a
  difference from the defaults.

### 4.3 Probe
- A short run (a few hundred iterations, α = 0, an L1 mesh with `wall`) through the CLI's `solve run`, in a temp
  folder.
- It shows whether DeepGuard blocks Gmsh or SU2 from the new workspace (D-029). It also shows whether `solve run`'s
  post-run steps (status, forces, results) cope with 2-D output.
- It is labelled a probe, not evidence. It needs the recipe tunables and one Gmsh run first.

### 4.4 Evidence
- **Where.** A new directory `Validation/runs/p13-naca0012-<date>/`, never `gmsh-dev`.
- **Matrix.**
  - α = 0, 10 and 15° on L2, with 15° last;
  - the mesh study, L1, L2 and L3, at α = 10°;
  - the decision A cross-check at α = 10°. For it, SU2's log shows which angle and force axes the incompressible
    solver uses; `AOA` is not assumed to drive them.
- **Convergence, per run:** the residual orders reached, the core's verdict, and CL's and CD's change over the last
  100 iterations.
- **Long runs** go in the background.

### 4.5 Error figures (fixed before seeing results)
- **Reference.** TMR's SA results from the code and grid that TMR's page names, and the experiment that TMR lists, with
  its Reynolds number and trip state.
- **CL.** The error is CL - CL_ref; at 10° and 15° it is also given in percent. At α = 0 CL is reported as an
  absolute value: the reference is 0, so it doubles as a symmetry check.
- **CD.** The error is CD - CD_ref in counts (1 count = 1e-4), and also in percent.
- **Discretization uncertainty.**
  - It is the spread between L1, L2 and L3 at α = 10°.
  - Richardson extrapolation is used only if the three levels change monotonically.
  - 0° and 15° borrow the 10° figure.
- **Cp.**
  - It is compared point by point against x/c in the airfoil's own axes.
  - The tool checks itself: its Cp, integrated along the wall, must reproduce SU2's pressure part of the force
    (`forces_breakdown.dat`). This is a documented calculation.
  - Normalisation: SU2's `Pressure_Coefficient` with `INC_NONDIM= INITIAL_VALUES` should be (p - p∞)/(½ ρ∞ V∞²). That
    is confirmed from SU2's output before use.
- **Context.** The incompressible bias (fact 6) is stated with the figures, not applied.
- **VALIDATION.md.** The case gets a new ID, V-7: the planned table's V-2 and V-3 clash with the finished V-2 and V-3.

## 5. Progress

- 2026-12-02 19:40 (session 23): facts 1-7 from a `solve prepare` probe; no SU2 run; the probe's temp folder removed.
- 19:50: decision A made by the user (D-030).
- 19:55: the advisor's review applied (section 6). Decision C made by the user; B open.
- **Next steps:**
  1. Read TMR's pages and ask for decision B.
  2. Make the recipe tunables (4.1) and run Gmsh once.
  3. Run the probe (4.3).
  4. Write the mesh levels, then the evidence matrix (4.4).

## 6. Review

The advisor (Fable 5.2) reviewed this specification on 2026-12-02 at 19:55, at the user's choice (decision C). It
found five gaps, all closed in the text above:

| Gap | Where it is closed |
|---|---|
| Run settings undefined (the defaults' 1000 iterations and a 4-order drop) | 4.2 |
| The convergence fact unverified (which test stops a run) | fact 2, checked in the sources |
| Error figures not defined before the results | 4.5 |
| No stated source for Cp | fact 8 and 4.5; no new decision needed |
| Geometry and far field noted as caveats instead of matched | 4.1 |

It also added checks for D-030: the wake field's alignment, the rotation's sense, each mesh's provenance, and the
cross-check's axes. The probe's purpose was widened to `solve run`'s post-run steps (4.3).
