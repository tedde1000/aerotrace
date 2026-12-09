# P13 — NACA 0012, 2-D RANS-SA, against the NASA Turbulence Modeling Resource

_Specification, reviewed by the advisor (session 23, 2026-12-02 19:55; section 6). Decisions A (amended by D-031), B and C made. TMR's facts
read on 2026-12-07 (section 2, facts 9-14). Evidence runs 2026-12-07 to 2026-12-08 03:55 (sections 4.2 and 5); the
result is VALIDATION.md's V-7._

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

**TMR's facts** (read 2026-12-07). NASA's host served a certificate for other hosts, so the pages were read from the
Internet Archive's capture of NASA's pages (2025-12-19). The AIAA working group's mirror (`tmbwg.github.io/turbmodels`)
matches them except for NASA's header and footer; the data files came from that mirror
(`Validation/reference/tmr-2dn00/README.md`).

9. **The case (2DN00).** "Essentially incompressible": TMR recommends M 0.15 in compressible codes, Re 6 million per
   chord, with boundary layers fully turbulent over most of the airfoil, and the inflow turbulence values reported.
   The quantities are CL against α, CD against CL, and Cp and Cf against x/c at 0, 10 and 15°.
10. **The airfoil.** TMR scales the NACA 0012 so that it closes with a sharp trailing edge at chord 1:
    y = ±0.594689181 [0.298222773 √x - 0.127125232 x - 0.357907906 x² + 0.291984971 x³ - 0.105174606 x⁴]. Its maximum
    thickness is about 11.894 %.
    - The recipe's default is a different shape: the closed-trailing-edge variant with -0.1036 x⁴ and 12 % thickness.
    - `profile 1` gives TMR's airfoil. With the defaults, the recipe's geometry is unchanged: the unrolled geometry is
      identical to the earlier recipe's.
11. **The far field.** TMR's grids put the far field almost 500 chords away; otherwise a point-vortex correction should
    be used. CFL3D's reference files state that its lift has that correction on. P13 uses `r_far` 500 with SU2's plain
    far field. The far field's remaining effect is not quantified here and is stated with the results.
12. **SA results.**
    - **Which codes.** Seven codes; the first six used the same 897x257 grid. They differ by at most 1 % in lift and
      4 % in drag, and TMR calls them "representative, but not truth".
    - **Conditions.** CFL3D and FUN3D used a free-stream ν̃/ν of 3. All are compressible codes at M 0.15, with "a very
      small influence of compressibility".
    - **Data files.** Only CFL3D's are given. Its file (CL, CD at 0, 10, 15°):
      - CL: -6.86e-6, 1.0909146672, 1.5460981214;
      - CD: 0.0081924676, 0.0123105447, 0.0212366472.
    - **The seven-code range:** CL 1.0891-1.1000 (10°) and 1.5446-1.5642 (15°); CD 0.00812-0.00830 (0°),
      0.01225-0.01245 (10°) and 0.02073-0.02159 (15°).
13. **SA against SA-noft2.** TMR says SA-noft2 "should yield essentially identical results for most problems of
    practical interest". That holds when the inflow ν̃ is large enough. SU2's default, SA without ft2 with ν̃/ν 3, is
    therefore kept: the core's config stays unchanged.
14. **Experiments.**
    - Ladson (NASA TM 4074; tripped, Re 6 million, M 0.15) is the most appropriate for forces.
    - Gregory & O'Reilly (R&M 3726; tripped, Re 2.88 million in the file, upper surface, digitized and approximate) is
      the better-resolved and more two-dimensional source for Cp.
    - Ladson et al.'s Cp (TM 100526) does not resolve the leading-edge peak well.
    - TMR warns that two-dimensional experiments are hard to achieve, particularly near stall.

## 3. Decisions

**A. How α ≠ 0 runs through the core's chain. Decided 2026-12-02 by the user: "Rotate the airfoil" (D-030).**
- Each angle has its own mesh, with the airfoil rotated nose-up by α about the quarter chord (0.25 c, 0). With X
  downstream and Y up, that is clockwise in the XY plane. The moment reference stays in place.
- The core's config is used unchanged at α = 0, byte for byte.
- One cross-check at α = 10° uses one mesh with the core's config changed in one line (`INC_VELOCITY_INIT` written in
  XY). It measures the confound of one mesh per angle (TMR rotates the freestream on one grid).
- Not chosen: 2-D support in the core. It stays open for later.

**Amended 2026-12-07 by the user: "Yes, use (b)" (D-031).**
- **The main result** is now the variant TMR uses and the app computes: one unrotated mesh per level, with the free
  stream turned by α (the cross-check's one-line change, `INC_VELOCITY_INIT` in XY).
- **Why.** In 3-D the app keeps the body fixed and turns the flow (checked on today's code). The two variants differ by
  far more than the mesh error (section 5).
- **What stays.** The (a) runs remain as a documented comparison.

**B. Reference data. Decided 2026-12-07 by the user: "Yes, all six".** CFL3D's SA CL/CD, Cp and Cf files, Ladson's
forces, Gregory & O'Reilly's Cp and Ladson et al.'s Cp: 95.6 KB, kept byte for byte in
`Validation/reference/tmr-2dn00/` with their URL, sizes and SHA-256.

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
- **Three mesh levels**, written before any evidence run.
  - **Spacings.** Every spacing is divided by 1.5 per level: the surface (`lc_af`), the edges (`lc_edge`), the far
    field (`lc_far`) and the first cell (`bl_first`).
  - **Boundary layer.** The growth ratio becomes 1.15^(1.5^±1), so the number of layers across the 0.02-chord boundary
    layer also grows by 1.5.
  - **Common to all three:** `profile 1`, `r_far 500`, `wall_name wall`, `bl_thick 0.02`, `npts 200`. `npts` is the
    geometry's definition, not a mesh size.
  - **Wall distance.** The first cell is about y+ 1.4, 0.9 and 0.6 (estimate; SU2's output decides).
  - **L2** is the recipe's default.

  | Level | `lc_af` | `lc_edge` | `lc_far` | `bl_first` | `bl_ratio` | `fan_n` | layers |
  |---|---|---|---|---|---|---|---|
  | L1 | 0.0075 | 0.0015 | 15 | 6e-06 | 1.2332 | 6 | about 32 |
  | L2 | 0.005 | 0.001 | 10 | 4e-06 | 1.1500 | 9 | about 47 |
  | L3 | 0.00333333 | 0.000666667 | 6.66667 | 2.66667e-06 | 1.0977 | 14 | about 71 |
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
  error figures. *Replaced 2026-12-07 by the convergence rule below.*
- **Convergence rule, changed 2026-12-07** (the spec change the advisor required, recorded before any converged run was
  compared with TMR).
  - **Why.** L1 at 10° with fixed CFL 10 ran to its 30,000-iteration limit. Its relative pressure residual fell
    steadily to -5.97 by 8,000 iterations, then stalled in a band between -4.7 and -6.3. Meanwhile CL has stayed at
    1.02350 to the fifth decimal since iteration 19,000: over the last 100 iterations CL changed by 1.8e-6 and CD by
    5.7e-7. The 8-order target can therefore never be met on these meshes, although the coefficients converge.
  - **The reason is the residual histories alone.** Unconverged comparisons with CFL3D had been seen earlier (see the
    disclosure in section 5).
  - **P13's iterative-convergence criterion** applies the app's default thresholds. It is not the core's verdict on
    the run, because no single case both produces such a run and passes it. A run is converged for P13 when all of
    these hold:
    1. the worst relative pressure residual over its last 1,000 iterations is at or below -4 (the app's default drop
       of 4 orders, measured over the band, not the last row);
    2. over its last 1,000 iterations CL varies by at most 1e-5 and CD by at most 1e-6;
    3. the remaining drift extrapolated from consecutive 1,000-iteration windows is at most 1e-4 in CL and 1e-5
       (0.1 count) in CD. A ratio of 1 or more fails, unless the last window's change is below 1e-7.
  - **Why those limits.** They lie about 50 times below the differences the study must resolve: the seven codes span
    about 0.011 in CL and 2 counts in CD at 10°.
  - **Kept beside it** in the report:
    - the core's own verdict with the run's targets (`status.json`);
    - the core's verdict with the app's default targets (`status-default.json`, from `solve status --case` with a
      4-order target). Checked on L1: the core calls that run "converged" (drop 6.29 orders; CL change 1.85e-6, CD
      5.66e-7 over 100 iterations).
  - **SU2 still stops on the 8-order target or the cap**, so the cap decides how long a stalled run lasts. The caps are
    fixed now, before running: 30,000 for L1 and L2 at 0° and 10° and for the cross-check, 40,000 at 15°, 60,000 for
    L3.
  - **The cap at 15° amended to 60,000, 2026-12-07 23:07** (session 23; decided by the session that leads P13, at this
    session's question). P13's criterion is unchanged. Recorded before any 15° number was compared with CFL3D.
    - **Why: the iterative decay alone.** (a) at L2 15° shrinks its CL change only about 0.54× per 5,000 iterations
      (CL 1.39706, 1.43514, 1.44471, 1.44984 at 5,000-20,000). That projects a last-1,000 span of about 9e-5 at
      40,000 against the 1e-5 limit; passing needs about 55,000-60,000.
    - **How.** The (b) run in flight, `L2-a15-b`, keeps its 40,000 cap and is judged as it ends. If it misses, 15°
      (b) is rerun as a new run (new name, cap 60,000, target 14), never extended or rescued. The (a) run at 15° is
      reported as it ends; a rerun of it is optional.
    - **Disclosure.** Before this change only unconverged 15° values of (a) had been seen: `L2-a15` at 16,514
      iterations (CL 1.44655, CD 0.017162; the leading session) and, in this session's monitoring, its history to
      24,734 iterations (CL 1.452579, CD 0.0166595). This session compared none of them with CFL3D and had seen no
      15° value of (b); the leading session reports none compared.
- **Order, and one deviation.**
  - L1 at 10° passed P13's criterion: worst residual -4.66; CL span 1.9e-6, CD 5.7e-7; no extrapolated drift. The core
    with the default targets called it "converged" too.
  - L3 at 10° (up to 60,000 iterations, about 6 hours) was started while L2 at 10° was still running (14,640
    iterations, residual -6.91 and falling, CL settling near 1.041). That is against the advisor's order to wait for
    L2's verdict, chosen to save wall time. If L2 shows a problem, L3 is stopped.
  - 0°, 15° and the cross-check wait for L2.
- **L2 at 10° converged** at iteration 20,478: the residual reached the original 8-order target, so the core's own
  verdict is "converged", and P13's criterion passes.
  - CL 1.041140 and CD 0.0081439, of which pressure 0.00196 and friction 0.00618.
  - y+ peaks at 3.0 and averages 0.98.
  - Against CFL3D: CL -4.6 % and CD -41.7 counts. Friction matches (0.00618 against 0.00619); pressure drag is 32 % of
    CFL3D's.
  - 0°, 15° and the cross-check then started on L2.
- **Diagnostics** (NOT evidence; both restarted from L2's converged solution on the same mesh, the config changed only
  in the lines stated):
  - **Where the gap is.** Integrated by region on TMR's airfoil, our Cp is weaker than CFL3D's along the whole chord on
    both surfaces: about 0.03-0.05 less suction above and 0.01-0.03 less pressure below. The trailing edge recovers less
    too (0.155 against 0.178 at x/c 0.995). The largest drag difference is mid-chord on the upper surface (-0.0032).
    Compressibility explains about a quarter of the mid-chord Cp difference, and less near the trailing edge.
  - **D1, no limiter.** It diverged within 17 iterations. Its first iteration moved CL to 1.0529 and CD to 0.010458,
    both toward CFL3D; that is a hint, not a result.
  - **D2, Venkatakrishnan with coefficient 1.0** instead of the default 0.05, 12,000 iterations.
    - **Result:** CL 1.06534, CD 0.012623, of which pressure 0.006367 and friction 0.006255.
    - **Against CFL3D:** CD +3.1 counts (+2.5 %, pressure drag now near CFL3D's 0.00612), CL -2.3 %. The default gave
      -42 counts and -4.6 % on the same mesh.
    - **Its convergence**, stated as it is: the absolute pressure residual fell from 10^-6.5 at the restart to 10^-8.06
      and stayed there (L2's own run reached 10^-11.9). CL still drifted 6.4e-5 over the last 1,000 iterations and CD
      3e-6. By P13's criterion it would not count as converged, which it doesn't need to as a diagnostic.
    - **What it suggests.** On this mesh, most of the drag gap and about half of the lift gap come from the default
      limiter coefficient. Changing the core's default is a decision for the user, outside P13. The evidence matrix
      stays on the core's unchanged config.
  - **D3, the same weaker limiter at 0°** (coefficient 1.0; restarted from L2 at 0°, the shared run, on its own mesh;
    12,000 iterations; ended 2026-12-07 23:06).
    - **Result:** CL 0.000006, CD 0.008106, of which pressure 0.001206 and friction 0.006900.
    - **The same mesh with the default coefficient** gave CD 0.007614 (pressure 0.000739, friction 0.006874). CFL3D
      gives 0.008192, of which pressure 0.001359 from its own Cp (4.5).
    - **So at 0°, where no frame question arises,** the default coefficient takes about 4.9 counts of drag, all of it
      pressure drag (against CFL3D: -5.8 counts with it, -0.9 with coefficient 1.0). Friction moves by 0.3 %.
    - **Its convergence**, as D2's: the absolute pressure residual fell from 10^-6.62 at the restart to 10^-7.85 and
      stayed there (L2 at 0° itself reached 10^-11.81). Over the last 1,000 iterations CL changed 1.4e-8 and CD 4.2e-7.
  - **Kept as records** in the evidence folder's `diagnostics/` (D1-D4, with a README; not read by `report`).
- **The cross-check reveals a large frame dependence** (L2 at 10°, still converging at 12,091 iterations).
  - **(b)**, one unrotated mesh with the free stream turned (the core's config with `INC_VELOCITY_INIT` in XY),
    reads CL 1.0753 and CD 0.01261.
  - **(a)**, the airfoil rotated in its own mesh (decision A), gave CL 1.0411 and CD 0.00814 on the same level with
    the same default limiter.
  - **(b) lands where D2 landed** (the weaker limiter on the rotated mesh), close to CFL3D.
  - **Likely mechanism (not proven).** SU2 limits the Cartesian velocity components one by one. That is not invariant
    under rotation, so turning the body instead of the flow changes how much the limiter dissipates.
  - **The app works like (b).** DECISIONS records that in 3-D "the domain is built in body axes, so with this core and
    recipe one mesh serves an α or β polar": the body stays fixed and the core turns the free stream (Z up). (b)'s one
    changed line is only that velocity mapped into the XY plane of a 2-D mesh.
  - **So decision A's main matrix (a) does not represent how the app computes.** Whether (b) should become P13's main
    result revisits the user's decision A (D-030) and is put to the user once (b) has converged.
  - L1 at 10° in (b) was started to give (b) a second mesh level for that decision.
  - **Checked on today's code.** `mesh prepare` of the tracer wing at α 0° and 10° gives a byte-identical `surface.stl`
    and `domain.geo`; only `mesh-inputs.json`, which embeds the case, differs. The 3-D app keeps the body fixed and
    turns the free stream.
  - **The L2 cross-check finished.** The core says converged: 8 orders at iteration 20,311. SU2 turned its forces by
    AOA, so CL and CD are wind-axis values, and its Cp self-check passes in that frame (Cp max 1.0051).
    - CL 1.07434 and CD 0.012588, of which pressure 0.006415 and friction 0.006173.
    - **P13's criterion fails it narrowly.** CL varied 1.24e-5 over the last 1,000 iterations, against the 1e-5 limit;
      the extrapolated remaining drift is 2.8e-5, which passes. SU2 stopped on the 8-order residual while CL still
      crept about 1.2e-5 per 1,000 iterations.
    - So it gets no error figures. Its iterative uncertainty, about 3e-5 in CL, is still a thousand times below the
      0.033 between (a) and (b).
- **Run rule, recorded 2026-12-07 before the in-flight runs end.**
  - A run that SU2 stops at 8 orders but that misses P13's span test is rerun, never rescued by changing the criterion.
  - Every new run sets `residualReduction` 14, unreachable, so the iteration cap decides. Its coefficients then settle
    for the whole cap before they are judged.
  - In flight with the 8-order target: L3 (a), L2 at 15° (a) and L1 at 10° (b). They are judged as they end.
- **The frame-versus-mesh test** (advisor; diagnostic, not evidence). (a) and (b) differ in mesh instance as well as in
  orientation. The L1 cross-check's unrotated mesh is rigidly rotated by 10° nose-up about the quarter chord, node by
  node, and run with the core's unchanged config at α 0.
  - A result like (a) means the scheme depends on the frame.
  - A result like (b) means the separately meshed rotated airfoil is at fault.
  - **Hypothesis under test.** The app's default limiter (Venkatakrishnan, coefficient 0.05) clips smooth extrema,
    which lowers the suction and the circulation and so the pressure drag. Per the advisor, this is recorded as a
    possible cause, not a finding.
  - **Result (D4, ended 2026-12-07 23:27): like (a).** The rotated mesh is the cross-check's own: its nodes keep
    their order and turn back onto the cross-check's within 1.2e-13. It ran its 30,000-iteration cap and passes P13's
    criterion (worst residual -4.73; CL span 2.0e-6 and CD 5.9e-7 over the last 1,000 iterations). At L1 and 10°:
    - (a), the airfoil rotated in its own mesh: CL 1.023497, CD 0.0083334 (pressure 0.002279, friction 0.006055);
    - D4, (b)'s mesh rigidly rotated, the flow along X: CL 1.022618, CD 0.0083293 (pressure 0.002274, friction
      0.006055);
    - (b), the same mesh unrotated, the flow turned: CL 1.066851, CD 0.0138999 (pressure 0.007841, friction 0.006059).
    - Against (a), D4 differs by -0.0009 in CL and -0.04 counts in CD; against (b), on the identical mesh, by -0.0442
      and -55.7 counts.
    - **So the scheme depends on the frame.** On one mesh the answer moves with the angle between the free stream and
      the Cartesian axes. The separately meshed airfoil of (a) is not the cause. Friction drag stays put; pressure drag
      and lift move.
    - **The mechanism stays a hypothesis.** The limiter is the likely part (D2, D3); that is not proven.
- **Outcomes of the (b) matrix and the 15° runs, judged 2026-12-08 01:20** (`report`, P13's criterion):
  - **L1 at 10° (b)**, `L1-a10-xcheck`, started with the 8-order target, never reached 8 orders. It ran to its 30,000
    cap and passes (worst residual -5.09): converged, the cap deciding as the run rule intends.
  - **L2 at 10° (b), the rerun** `L2-a10-b` (target 14, cap 30,000), passes (worst residual -9.15; CL span 5.6e-7).
    It reads CL 1.074310 and CD 0.0125884; the first run on the same mesh read 1.074339 and 0.0125880. The 3e-5 between
    them bounds that run's iterative error and any effect of the numbering.
  - **15°, both variants at the 40,000 cap: NOT converged**, as projected. (b) `L2-a15-b`: CL span 4.6e-5 and CD
    2.3e-6 over the last 1,000 iterations, extrapolated drift 3.1e-4 and 1.5e-5. (a) `L2-a15`: 4.9e-5, 2.5e-6, 3.3e-4
    and 1.7e-5. Under the amended cap both were rerun as new runs at 01:22: `L2-a15-b-60k` and `L2-a15-60k` (target
    14, cap 60,000).
  - **Mesh identity** (advisor). Gmsh's L2 meshes of the unrotated airfoil (`L2-a0`, `L2-a10-xcheck`, `L2-a10-b`,
    `L2-a15-b`) have identical point and element sets, to 1e-12; only the numbering, and so the SHA-256, differs. The
    (b) mesh study is therefore free of the mesh-instance scatter that V-2 found in 3-D.
- **Outcomes of the last runs, judged 2026-12-08 03:57** (`report`, P13's criterion; all runs ended 03:55):
  - **L3 at 10° (b)**, `L3-a10-b` (323,470 cells), passes at its 60,000 cap: worst residual -10.9; CL span 1.1e-8 and
    CD 2.4e-10 over the last 1,000 iterations.
  - **15° (b), the rerun** `L2-a15-b-60k`, passes at its 60,000 cap: worst residual -8.67; CL span 2.4e-6, CD 1.1e-7;
    extrapolated drift 1.6e-5 and 7.7e-7.
  - **15° (a), the rerun** `L2-a15-60k`, passes too: worst residual -8.64; CL span 2.6e-6, CD 1.3e-7; drift 1.8e-5
    and 8.7e-7.
  - **The 15° (b) rerun's mesh is another instance** (advisor). Gmsh meshes with 4 threads (`-nt 4` in `gmsh.log`),
    and this run's mesh has one point and two triangles more (84,668 points, 144,222 cells). Its points match the
    shared mesh's everywhere within 163 chords of the airfoil, the quadrilateral layer included; about 4,000 of them
    differ, all between 163 and 494 chords away. Bound: `L2-a15-b`, NOT converged, on the shared mesh, differs from
    it by 2.7e-4 in CL and 0.13 counts in CD, inside that run's extrapolated leftover drift (3.1e-4 and 0.15 counts).
    The 10° mesh study is untouched: its L2 run uses the shared mesh.
  - **The 15° mesh study, 2026-12-09** (the limiter study's stage 2 with this setup; caps 60,000, 60,000 and 120,000,
    fixed before it ran). L1, L2 and L3 at 15° in (b) all pass at their caps:
    - worst residual −9.64, −8.67 and −10.46;
    - CL spans 2.3e-7, 2.4e-6 and 3.7e-8;
    - CD spans 1.9e-8, 1.1e-7 and 1.5e-9.

    Its L2 run uses the shared mesh. It differs from the rerun on the other instance by 1.4e-8 in CL and 4.7e-9 in CD.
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
- **Matrix** (since D-031: variant (b) is the main result; (a) is kept as a comparison at L1 and L2 at 10° and L2 at 15°;
  0° is shared):
  - α = 0, 10 and 15° on L2, with 15° last;
  - the mesh study, L1, L2 and L3, at α = 10°;
  - the decision A cross-check at α = 10°. For it, SU2's log shows which angle and force axes the incompressible
    solver uses; `AOA` is not assumed to drive them.
- **Convergence, per run:** the residual orders reached, the core's verdict, and CL's and CD's change over the last
  100 iterations.
- **Long runs** go in the background.

### 4.5 Error figures (fixed before seeing results)
- **Reference** (facts 11-14):
  - CL, CD, Cp and Cf against CFL3D (the 897x257 grid, point-vortex far field), the code TMR gives data for;
  - whether CL and CD fall inside the seven-code range;
  - CL and CD against Ladson (tripped, Re 6 million);
  - Cp against Gregory & O'Reilly (Re 2.88 million, upper surface).
- **CL.** The error is CL - CL_ref; at 10° and 15° it is also given in percent. At α = 0 CL is reported as an
  absolute value: the reference is 0, so it doubles as a symmetry check.
- **CD.** The error is CD - CD_ref in counts (1 count = 1e-4), and also in percent.
- **Discretization uncertainty.**
  - It is the spread between L1, L2 and L3 at α = 10°.
  - Richardson extrapolation is used only if the three levels change monotonically.
  - 0° and 15° borrow the 10° figure.
  - **Added 2026-12-08, with the results known** (P13's side session). The uncertainty figure stays the spread.
    - The mesh study's change from L2 to L3.
    - Its Richardson value with the formal order 2, beside the observed one.
    - L3's comparison with the references.
    - The local Mach number round CFL3D's suction peak, as context.
  - **Added 2026-12-09, with the results known** (P13's side session): the 15° mesh study, with the same columns as at
    10°. It gives 15° its own spread, reported beside the borrowed 10° figure, which stays the registered one. It ran
    in the limiter study's stage 2 with this specification's setup (`limiter-default.md`, section 7). `study` and
    `wall` read it; `wall` reproduces `report`'s measures exactly on V-7's own runs.
- **Cp.**
  - It is compared point by point against x/c in the airfoil's own axes.
  - The tool checks itself: its Cp, integrated along the wall, must reproduce SU2's pressure part of the force
    (`forces_breakdown.dat`). This is a documented calculation.
  - Normalisation: SU2's `Pressure_Coefficient` with `INC_NONDIM= INITIAL_VALUES` should be (p - p∞)/(½ ρ∞ V∞²). That
    is confirmed from SU2's output before use.
  - **The stagnation check** (advisor, 2026-12-07). The integral check cannot see a constant offset in Cp, because it
    cancels round the contour, so the wall's maximum Cp must also be 1 ± 0.02 (incompressible stagnation). CFL3D's
    maximum is shown beside it; compressibility at M 0.15 should put it near 1 + M²/4 = 1.0056.
- **Cf, its measures fixed 2026-12-08** (P13's side session). This list named Cf, but the tool had no Cf comparison
  until then.
  - **When.** The measures and the self-check were written at 03:40-03:43. The two 15° reruns had ended; L3 was still
    running (it ended at 03:55). The 0° and 10° results on L1 and L2 were known, and no 15° value had been compared
    with CFL3D.
  - **Three details came later.**
    - The trailing-edge vertex was left out of the reversed-flow search after L2 at 0° showed a spurious sign there,
      and after (b)'s 15° Cf near the trailing edge had been on screen.
    - The percent column was added after the first full report, with every result known.
    - So was the RMS from x/c 0.05.
  - **What is compared.** CFL3D gives Cf on the upper surface only. Ours is SU2's wall Cf vector turned into the
    airfoil's axes and taken along TMR's surface tangent, nose to trailing edge, so reversed flow reads negative, as in
    CFL3D's file.
    - It is compared at CFL3D's x/c up to 0.99: the RMS, the RMS from x/c 0.05 on, and the largest difference and
      where it lies.
    - The signed mean over 0.05 < x/c < 0.9 is also given in percent of CFL3D's mean there.
    - Reversed flow is looked for beyond x/c 0.5, the trailing-edge vertex left out (no tangent at a sharp corner).
    - The same "where" and "mean over 0.05-0.9" were added to the Cp comparisons; their RMS and largest values are
      unchanged.
  - **Self-check, and a tolerance changed after a failure was seen.** SU2's wall Cf vectors, integrated along the
    wall, must reproduce its friction drag within 1 %. As first written, the check also required the friction part of
    CL within 1 % (or 1e-5).
    - **The failure.** That part failed on (a)'s L2 run at 10°: 0.000105 from Cf against SU2's 0.000175. (b)'s L2 run
      gave 0.000107 against 0.000098.
    - **The same at 15°.** Under the first tolerance both 15° runs fail too: (a) 0.000585 against 0.000647, and (b)
      0.000594 against 0.000580.
    - **The change.** The CL part was dropped from the test; both numbers are still reported per run.
    - **What was measured.** The friction lift integrated from Cf is the same in both frames; SU2's is not.
    - **The hypothesis.** SU2's friction force also holds the wall-normal viscous stress, which Cf leaves out by
      definition. That this stress makes the difference is a hypothesis.
    - Friction drag from Cf matches SU2's within 0.4 % on every run.
- **Verdict gate.** A run counts only if it is converged. A run that is not converged is shown as "NOT converged"
  with its numbers and gets no error figure. If any level at 10° is not converged, the mesh study is void. The tool
  applies this rule itself.
  - *Consistency fix, 2026-12-07 (session 23, before any (b) run with target 14 was judged).* "Converged" means P13's
    iterative-convergence criterion (4.2), which the tool applies (`p13_criterion`). This line first named the core's
    `"state": "converged"`. That was overtaken by 4.2's rule change, and with the run rule's target 14 the core says
    `maxIterations` for every new run. The core's two verdicts (with the run's targets and with the app's default
    targets) are shown beside P13's per run.
- **Where the report lives.** The evidence folder is git-ignored (`.gitignore`: `/Validation/runs/`), so it is
  mirrored to the T7 but not versioned. The report and plots are therefore also copied to the tracked
  `Documentation/reports/validation-naca0012/`, and V-7's numbers go into VALIDATION.md as text.
- **Context.** The incompressible bias (fact 6) is stated with the figures, not applied.
- **VALIDATION.md.** The case gets a new ID, V-7: the planned table's V-2 and V-3 clash with the finished V-2 and V-3.

## 5. Progress

- 2026-12-02 19:40 (session 23): facts 1-7 from a `solve prepare` probe; no SU2 run; the probe's temp folder removed.
- 19:50: decision A made by the user (D-030).
- 19:55: the advisor's review applied (section 6). Decision C made by the user; B open.
- 2026-12-07: TMR's pages read (facts 9-14); decision B made, six files downloaded.
  - The recipe gained `profile`, `alpha_deg` and `wall_name`. Its defaults are unchanged (identical unrolled geometry).
  - With TMR's profile at α = 10° the trailing edge lies at (0.988606, -0.130236) and the leading edge at
    (0.003798, 0.043412), as computed.
  - The mesh has 144,136 cells, `wall` and `farfield`, Gmsh 4.15.2.
- 2026-12-07, the probe (4.3): α = 0, L2, 300 iterations, not evidence.
  - **What runs.** SU2 ran from the primary with no DeepGuard block. Its log gives Mach 0.149923 and Reynolds 6e+06,
    and the core's `case derived` gives Mach 0.15 and Re 6,000,000.
  - **Speed.** About 0.17 s per iteration on L2 alone, and 0.07-0.21 s with three runs in parallel.
  - **What the core refuses on 2-D output**, which confirms fact 7:
    - `solve forces` stops, because a 2-D `forces_breakdown.dat` has no CSF total;
    - the `results` commands say a two-dimensional run "is not supported".
    - `solve status` works.
  - **The driver's readers.** The Cp integral reproduced SU2's pressure CL and CD exactly (0.000204 and -0.007962).
    y+ on L2 was 1.32 at most, 1.17 on average.
  - **First stagnation reading.** The probe's maximum Cp was 0.975. Its pressure field had not settled, so this is
    judged on converged runs.
- 2026-12-07: evidence runs L2 at 10°, L1 at 10° and L2 at 0° started (commit `eed8329`) with the app's default
  numerics, then stopped before any evidence was copied. With Venkatakrishnan's limiter the residual stalled:
  - **L1 at 10°.** After about 2,000 iterations the relative pressure residual swung between -4.0 and -6.7 with no
    trend, and the adaptive CFL kept dropping to its minimum of 5. CL and CD were still settling slowly (CL 1.0236,
    CD 0.00833 at 4,792 iterations; over the last 200, CL varied 1.8e-5 and CD 1.1e-6).
  - **The other two.** L2 at 10° was at -4.90 after 2,369 iterations, and L2 at 0° at -5.55 after 1,803.
  - **What it would have meant.** With an 8-order target these runs would have ended "NOT converged" at the iteration
    limit.
  - **The change.** Section 4.2's first change, `limiter: none`, is applied to every run of the matrix and recorded
    in each `run.json` as a difference from the defaults. All three were restarted with it.
  - **Result: all three diverged within 15-24 iterations** ("SU2 has diverged (Residual > 10^20 detected)"; the core's
    verdict was "diverged", no usable results). They are kept, filed under `attempts/` in the evidence folder, outside
    the matrix the report reads.
  - **Why the start CFL matters.** The core writes the adaptive CFL range as (0.5, 1.2, cfl/2, max), so the case's own
    `cfl` sets both the starting CFL and the floor. Two probes (not evidence) tested L1 at 10° without a limiter from
    CFL 1 and from CFL 2.5: both diverged, at iterations 31 and 24. Without a limiter there is no working setting on
    these meshes.
  - **What the no-limiter runs showed, and what they didn't.** They never ran long enough to say anything about the
    stall (advisor). The stall did coincide with the adaptive CFL bouncing between 5 and about 50. The next probes, also
    not evidence, keep the default limiter on L1 at 10° with the CFL fixed (`cflAdaptive: false`, a case option, so
    the config stays the core's) at 10 and at 25, for 4,000 iterations each.
  - **The stalled runs' histories are gone.** The restarts reused their temp folders, so the driver deleted them. The
    figures above are the only record of the stall. The driver now gives every attempt its own temp folder (name plus
    timestamp).
  - **Disclosure.** Before any change to the convergence rule, unconverged CL, CD and Cp of the stalled L1 run had been
    compared with CFL3D (the observation below). Any rule change is motivated by the residual histories alone.
  - **The fixed-CFL probes** (L1 at 10°, default limiter, 4,000 iterations):
    - **CFL 10.** The residual fell steadily, about 0.85 orders per 1,000 iterations: -2.17, -3.23, -4.14 and -4.97 at
      1,000, 2,000, 3,000 and 3,999. There was no stall, and CL was still settling (1.0348, falling slowly from a
      peak of 1.0366).
    - **CFL 25.** It reached -4.76 by 1,000 iterations, then hovered between -4.7 and -5.5 and drifted back up (-5.26
      at 3,460). That is the stall of the adaptive run, whose CFL had climbed to about 50. CL was 1.0244, as in the
      stopped adaptive run.
  - **The choice.** The stall comes with high CFL, not with the limiter, so every run of the matrix uses
    `cflAdaptive: false` and `cfl` 10 with the default Venkatakrishnan limiter. Both are case options and are recorded
    in each `run.json`. The 8-order rule and the core's verdict stand.
    - Whether L1 really reaches 8 orders at CFL 10 is shown by the L1 evidence run itself. If it stalls, the rule
      changes as the advisor listed.
    - The order stays: L1 and L2 at 10° first, the rest only after L2 has converged.
- **Observation from the stopped runs** (unconverged, not evidence; to be checked on converged runs).
  - **Friction drag** on L1 at 10° matched CFL3D's: 0.00607 against 0.00619.
  - **Pressure drag** was about 38 % of CFL3D's (0.0023 against 0.0061), and CL about 6 % low.
  - **The cause looks like lift level.** Our Cp was a few percent weaker along the whole chord, which points to a
    deficit in lift level rather than in drag.
  - **Why drag is sensitive.** Pressure drag is a small remainder of terms about ten times its size (leading-edge
    suction against mid-chord pressure).
  - **The integrations agree.** On the mesh polyline and on TMR's analytic airfoil they gave the same numbers. The wall
    nodes lie on TMR's curve within 1.6e-8 chord. CFL3D's own Cp, integrated the same way, gives its CL 1.0909 and a
    pressure CD of 0.00612.
- **Next steps of 2026-12-02, all done by 2026-12-08:**
  1. Read TMR's pages and ask for decision B.
  2. Make the recipe tunables (4.1) and run Gmsh once.
  3. Run the probe (4.3).
  4. Write the mesh levels, then the evidence matrix (4.4).
- **2026-12-08 03:55: every evidence run has ended.** The outcomes are in 4.2, and the result is VALIDATION.md's V-7.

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

**The results' review, 2026-12-08** (P13's side session). 40 % of the 5-hour window was left, under CLAUDE.md's 50 %
for a review workflow, so none ran. The advisor reviewed the results twice instead. What it changed:
- **The mesh study.** It is set against this specification's spread. Richardson is shown as an estimate, because its
  observed orders exceed 2, with the formal order beside it.
- **The assessment.** L2's +2.8 counts at 10° is called a crossing, and the assessment is rewritten from L3.
- **15°.** It is stated without a cause, with three facts beside it. A 15° mesh study is listed for the user.
- **The 15° rerun's other mesh instance** was found and bounded (4.2).
- **The records in 4.5** now give the timing of the Cf measures, the tolerance change and the later additions.
- **The limiter statements** are scoped to flow along a mesh axis.

**The 15° extension's review, 2026-12-09** (P13's side session). The weekly limit stood at 79 % and the 5-hour window
at 45 %. CLAUDE.md's 50 % condition was met, but no review workflow ran: the advisor advised keeping the weekly budget
for the tilt conversion's remaining steps. The user was told and answered "Do what you recommend." The advisor reviewed the plan and the result. What it
changed:
- **Every new number comes from the tool.** `study` gained the order-2 extrapolation and the figures against CFL3D,
  additions only. The wall measures come from the new `wall` subcommand; `wallcheck` holds its code to `report.json`
  on all of V-7's runs.
- **The L2 coincidence was checked.** The study's L2 run and V-7's rerun, on two mesh instances, agree to 1.4e-8 in CL;
  they are not bit-identical.
- **Statements the new runs contradict** were changed: friction "within about 1 % everywhere", "no mesh study at 15°".
- **L3 is called not mesh-converged at 15°,** and Richardson stays an estimate. The claim that orders near 2 show the
  asymptotic range was dropped.
- **Times.** The limiter report's section 9 had wrong times; a dated correction there gives them from the commits and
  files.
- **A rounding slip** in the 10° order-2 ΔCL (−0.0135 for −0.01356) was corrected to −0.0136.
