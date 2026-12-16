# AEROTRACE — Validation

What has actually been run, against what, and how far the numbers can be trusted.
Nothing here is a claim of research-grade accuracy. Every entry states its limits.

Status legend: ✅ run and assessed · 🚧 partly done · ⬜ planned.

## V-10 — Laminar flat plate against Blasius (2-D, the app's laminar numerics) ⚠️ (2026-12-09)

**Purpose.** P14 Part A, registered before any run: `Documentation/reports/validation-p14.md` (sections 3 and 9;
reviewed by two independent reviewers and amended before any run). Report: `Documentation/reports/validation-p14/`
(`report.md`, `report.json`). Evidence: `Validation/runs/p14-2026-12-09/` (git-ignored). Tool:
`Validation/tools/p14_validation.py`. Also the independent check of the limiter default that D-033 kept.

**Setup.**
- A zero-thickness plate, 3 m long, wetted on both sides, at α 0 in an all-far-field rectangle (x −10 to 13 m,
  y ±10 m). Re 1e5 per metre (30 m/s, manual viscosity), so Re_x 1e4 to 8e4 over the judged window x = 0.1-0.8 m.
- The core's laminar config **as written**: `INC_NAVIER_STOKES`, FDS with MUSCL, Green-Gauss gradients,
  Venkatakrishnan with K 0.05; CLI `aerotrace` `32e344ed…`, `libAeroCore` `db99af77…`, SU2 8.6.0 `1bb05d4f…`.
- Three nested structured meshes written by the tool, r = 2: L1 15,360, L2 61,440, L3 245,760 quadrilaterals (12, 24
  and 48 cells inside δ99 at x = 0.1 m). Each level ran with the default limiter (A) and with none (N); L2 also ran with
  every outer distance doubled (D).
- **Reference:** Blasius from the tool's own RK4 solve, f''(0) = 0.3320573362 (Boyd, SIAM Review 50(4), 2008:
  0.33205733621519630), so Cf = 0.664115/√Re_x.
- **What Blasius leaves out:** a finite plate's displacement interaction lifts Cf. Estimated before the runs at +0.14 to
  +0.39 % over the window (`Validation/tools/p14_displacement_estimate.py`, three wake models), and larger near the
  trailing edge. The 3 m length keeps the trailing edge far from the window.

**Convergence and self-checks.** All seven runs converged (spec 3.5). The L1 runs stopped at the residual target
(4,589 and 12,342 iterations); L2 and L3 ran to their caps (40,000 and 80,000; 0.7 to 4.8 hours) with CD constant to
ten digits over the last 1,000. Every self-check passed: the sides found by count; upper and lower Cf identical; Cf
integrated along both sides reproduces SU2's CD within 4e-9. The core's own verdict says "maxIterations" for every run;
it is not used here (spec fact 3), and for A-L1 and N-L1 it is wrong (D-036; the assessment below).

**Results** (Cf against Blasius over x = 0.1-0.8 m on the upper side; the profile is u/U against f'(η) at x = 0.515 m,
η ≤ 8):

| Run | Cells | Cf RMS error | largest | mean | profile, largest \|Δu/U\| |
|---|---|---|---|---|---|
| A-L1 | 15,360 | 0.217 % | 0.367 % | +0.192 % | 0.0053 |
| A-L2 | 61,440 | 0.267 % | 0.377 % | +0.262 % | 0.0028 |
| **A-L3** | 245,760 | **0.316 %** | **0.411 %** | +0.314 % | **0.0023** |
| N-L1 | 15,360 | 0.298 % | 0.424 % | −0.289 % | 0.0044 |
| N-L2 | 61,440 | 0.193 % | 0.285 % | +0.189 % | 0.0029 |
| N-L3 | 245,760 | 0.306 % | 0.395 % | +0.305 % | 0.0023 |
| D-L2 (domain ×2) | 71,482 | 0.252 % | 0.359 % | +0.247 % | 0.0027 |

**Stations** (Cf error against Blasius on L1, L2, L3):

| x (m) | A (default limiter) | its order | N (no limiter) | its order, extrapolated |
|---|---|---|---|---|
| 0.152 | +0.093, +0.216, +0.287 % | 0.79 (valid), extrapolated +0.39 % | −0.356, +0.158, +0.282 % | 2.06, +0.32 % |
| 0.310 | +0.211, +0.257, +0.301 % | 0.05 (not valid) | −0.279, +0.179, +0.289 % | 2.05, +0.32 % |
| 0.515 | +0.289, +0.306, +0.339 % | −1.06 (not valid) | −0.222, +0.218, +0.325 % | 2.04, +0.36 % |
| 0.753 | +0.367, +0.370, +0.400 % | −3.48 (not valid) | −0.156, +0.278, +0.384 % | 2.04, +0.42 % |

**The limiter default (spec 3.7).** The paired difference RMS (Cf_A − Cf_N)/Cf_Blasius is 0.48 % on L1, 0.075 % on
L2 and **0.011 % on L3**, fading about 6.5 times per level: **K 0.05 costs no accuracy on the plate** by the registered
rule (0.5 %). On L1's resolution it is 0.5 %. The plate's flow runs along the mesh axes, so it says nothing about
D-033's frame dependence.

**Other figures, reported only.** Domain: doubling every outer distance changes Cf by 0.015 % RMS. Total drag on L3:
1.0032 (A) and 1.0013 (N) times Blasius' integral over both sides; the leading and trailing edges are not modelled by
that integral. Beyond the window (0.8-2.0 m), Cf lies +0.68 % above Blasius on L3, growing toward the trailing edge as
the displacement estimate expects. The normal velocity at the boundary layer's edge is 0.2 % below Blasius' 0.8604.

**Verdict ⚠️, by the rule fixed before the runs** (spec 3.6). L3's RMS error (0.316 % ≤ 1 %), its largest error
(0.411 % ≤ 2 %) and the profile (0.0023 ≤ 0.01) pass. The mesh study does not: only 1 of the 4 stations has a valid
order in the A runs (3 are needed).

**Assessment.**
- **The likely reason, an interpretation.** The limiter-free runs converge at order 2.0 at every station, to values
  0.32 to 0.42 % above Blasius: the sign and size of the finite-plate effect estimated before the runs. The A runs lie
  within 0.02 % of them on L3. The A runs' irregular orders then come from the limiter's own contribution, which fades
  faster than second order, mixed with the scheme's error. On this reading the numerical error of A-L3 is about 0.02 to
  0.035 % (A-L3 against N's extrapolated values), and most of the 0.32 % difference from Blasius is physics that Blasius
  leaves out. That is consistent with the evidence, not proven: the displacement estimate is an order-of-magnitude
  model.
- **What the app can claim.** Laminar skin friction from the app's numerics on a well-resolved structured mesh is within
  about half a percent of the boundary-layer reference. That covers 12 or more cells across the boundary layer and
  aspect ratios as here. Nothing here measures the app's own tetrahedral meshes without prism layers (V-5).
- **The core's verdicts on this case: two causes, not one** (corrected 2026-12-14; the first reading blamed both on
  the machine-zero start):
  - "diverged" on the probe: the first residual is machine zero, because the free stream already solves the equations
    on a zero-thickness plate. Only zero-thickness bodies. D-035, pull request 1.
  - "maxIterations" on the seven runs: right for the five that ran to their caps (0.11 to 0.47 orders short of the
    target; they pass only 3.5's cap branch, which the core does not have). Wrong for A-L1 and N-L1, which SU2
    stopped at its target: SU2's test reads the row before the one it writes last, and the core read only the last
    row (−9.973 and −9.986). Any body can be affected. D-036, pull request 5. The report's "Core" column keeps the
    verdicts recorded on 2026-12-09 (evidence, not regenerated); the new core's verdicts on these runs are checked on
    the T7 before pull request 5 merges.
- **Independent check:** pending. One agent recomputes these numbers from the evidence; its outcome will be added here.

## V-9 — Tilt as flow angle: a rotation in placement equals the same attitude through α and β (3-D inviscid, verification) ✅ (2026-12-09)

**Purpose.** Step 4 of `Documentation/reports/tilt-as-flow-angle.md` (D-032): with real SU2 on one kept mesh, a
rotation in placement must compute and report like the same attitude given by α and β. Script: `Scripts/tilt-e2e.sh`
(through the CLI, 54 s). Evidence: `Validation/runs/tilt-e2e-2026-12-09/` (git-ignored: `summary.json`,
`console.txt`, every case and run; the kept meshes are in `mesh0/` and `mesht/`, and the runs' `mesh.su2` are links
into the temp folder; `regression-cli-e2e/` holds the zero-rotation regression below).

**Setup.** The draft wing (`Validation/runs/gmsh-dev/wing.stl`), inviscid, the default case with a residual target of
8 orders; one kept mesh per body (two Gmsh runs: pair 3's translation moves the model frame). Tolerances: 2e-6 for
breakdown values (6 decimals); 1e-9 of the force or moment vector's size for history and status values (10
significant digits); 1e-6 of each field's range for VTU values (single precision; a field constant everywhere
against its magnitude); CL/CD by propagating the 2e-6 on CL and CD.

**Results.** 54 of 54 checks pass. The six runs of the three pairs converged to 8 orders (75 to 92 iterations).
1. **Pitch pair**, rotation (0, 5, 0) at α 0 (A) against α 5 (B):
   - `surface.stl` and `domain.geo` byte-identical; the configs identical apart from comment lines; SU2's
     `history.csv` (apart from its time columns) and `forces_breakdown.dat` identical;
   - reported CL 0.283609 (A, recomputed: 0.2836083), CD −0.012542 (A: −0.0125416), CSF, CFy and CMy within 2e-6;
     CL/CD −22.6135 against −22.6133 (propagated tolerance 0.0038); the status values within 2.8e-10;
   - A's CFx, CFz, CMx and CMz equal B's turned by Ry(5°) within 2e-6.
2. **Pitch-and-yaw pair, the oracle for the projection rule**, rotation (0, 8, 6) at α = β = 0 against α 8, β −6
   (rotation 0): reported CL 0.445184, CD 0.019733 and CSF 0.0010825, equal to the last digit in the forces and in the
   status. On SU2's own axes B has CD 0.019731 and CSF 0.001103: the old pass-through would have reported a CSF 1.9 %
   off. The moment components differ, as they should: each run reports them on its own case's wind axes.
3. **General rotation**, R = Rz(20°)·Ry(10°)·Rx(15°) about t = (0.3, −0.2, 0.1) m with α −10.6276° and β 19.6835°,
   so the mesh sees +X, and a manual moment origin mapped by W, against the zero-attitude baseline at the same
   translation:
   - forces and moments, from the breakdown and from the history's last row, equal the baseline's turned by R (worst
     1.7e-18), and the drag along the free stream equals the baseline's;
   - two probes, in the wake and above the wing, give every field equal to the baseline's with vectors turned by R,
     within 1e-6 of the range (worst 4.7e-8). Fields derived from velocity gradients are reported, not judged.
4. **A rotated laminar run**, stopped at its 25-iteration cap (not converged; it is there only for its files), opens
   with its record: `results info` lists 29 fields, SU2's Vorticity and the skin friction among them, and a probe
   answers.

**The zero-rotation regression.** `Scripts/cli-e2e.sh` passes 19 of 19, the 1e-5 cross-check of the core's integration
against SU2 included. B's CL here (0.2836; 0.2760 in an earlier run of the script) and the regression's two fresh
meshes (0.2845 and 0.3013) lie inside D-020's 10 % band around V-2's 0.2975. Solved again at 8 orders, the
regression's meshes give the same CL to all six decimals, so the residual target plays no part: the spread is Gmsh's
mesh-to-mesh scatter (V-2).

**Verdict.** ✅ for what it tests: the conversion is exact to the precision of SU2's files, and one attitude now has
one set of coefficients however it is given. It buys agreement, not correctness: on this coarse inviscid mesh the
drag keeps the wrong sign (V-2), and α's own answer still depends on the flow's angle to the mesh axes (V-8).

## V-8 — Frame dependence and the limiter coefficient (2-D RANS-SA, verification) ⚠️ (2026-12-08)

**Purpose.** Whether the answer depends on how the flow meets the mesh axes, and whether SU2's Venkatakrishnan
coefficient K cures it. The study was registered before any run, with gates that use no reference value
(`Documentation/reports/limiter-default.md`; D-032, D-033). Report: `Documentation/reports/limiter-default/`
(`selection.md`, `study.md`). Evidence: `Validation/runs/limiter-study-2026-12-08/` (git-ignored).

**Setup.** V-7's L1 mesh at α 10°, P13's numerics and criterion, K 0.05, 0.1, 0.3 and 1.0. Four frames of one
physical case:
- (r): the mesh turned 10° nose-up, the flow along X;
- (b): the mesh unturned, the flow at 10°;
- (t45): the mesh turned 35° nose-down, the flow at 45°;
- (q90), at 0.05: the mesh turned 90°, the flow at −80°.

**Results.** All 13 runs pass P13's criterion.

| K | CL (r) | CL (b) | CL (t45) | CD (r) | CD (b) | CD (t45) | Nodes with Cp_t > 1.05 (b) |
|---|---|---|---|---|---|---|---|
| 0.05 | 1.0226 | 1.0669 | 1.0799 | 0.00833 | 0.01390 | 0.01911 | 0 |
| 0.1 | 1.0158 | 1.0593 | 1.0810 | 0.00744 | 0.01355 | 0.02006 | 0 |
| 0.3 | 1.0319 | 1.0509 | 1.0556 | 0.01009 | 0.01284 | 0.01720 | 124 |
| 1.0 | 1.0461 | 1.0503 | 1.0378 | 0.01062 | 0.01119 | 0.01680 | 183 |

- **Quarter turns are exact.** (q90) reproduces (b) with ΔCL = ΔCD = 0, and the K 0.05 runs reproduce V-7's
  `L1-a10-xcheck` and D4 bit for bit.
- **Other turns are not.** On L1 at 0.05, CD ranges from 83 to 191 counts over the three frames, all of the spread in
  pressure drag (friction stays within 0.1 count). At 1.0, (b) and (r) come within 6 counts, but (t45) is still 62
  counts higher.
- **Larger K overshoots.** At 0.3 and 1.0, up to 184 of 37,957 nodes exceed the free stream's total pressure by more
  than 5 %, against at most 7 at 0.05 (0 in (b) and (r)). That is non-physical, and it failed the registered cost
  gate.

**Assessment.**
- **On L1 the answer depends on the flow's angle to the mesh axes** by far more than V-7's L1-to-L3 change, and no
  coefficient tried removes it. The default stays 0.05 (D-033).
- **The pattern is consistent with SU2's component-wise limiting of the velocity;** the cause is not shown.
- **α's own answer moves with that angle too:** pressure drag is 23, 78 and 130 counts with the flow at 0°, 10° and 45°
  to the axes. A tilt converted into a flow angle (D-032) agrees with the same α, but neither is free of the effect.
- **Shrinking with refinement is only suggested:** the remeshed pair (a) against (b) differs by 56 counts on L1 and 44
  on L2 at 10°.
- **Scope:** measured in 2-D RANS. The app's default physics shows it too: on the tracer wing's draft mesh at α 5°,
  inviscid, the flow turned 5° and the mesh turned 5° differ by 1.26 % in CL (0.29315 against 0.28945). Both runs
  pass P13's criterion (`g4/g4.md`).

## V-7 — NACA 0012, 2-D RANS-SA, against NASA TMR's 2DN00 case ✅ (2026-12-08)

**Purpose.** The first viscous validation: the core's RANS-SA chain against a published reference, with the error
figures fixed before any result (specification `Documentation/reports/validation-naca0012.md`, section 4.5). Added on
2026-12-08 with the results known, and dated there:
- the Cf measures;
- the mesh study's L2-to-L3 and order-2 columns;
- the L3 row against the references;
- the local Mach numbers.

Added on 2026-12-09, with the results known: **the 15° mesh study.** L1, L2 and L3 at 15° ran in the limiter study's
stage 2 (V-8) with V-7's setup. `p13_naca0012.py study` and `wall` read them as `report` reads V-7's runs; `wall`
reproduces `report.json` exactly on V-7's own runs (`Documentation/reports/limiter-default/study.md` and `wall.md`).

**Case.** TMR's 2DN00: the NACA 0012 with TMR's sharp trailing edge (11.894 % thick), M 0.15, Re 6 million per chord,
α = 0, 10 and 15°.
- **Solver.** The core's own SU2 config: SU2 8.6.0, `INC_RANS`, SA without ft2, free-stream ν̃/ν 3, FDS with MUSCL
  and the default Venkatakrishnan limiter (coefficient 0.05). Besides the case itself (RANS-SA, the fluid, the
  reference values), two numerics options differ from the app's defaults: the CFL is fixed at 10 (the adaptive CFL
  stalled), and the residual target is 14 orders, unreachable, so the iteration cap decides (the first runs used 8).
- **Meshes.** `Validation/tracer/naca0012_2d.geo`: a quadrilateral boundary layer (y+ about 1), triangles outside, the
  far field 500 chords away. Three levels, each spacing divided by 1.5: L1 64,706 cells, L2 144,220, L3 323,470.
  - The unrotated L2 meshes are one mesh with different numbering, except the 15° rerun's. Gmsh meshes with 4
    threads, and that instance differs only beyond 163 chords from the airfoil (one point and two triangles more).
  - The unconverged 15° run on the shared mesh differs from the rerun by 2.7e-4 in CL and 0.13 counts in CD, inside
    its own leftover drift.
- **Variant (b), the main result (D-031).** One unrotated mesh, the free stream turned by α: how the app computes in
  3-D. The core's config changes in one line (`INC_VELOCITY_INIT` written in XY).
- **What is read.** SU2's own `history.csv`, `forces_breakdown.dat` and `surface_flow.vtu`, by
  `Validation/tools/p13_naca0012.py` (the core refuses 2-D output in `solve forces` and `results`). Report and plots:
  `Documentation/reports/validation-naca0012/`. Evidence: `Validation/runs/p13-naca0012-2026-12-07/` (git-ignored).
- **References** (`Validation/reference/tmr-2dn00/`, as downloaded):
  - CFL3D's SA results on TMR's 897x257 grid (compressible, point-vortex far field): forces, Cp, and Cf on the upper
    surface;
  - the range of TMR's seven SA codes, which TMR calls "representative, but not truth";
  - Ladson's tripped forces (NASA TM 4074, Re 6 million, three grit sizes);
  - Gregory & O'Reilly's Cp (Re 2.88 million, upper surface, digitized).

**Convergence.** On these meshes the residual stalls on L1 (5-6 orders) and falls only slowly on L2 and L3 (8-11
orders by the caps), while CL and CD settle much earlier. So a run counts as converged by P13's own criterion
(specification 4.2). Over the last 1,000 iterations:
- the worst relative pressure residual must be at or below −4;
- CL may vary by at most 1e-5 and CD by 1e-6;
- the extrapolated remaining drift may be at most 1e-4 in CL and 1e-5 in CD.

A run that is not converged gets no error figure. The core's own verdict is shown beside it.

| Run, (b) | Iterations / cap | Worst residual | CL span | CD span | P13 | Core: run's target / default target |
|---|---|---|---|---|---|---|
| L2, 0° (shared with (a)) | 15,888 / 30,000, stopped at 8 orders | −7.51 | 1.2e-9 | 1.5e-8 | converged | converged / converged |
| L1, 10° | 30,000 / 30,000 | −5.09 | 1.1e-6 | 2.8e-7 | converged | maxIterations / converged |
| L2, 10° | 30,000 / 30,000 | −9.15 | 5.6e-7 | 1.6e-8 | converged | maxIterations / converged |
| L3, 10° | 60,000 / 60,000 | −10.9 | 1.1e-8 | 2.4e-10 | converged | maxIterations / converged |
| L2, 15° | 40,000 / 40,000 | −7.39 | 4.6e-5 | 2.3e-6 | **NOT converged** | maxIterations / converged |
| L2, 15°, rerun | 60,000 / 60,000 | −8.67 | 2.4e-6 | 1.1e-7 | converged | maxIterations / converged |
| L1, 15°, mesh study | 60,000 / 60,000 | −9.64 | 2.3e-7 | 1.9e-8 | converged | maxIterations / converged |
| L2, 15°, mesh study | 60,000 / 60,000 | −8.67 | 2.4e-6 | 1.1e-7 | converged | maxIterations / converged |
| L3, 15°, mesh study | 120,000 / 120,000 | −10.46 | 3.7e-8 | 1.5e-9 | converged | maxIterations / converged |

The 15° cap rose from 40,000 to 60,000 before any 15° value was compared with a reference, with the criterion
unchanged (specification 4.2). The run at the old cap stays in the table; the rerun is a new run, not an extension.

The mesh study's runs (2026-12-09) are the limiter study's, at K 0.05 with V-7's setup; its caps were fixed before
they ran. Its L2 run uses the registered L2 mesh, the one the 10° runs use. V-7's rerun used its own mesh instance,
which has two cells more far from the airfoil. At their last iteration the two runs differ by 1.4e-8 in CL and 4.7e-9
in CD.

**Against the references** ((b); 1 count = 1e-4; ΔCL in percent only where CL is not 0):

| α | Mesh | CL | ΔCL vs CFL3D | CD | ΔCD vs CFL3D | Seven codes | Ladson, three grits |
|---|---|---|---|---|---|---|---|
| 0° | L2 | −0.000005 | 0 (symmetric) | 0.007614 | −5.8 counts (−7.1 %) | CD 0.00812-0.00830: outside, below | ΔCL +0.007 to +0.012; ΔCD −4.5 to −4.8 counts |
| 10° | L2 | 1.07431 | −0.0166 (−1.52 %) | 0.012588 | +2.8 counts (+2.3 %) | CL 1.0891-1.1000: outside, below; CD 0.01225-0.01245: outside, above | ΔCL +0.007 to +0.016; ΔCD +6.8 to +10.9 counts |
| 10° | L3 | 1.07600 | −0.0149 (−1.37 %) | 0.012123 | −1.9 counts (−1.5 %) | CL: outside, below; CD: outside, below | ΔCL +0.009 to +0.017; ΔCD +2.1 to +6.3 counts |
| 15° | L2 | 1.50492 | −0.0412 (−2.66 %) | 0.025365 | +41.3 counts (+19.4 %) | CL 1.5446-1.5642: outside, below; CD 0.02073-0.02159: outside, above | ΔCL −0.003 to +0.011; ΔCD +70.5 to +79.2 counts |
| 15° | L3 (2026-12-09) | 1.51409 | −0.0320 (−2.07 %) | 0.022663 | +14.3 counts (+6.7 %) | CL: outside, below; CD: outside, above | ΔCL +0.006 to +0.020; ΔCD +43.5 to +52.1 counts |

At 15° Ladson's drag also lies 24 to 41 counts below the seven codes' range.

- **Where the drag differs: pressure, not friction.** CFL3D's split comes from its own Cp integrated round TMR's
  airfoil; its friction part is the total minus that.
  - Friction matches within about 1 % at 0° and 10°: 0.006874 against 0.006833 at 0°; 0.006173 (L2) and 0.006220
    (L3) against 0.006188 at 10°. At 15° it moves with the mesh (2026-12-09): 0.004789, 0.005114 and 0.005248 on L1,
    L2 and L3, against 0.005173. That is −7.4 %, −1.1 % and +1.5 %.
  - Pressure drag is 0.000739 against 0.001359 at 0° (−6.2 counts) and 0.020251 against 0.016064 at 15° (+41.9
    counts). At 10° it is 0.006416 on L2 and 0.005903 on L3, against 0.006123: +2.9 counts, then −2.2. At 15° on L3
    it is 0.017415, +13.5 counts (2026-12-09).
- **Cf on the upper surface** (CFL3D gives no lower surface; x/c ≤ 0.99).
  - Between x/c 0.05 and 0.9 ours is within 1.3 % of CFL3D's on average at 0° and 10°: +0.5 % at 0°, −1.3 % on L2
    and +0.4 % on L3 at 10°. At 15° it is 4.9 % lower on L2 and 0.7 % higher on L3 (2026-12-09).
  - The RMS differences (1.1e-4 at 0°, 3.5e-4 at 10° on L2, 1.1e-3 at 15°) come from the nose, where Cf peaks
    steeply: from x/c 0.05 on they are 2.5e-5, 5.8e-5 and 1.5e-4. On L3 at 15° they are 1.4e-3 and 9.7e-5.
  - At 15° our flow reverses near the trailing edge from x/c 0.858 on L2, CFL3D's from 0.916. In the mesh study
    (2026-12-09) it reverses from 0.770, 0.858 and 0.886 on L1, L2 and L3.
- **Cp at 10°.** Against CFL3D (x/c ≤ 0.99), on L2:
  - The upper surface's RMS difference is 0.069, all of it round the suction peak. Every difference above 0.05 lies at
    x/c ≤ 0.055. The peak is −5.52 against −5.66, 2.5 % weaker, with the largest difference, 0.153, at the nose.
  - Between x/c 0.05 and 0.9 our upper surface is on average 0.016 less negative.
  - The lower surface's RMS is 0.010 (largest 0.019).
  - On L3 the upper surface's RMS falls to 0.055 and the mean between 0.05 and 0.9 to 0.010; the peak, −5.55, is
    2.0 % weaker.
  - Against Gregory & O'Reilly the RMS is 0.134. The five differences above 0.05 lie at x/c ≤ 0.18, the largest at the
    first digitized points by the nose; between x/c 0.05 and 0.9 the mean is 0.008.
- **Cp at 15°** (L2). Against CFL3D:
  - The upper surface's RMS difference is 0.251. The largest, 0.561, lies at x/c 0.002, by the suction peak: −10.62
    against −11.16, 4.8 % weaker.
  - Between x/c 0.05 and 0.9 the upper surface is on average 0.033 less negative.
  - The lower surface's RMS is 0.048 (largest 0.239, at the nose).
  - Against Gregory & O'Reilly the RMS is 0.325, the largest difference 1.24 at x/c 0.013; between 0.05 and 0.9 the
    mean is −0.014.
  - On L3 (2026-12-09):
    - The upper surface's RMS falls to 0.186, and its largest difference, at the same x/c, to 0.431.
    - The peak, −10.75, is 3.7 % weaker.
    - Between x/c 0.05 and 0.9 the mean falls to 0.021.
    - The lower surface's RMS falls to 0.024 (largest 0.074).
    - Against Gregory & O'Reilly the RMS is 0.321.
- **Cp at 0°.** Within 0.0102 of CFL3D up to x/c 0.99 (RMS 0.005). Against Gregory & O'Reilly the RMS is 0.065, the
  largest differences at x/c ≤ 0.005.
- **Self-checks pass on every run.**
  - Cp integrated along the wall reproduces SU2's pressure forces, and Cf its friction drag within 0.4 %.
  - The stagnation Cp is 1.0005-1.006: the test needs 1 ± 0.02, and CFL3D's is 1.005-1.006. In the 15° mesh study
    it is 1.0002-1.007.
  - y+ averages 0.98 on L2 and 0.66 on L3 at 10° (3.0 and 2.0 at most), and 0.95 on L2 at 15° (4.0 at most). On L3
    at 15° it averages 0.64 (2.7 at most).
  - The 15° mesh study's three runs pass all three checks too.

**Mesh study at α = 10° (b).** The uncertainty is the spread between L1, L2 and L3; Richardson extrapolation is used
only if the levels change monotonically (specification 4.5).

| | L1 | L2 | L3 | Spread, L1-L3 | L2 to L3 | Observed order | Richardson | With order 2 |
|---|---|---|---|---|---|---|---|---|
| CL | 1.06685 | 1.07431 | 1.07600 | 0.0092 | +0.0017 | 3.7 | 1.0765 | 1.0774 |
| CD | 0.013900 | 0.012588 | 0.012123 | 17.8 counts | −4.7 counts | 2.6 | 0.011867 | 0.011750 |

- **Richardson applies, as an estimate.** Both change monotonically, but the observed orders, 3.7 and 2.6, exceed the
  scheme's formal order of 2: the levels are not yet in the asymptotic range. The last column uses the formal order.
- **Against CFL3D.** CL: L3 −0.0149 (−1.37 %), extrapolated −0.0144 (−1.32 %), with order 2 −0.0136 (−1.24 %). CD:
  L3 −1.9 counts, extrapolated −4.4, with order 2 −5.6.
- **So L2's +2.8 counts at 10° is a crossing, not agreement.** Refined, the drag passes CFL3D's between L2 and L3 and
  heads for 4-6 counts below it, the size of the deficit at 0°. The lift converges to about 1.3 % below CFL3D's.
- **Against the uncertainty figure.** 0° and 15° borrow the 10° figure (specification 4.5).
  - The CD differences at 0° (−5.8 counts) and 10° lie inside the CD spread, 17.8 counts, most of it from L1.
  - The CL difference at 10° (−0.0166 on L2) lies outside the CL spread, 0.0092.
  - Both differences at 15° on L2 lie outside. On L3 (2026-12-09) the CD difference, +14.3 counts, lies inside the
    borrowed spread, and the CL difference, −0.0320, outside it.
- **The seven-code range is narrower than this uncertainty in CD.** At 10° it spans 2 counts, and our CD lies above it
  on L2 and below it on L3.

**Mesh study at α = 15° (b), added 2026-12-09.** L1, L2 and L3 at 15°, run in the limiter study's stage 2 with
V-7's setup: K 0.05, CFL 10, and caps of 60,000, 60,000 and 120,000 fixed before they ran. All three pass P13's
criterion at their caps (the table above), so no rerun was needed.

| | L1 | L2 | L3 | Spread, L1-L3 | L2 to L3 | Observed order | Richardson | With order 2 |
|---|---|---|---|---|---|---|---|---|
| CL | 1.48166 | 1.50492 | 1.51409 | 0.0324 | +0.0092 | 2.3 | 1.5201 | 1.5214 |
| CD | 0.032671 | 0.025365 | 0.022663 | 100.1 counts | −27.0 counts | 2.5 | 0.021077 | 0.020501 |

- **Richardson applies, as an estimate.** Both change monotonically. The observed orders are 2.3 and 2.5, near the
  formal 2 (3.7 and 2.6 at 10°). Three levels cannot show that they lie in the asymptotic range.
- **Against CFL3D.** CL: L3 −0.0320 (−2.07 %), extrapolated −0.0260 (−1.68 %), with order 2 −0.0247 (−1.60 %).
  CD: L3 +14.3 counts, extrapolated −1.6, with order 2 −7.4.
- **L3 is not mesh-converged at 15°.** From L2 to L3 the drag fell 27.0 counts, about twice L3's remaining
  difference. The pressure drag carries it: +41.9 counts on L2, +13.5 on L3.
- **So most of L2's +41 counts at 15° is discretization error.** One refinement removed two thirds of it. The
  extrapolations put the drag 2-7 counts below CFL3D's: the size of the 10° extrapolation (4-6 counts below) and of
  the 0° deficit (5.8 counts below, on L2). The lift converges to about 1.6-1.7 % below CFL3D's, against 1.2-1.3 %
  at 10°.
- **Against the uncertainty figure.** The registered figure stays the borrowed 10° one. Beside it, the 15° study's own
  spread is 0.0324 in CL and 100.1 counts in CD, most of it from L1. L3's differences lie inside it, the CL difference
  by 0.0004.

**Context, not applied: the incompressible bias.** TMR's codes are compressible at M 0.15. Prandtl-Glauert gives
1/√(1 − 0.15²) = 1.0114, so a compressible CL would be about 1.1 % higher: the size of the −1.4 % at 10° on L3.
Round the suction peak the effect is larger than that factor suggests: CFL3D's peak Cp, −5.66 at 10° and −11.16 at
15°, means a local Mach number of 0.40 and 0.55 (isentropic, from M 0.15).

**Not evidence: the variant (a) comparison and the diagnostics** (specification 4.2).
- **(a), the airfoil rotated in its own mesh (D-030).**
  - On L2 at 10° it gives CL 1.04114 (−4.6 % against CFL3D) and CD 0.008144 (−41.7 counts).
  - At 15° (L2, converged at 60,000 iterations) it gives CL 1.45547 (−5.9 %) and CD 0.016496 (−47.4 counts).
  - (b) minus (a) on L2 is +0.0332 in CL and +44.4 counts in CD at 10°, and +0.0494 and +88.7 counts at 15°. On L1
    at 10° it is +0.0434 and +55.7 counts.
  - At 15° (a) and (b) lie either side of CFL3D's drag (−47 and +41 counts). D-031 made (b) the main result because it
    is how the app computes, not because it is closer.
- **D4, the rigid-rotation test.** (b)'s L1 mesh, turned 10° node by node and run with the flow along X, gives CL
  1.022618 and CD 0.0083293. That is (a)'s answer (1.023497, 0.0083334), not (b)'s (1.066851, 0.0138999).
  - So on one mesh the result depends on the angle between the free stream and the Cartesian axes. Friction does not
    move; pressure drag and lift do.
  - The limiter is the likely cause, not proven.
- **D2 and D3, the limiter coefficient 1.0 instead of 0.05.** Both are restarts, not converged by P13's standard.
  - At 10° on (a)'s mesh (D2): CL 1.06534, CD 0.012623.
  - At 0° (D3): CD 0.008106, −0.9 counts against CFL3D, where the default gives −5.8.
  - Both had the free stream along X. There the default coefficient costs pressure drag. No (b) run at an angle has
    tested the coefficient.

**Assessment.**
- **At 10°, on the finest mesh (L3),** CL is 1.4 % below CFL3D (1.3 % extrapolated), the size of the incompressible
  bias. CD is 1.9 counts below and extrapolates to 4-6 counts below. Friction matches within 1 %; the differences are
  in pressure drag. Cp matches closely except round the suction peak, which is 2 % weaker.
- **At 0° (L2),** CD is 5.8 counts (7 %) low, all of it pressure drag. With the limiter coefficient 1.0 it comes
  within 1 count (D3, a diagnostic).
- **At 15°,** on L2 CL is 2.7 % low and CD 41 counts (19 %) high, all of it pressure drag, outside the borrowed mesh
  uncertainty. **The mesh study (2026-12-09) shows that most of this is discretization error.** On L3 the differences
  fall to −2.1 % and +14 counts. Extrapolated, CL is about 1.6-1.7 % low (1.2-1.3 % at 10°) and CD 2-7 counts low (4-6
  at 10°). Beside the rest, none shown to be a cause:
  - L3 is not mesh-converged at 15°: its drag still fell 27 counts from L2's;
  - our flow reverses near the trailing edge from x/c 0.858 on L2 and 0.886 on L3, CFL3D's from 0.916; (a) reverses
    from 0.853 on L2, with 89 counts less drag;
  - the suction peak is 4.8 % weaker on L2 and 3.7 % on L3, where the local Mach number is about 0.55;
  - V-8 (added 2026-12-08): in (b) the flow's angle to the mesh axes equals α, and on L1 at 10° the pressure drag rises
    with that angle (23, 78 and 130 counts at 0°, 10° and 45°). At 15° the same effect may add drag; that is a
    hypothesis.
- **The seven codes.** None of our CL or CD values lies inside their range, at any angle or mesh level. At 15° the
  extrapolated CD, 0.0205-0.0211, straddles the range's lower end (0.02073); the extrapolated CL, 1.520-1.521, stays
  below it.

**Consequences for the product** (the user's decisions; follow-ups).
- **The result depends on how the flow meets the mesh axes.** A body pitched through its placement, instead of by α,
  gets (a)'s answer: about 3 % less CL and 35 % less CD, at 10° and at 15° alike.
- **With the flow along a mesh axis, the default limiter coefficient costs pressure drag** (at 0°, and in (a): D2,
  D3). For (b) at an angle it is untested.
- **15° has its own mesh study (2026-12-09).** Against its extrapolations a coarse mesh overstates the drag: L2 by
  43-49 counts and L3 still by 16-22. At 15°, drag figures need the finest mesh and the extrapolation.
- **Results are incompressible:** at M 0.15 about 1 % in CL, more round a strong suction peak.

## V-3 — Consistency of the inviscid solution fields (Bernoulli check) ⚠️ (2026-11-17)

SU2's `.vtu` values are non-dimensional (`INC_NONDIM= INITIAL_VALUES`, `CIncEulerSolver.cpp` 431-457):
`Pressure` = (p − p∞)/(ρ∞V∞²) = Cp/2 exactly, `Velocity` = V/V∞ (1.0000 far upstream), `Density` = 1.
In steady, loss-free incompressible flow the total pressure is uniform, so Cp + |V/V∞|² = 1 at every node.

| Run | Cells | Cp + \|V/V∞\|², all volume nodes | Wall nodes |
|---|---|---|---|
| su2-tiny | 4,267 | not computed | Cp up to 1.32 (above the stagnation value 1); \|V/V∞\| ≤ 0.93 |
| wing, draft (session 10) | 91,386 | −1.83 to 1.31 | Cp down to −2.09 but \|V/V∞\| ≤ 0.996 |
| tracer bullet | 195,436 | −1.67 to 1.46 (5–95 %: 0.39 to 1.00) | 5–95 % of Cp + \|V/V∞\|²: 0.12 to 0.86; \|V/V∞\| ≤ 1.09 |

Where Cp = −2.08, Bernoulli needs \|V/V∞\| ≈ 1.75; the solver's wall-node speeds never exceed the free stream.
The pressures are self-consistent with the forces (integrating the nodal Cp reproduces SU2's CL, CD and CMy to
six digits on both runs), so the coefficients are what SU2 computed; the near-wall **velocities** are not consistent
with them. Consequence: on these inviscid draft runs, surface speed maps and streamlines close to the wall must not
be presented as reliable. Cause not investigated (candidates: SU2's weakly imposed Euler-wall condition in the
vertex-based incompressible solver, coarse meshes, the limiter). Next check: an SU2 tutorial case with a known
solution on a finer mesh. The `results` module exposes `totalPressureCoefficient` so users can see it.

## V-2 — Repeatability of the draft chain (tracer wing, inviscid) ⚠️ (2026-11-17)

The same case seven times: `aero_case_default_json` with α = 5°, 30 m/s, draft preset, default domain;
Gmsh 4.15.2 runs the meshing module's script, SU2 8.6.0 solves (`Documentation/reports/core-integration.md`).

| Mesh | Gmsh threads | Cells | CL | CD | CMy (¼ chord) |
|---|---|---|---|---|---|
| run 1 | 4 | 91,366 | 0.3047 | −0.0124 | (origin 0, not comparable) |
| run 2 | 4 | 91,386 | 0.2975 | −0.0134 | −0.0213 |
| repeat 1 | 4 | 91,547 | 0.2853 | −0.0131 | −0.0171 |
| repeat 2 | 4 | 91,352 | 0.2799 | −0.0139 | −0.0159 |
| repeat 3 | 4 | 91,428 | 0.2929 | −0.0131 | −0.0200 |
| repeat 4 | 1 | 90,866 | 0.3080 | −0.0122 | −0.0244 |
| repeat 5 | 1 | 91,843 | 0.2888 | −0.0129 | −0.0190 |

Run 1 was normalised by 1 m² (reference not copied); its CL and CD are divided by 4 here (the flow solution
does not depend on the reference values: `REF_AREA = 1` on the run 2 mesh gives exactly 4× CL).
Every `mesh.su2` differs (md5). SU2 is repeatable: the run 2 mesh gives CL 0.297477 twice.

**CL 0.280–0.308, mean 0.294, σ 0.010: about ±5 % from meshing alone**, on top of the discretisation error
V-1 measured (tracer bullet 0.3052 at 195k cells; V-1 0.308–0.318). CD keeps the wrong sign on every mesh.
Consequence: rerunning an unchanged case gives a different draft lift; the indicative label has to cover
±5 %. Evidence: `Validation/runs/solver-check/` (git-ignored).

**Troubleshooting (session 11, 2026-11-17).** The draft script from `mesh run`, one Gmsh setting changed at a time,
each run in a fresh folder (`Validation/tools/gmsh-repeat/`; raw outputs in `Validation/runs/gmsh-repeatability/`).
A wall is compared by its triangles' coordinates, so renumbering does not count as a difference.

| Setting (Gmsh 4.15.2) | Same mesh twice? |
|---|---|
| 2-D only, the recipe's Frontal-Delaunay, 1 thread | no (8,180 vs 8,151 nodes) |
| same with `Mesh.Reproducible = 1` | no |
| 2-D Delaunay (`Mesh.Algorithm = 5`), 1 thread | no |
| 2-D MeshAdapt (`Mesh.Algorithm = 1`), 1 thread | sometimes: 7 walls from 3-D runs gave 4 variants (one 4 times); 2-D alone matched twice, then a third run differed |
| MeshAdapt, 4 threads, also with `Mesh.MaxNumThreads1D/2D = 1` | no |
| 3-D HXT (recipe), 1 or 4 threads, `Mesh.Optimize = 0`, `Mesh.Reproducible = 1` | no, but see the pairs below |
| 3-D classic Delaunay (`Mesh.Algorithm3D = 1`) with MeshAdapt, 1 thread | twice at draft (117,684 cells, CL 0.3082); not at balanced (471,869 vs 471,935 cells) |
| Gmsh started with ASLR disabled (`posix_spawn` flag 0x100) | not tried on Gmsh: heap addresses still differ between runs on macOS 27 |

- Where the wall came out the same, the volume came out the same too, given the same thread count. Two pairs:
  MeshAdapt with 1 thread gave 92,425 cells and CL 0.306854 twice; with 4 threads, 92,851 cells and CL 0.318739
  twice. The files differ (numbering) but SU2 gives identical results on them. The same wall meshed with 1 thread
  against 4 gives a different volume and CL (0.3069 against 0.3187). So both the surface and the volume mesh move CL.
- A fixed surface mesher does not shrink the spread: MeshAdapt surfaces gave CL 0.298–0.329 (6 runs, 4 threads)
  and 0.278–0.338 (5 runs, 1 thread).
- The recipe, all 29 draft values so far (this table, 7; `Scripts/cli-e2e.sh`, 22 with 8 or 4 threads):
  CL 0.2744–0.3080, mean 0.290. The balanced preset (372k cells, 3 runs): 0.2987, 0.3115, 0.3147, mean 0.308.
- No Gmsh option tried makes the mesh repeatable. The cause inside Gmsh is not established (address-ordered
  containers would fit the evidence; not proven). SU2 on an identical mesh always gives identical results.

## V-1 — Rectangular NACA 0012 wing, inviscid, mesh refinement 🚧 (2026-11-11)

**Purpose.** First check that the pipeline (Gmsh mesh → SU2 incompressible solver) produces
physically sensible forces, and how they depend on mesh size.

**Case.** Chord 1 m, span 4 m (aspect ratio 4), sharp closed trailing edge, flat tips;
sea-level standard air (ρ = 1.225 kg/m³); 30 m/s; α = 5°; `INC_EULER`, slip wall, far-field
boundary 10 chords upstream, 20 downstream, 10 to each side, above and below.
S_ref = 4 m², L_ref = 1 m, moments about the quarter chord. Second-order FDS with the
Venkatakrishnan limiter. Converged to a 6-order drop of the relative pressure residual.
Solver: SU2 8.6.0, arm64, serial, on an M4. Inputs: `Validation/tracer/wing_domain.geo`,
`Validation/tracer/wing_inc_euler.cfg`. Outputs: `Validation/runs/mesh-study/` (not versioned;
regenerate with the commands in `Validation/tracer/README.md`).

| Wall size / chord | Tetrahedra | Nodes | Iterations | CL | CD | CMy | Wall time | Peak memory |
|---|---|---|---|---|---|---|---|---|
| 0.030 | 195,613 | 38,037 | 59 | 0.3098 | −0.00714 | −0.0183 | 12 s | 0.46 GB |
| 0.020 | 534,154 | 99,677 | 60 | 0.3078 | −0.00039 | −0.0094 | 35 s | 1.22 GB |
| 0.014 | 1,370,811 | 247,191 | 69 | 0.3179 | +0.00401 | −0.0075 | 105 s | 2.46 GB |
| 0.010 | 3,451,963 | 605,219 | 83 | 0.3145 | +0.00810 | −0.0023 | 324 s | 5.32 GB |

**Reference values (theory, not measurements).**
- Lift: Helmbold's low-aspect-ratio formula gives a lift slope of 3.88 per radian for aspect
  ratio 4, i.e. CL = 0.339 at 5°. Lifting-surface results for a rectangular wing of this
  aspect ratio are a few percent lower. *A cited numerical reference still has to be added.*
- Drag: for inviscid flow the only drag is induced drag, CL²/(π·AR·e) ≈ 0.008 for
  CL ≈ 0.31 and e ≈ 0.97–1.0.

**Assessment.**
- **Lift** varies between 0.308 and 0.318 over an 18-fold change in cell count: mesh-converged
  to about 3 %, and 6–9 % below the Helmbold estimate. Plausible.
- **Drag is not mesh-converged.** It rises monotonically from an unphysical negative value
  to +0.0081, changing by 0.004 between the two finest meshes with no sign of levelling off.
  The finest value equals the theoretical induced drag, but with this trend that agreement
  cannot be taken as confirmation.
- **Pitching moment** is not converged either.
- Refinement was uniform. The leading edge (radius 1.6 % of the chord) is only resolved by
  the finest meshes, which is the most likely cause of the drag behaviour; targeted
  leading-edge refinement is the obvious next experiment.

**Consequences for the product.** The Draft preset (comparable to the first row) gives an
indicative lift and no usable drag. Results must show their mesh size and carry this caveat.
No drag accuracy is claimed anywhere until a converged study exists.

**Performance data from the same runs** (serial SU2, M4): about 1.1 µs per cell per
iteration; peak memory ≈ 160 MB + 1.5 MB per thousand cells. A 24 GB machine therefore holds
roughly 9 million cells at 60 % memory use.

## V-0 — Very coarse mesh (unit-test data) ✅

4,267 tetrahedra: CL 0.390, CD +0.0061, 38 iterations. Kept only as small, real solver
output for unit tests (`Source/Core/tests/data/su2-tiny/`). Not a result.

## Planned

| ID | Case | Reference | Status |
|---|---|---|---|
| V-7 | NACA 0012, 2-D RANS (SA), M 0.15, Re 6 million, α = 0, 10, 15° | NASA Turbulence Modeling Resource 2DN00 (CL, CD, Cp, Cf) | ✅ written above, 2026-12-08 (was planned as V-2, which the finished repeatability case already uses) |
| V-3 | Laminar flat plate | Blasius skin friction | ⚠️ done as **V-10**, 2026-12-09 (V-3 is the finished Bernoulli check) |
| V-4 | Wing of V-1 with leading-edge refinement and a larger far field | V-1, lifting-surface theory | ⬜ |
| V-5 | Wing of V-1, RANS-SA without prism layers | to quantify how wrong viscous drag is on tetrahedra | ⬜ config exists, not run |
| V-6 | Independent surface integration of forces vs the solver's own | SU2 forces breakdown | ⬜ (needs the results module) |
