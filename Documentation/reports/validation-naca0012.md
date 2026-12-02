# P13 — NACA 0012, 2-D RANS-SA, against the NASA Turbulence Modeling Resource

_Specification, **draft**: facts and open questions only (session 23, 2026-12-02 19:40). Not reviewed. No SU2 run yet,
and nothing here is evidence._

## 1. The task

PROMPT_PLAN P13: "M7 validation 1, NACA 0012 2-D RANS-SA against the NASA Turbulence Modeling Resource (CL, CD, Cp)
with honest error figures in VALIDATION.md. Run long solver jobs in the background."

The reference is TMR's 2-D NACA 0012 validation case: M 0.15, Re 6 million, α = 0, 10 and 15°. Every reference
number, the airfoil definition, the grid extent and the definition of TMR's "SA" are to be **read from TMR's pages**,
never written from memory (CLAUDE.md, "No fabricated physics").

`Documentation/CFD_METHODS.md`, which CLAUDE.md names, does not exist, so this report carries its own method
statement (section 4).

## 2. Facts found (a `solve prepare` probe through the CLI, 2026-12-02)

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
   - `ITER= 1000`; convergence on `REL_RMS_PRESSURE` -4, with a Cauchy test of 1e-4 over 50 iterations.
3. **Re 6 million from the case's own inputs.** The values are manual fluid (density 1.225 kg/m³, viscosity 1.042145e-5
   Pa s), speed 51.0438 m/s (M 0.15 at 288.15 K) and chord 1 m. The standard atmosphere would give about 3.49 million.
   The value is to be read back from SU2's log.
4. **Wall marker.** The core writes `wall` and `farfield`; the recipe's mesh says `airfoil`, so SU2 would stop. The
   fix is a recipe tunable for the wall's name: default `airfoil`, so earlier evidence still matches its recipe; P13
   passes `wall`.
5. **Angle of attack: the core cannot run this case at α ≠ 0 as it stands.** The core's wind axes have Z up. At
   α = 10° it writes `INC_VELOCITY_INIT= ( 50.268, 0, 8.864 )` and `AOA= 10`. A 2-D mesh lies in the XY plane, so SU2
   would take (50.268, 0): the flow at α = 0 with less speed, while still turning the coefficients by AOA.
6. **Incompressible against M 0.15.** The core has only the incompressible solvers (`INC_*`); TMR's codes are
   compressible at M 0.15. The raw incompressible numbers are the result. The expected bias is about 1 % in CL by
   Prandtl-Glauert (1/√(1-0.15²) = 1.0114). It is stated as context, never applied as a correction.
7. **Which numbers count.** The core's own force integration and the app's Analysis use the Z-up wind axes, so in 2-D
   they would give no lift. P13's coefficients therefore come from SU2's own output (`history.csv`,
   `forces_breakdown.dat`). The core's integration is not part of P13 unless the core gets 2-D support (decision A,
   option c).

## 3. Decisions for the user (before any evidence run)

**A. How α ≠ 0 runs through the core's chain.**
- (a) **Rotate the airfoil in the mesh.** The recipe gets an angle tunable; the core's config is used unchanged at
  α = 0, byte for byte. Each angle has its own mesh from the same recipe, a small confound; TMR instead rotates the
  freestream on one grid.
- (b) **One mesh, one documented change.** The core's config is used with one line changed: `INC_VELOCITY_INIT` is
  written as (V cos α, V sin α, 0). The tool checks that this is the only difference. This is closest to TMR's method.
- (c) **Give the core 2-D support.** A 2-D case: velocity and lift in XY, `NDIME` checked, its own integration in XY.
  It is a core change with its own specification and tests, larger than P13.

Proposal: (a), with (b) once at α = 10° as a cross-check that measures the confound.

**Decided 2026-12-02 by the user: (a), "Rotate the airfoil" (D-030).** The airfoil is rotated nose-up by α about the
quarter chord (0.25 c, 0), so the moment reference stays in place. With X downstream and Y up, that is clockwise in
the XY plane. The (b) cross-check at α = 10° stays in the plan as proposed, labelled a cross-check.

**B. Reference data.** Reading TMR's pages is allowed. Downloading its data files needs the user's yes, asked once
with file names, source and sizes: the SA results, and the experimental CL and CD and Cp it lists. The files are kept
in the repo with their URL and date.

**C. Review.** CLAUDE.md asks for a review workflow on a new specification and on validation results, with at least
50 % of the 5-hour window left. The weekly allowance was at 89 % on 2026-12-02 (it resets 2026-12-07 at 19:00 CET).
The user decides: reviewers in a later window, or the advisor only.

## 4. Method and runs (after the decisions)

- **Probe.** A short run (a few hundred iterations, α = 0) through the CLI's `solve run` in a temp folder. It shows
  whether DeepGuard blocks Gmsh or SU2 from the new workspace (D-029). It is labelled a probe, not evidence.
- **Evidence.** A new directory `Validation/runs/p13-naca0012-<date>/`, never `gmsh-dev`.
  - Matrix: α = 0, 10 and 15° on one mesh level (15° last), and a three-level mesh study at α = 10°.
  - Convergence is stated per run: residual drop, and the CL and CD Cauchy test.
  - Long runs go in the background.
- **Geometry and far field.** Compare the recipe's closed-trailing-edge formula and 100-chord far field with TMR's
  airfoil and grid extent (both move CL and CD), and say how far they differ.
- **Comparison.**
  - CL and CD against TMR's SA results (code to code) and against the experiment TMR lists.
  - Cp at the three angles; Cf is optional.
  - Error figures carry the mesh study's uncertainty and the incompressible bias as context.
- **VALIDATION.md.** The case gets a new ID, V-7: the planned table's V-2 and V-3 clash with the finished V-2 and V-3.

## 5. Progress

- 2026-12-02 19:40 (session 23): facts 1-7 from a `solve prepare` probe; nothing run in SU2; this draft unreviewed;
  decisions A-C open. The probe's temp folder was removed.
- 2026-12-02 19:50: decision A made by the user, (a) (D-030). B and C open.
