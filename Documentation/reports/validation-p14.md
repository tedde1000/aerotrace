# P14 — Laminar flat plate against Blasius; the 3-D wing's mesh and far-field studies

_Specification, registered before any run that is judged (2026-12-09 13:58, `3911192`), amended after its independent
review and still before any run (section 9). The advisor reviewed the approach before it was written (section 8).
Order of work: the flat plate end to end (runs, report, VALIDATION.md, push), then the wing. The wing waits for the
weekly window if the budget stops the session first (the user's cap: 97 % weekly)._

## 1. The task

PROMPT_PLAN P14: "M7 validation 2, laminar flat plate against Blasius, mesh-independence and far-field-distance studies
for the 3-D wing; complete VALIDATION.md." Also, from `limiter-default.md` section 6: P14 is the independent check of
the limiter default that D-033 kept (Venkatakrishnan, K 0.05).

**The user's decisions (2026-12-09, this session):**
- budget: P14 may use the weekly window up to 97 %, then stops at a step boundary with everything committed;
- V-5 (the wing in RANS-SA on tetrahedra, no prism layers) is **in, minimal**: one run at Draft and one at Balanced.

## 2. Facts found (sources and a throwaway probe, 2026-12-09)

1. **The core's laminar config** (`Source/Core/src/solver/su2_config.cpp`): `INC_NAVIER_STOKES`, `GREEN_GAUSS`
   gradients, FDS with MUSCL, `VENKATAKRISHNAN` with `VENKAT_LIMITER_COEFF= 0.05` (or `NONE` when the case's limiter is
   `none`), CFL 10 adaptive up to 200, FGMRES with ILU(0) to 1e-2, constant density and viscosity,
   `INC_NONDIM= INITIAL_VALUES`. Markers: `wall` (`MARKER_HEATFLUX` 0, adiabatic no-slip) and `farfield`
   (`MARKER_FAR`). There is no symmetry or outlet marker. The case accepts every setting used here (`case.cpp`: limiter
   `none`, `residualReduction` up to 14, `iterations` up to 1,000,000, manual fluid, any positive domain distance).
2. **SU2's limiter threshold** is one constant, eps = K^1.5 = 0.011 at K 0.05, on non-dimensional primitive variables
   (`limiter-default.md` section 2). It does not shrink with the cell size, so its effect should fade as the mesh is
   refined, but a boundary layer resolved by 12-50 cells has velocity changes per cell of several times eps. SU2's own
   laminar incompressible test cases mostly use no limiter.
3. **The probe** (scratch folder, not evidence; a 864-cell mesh, 300 iterations, the current CLI): a zero-thickness
   plate with its nodes duplicated between the two sides and shared at the leading and trailing edges runs through
   `solve run` with the core's config unchanged.
   - No value is NaN or infinite. SU2 reports Cf = 0 at the two shared end nodes (their wall normals cancel; its mesh
     statistics show a face aspect ratio of 1.5e30 there and an infinite surface curvature, both diagnostics only).
   - The upper and lower sides give the same Cf to six digits. The lower duplicates keep y = −0.0 in SU2's surface file.
   - **The core's verdict is "diverged" on this case**, wrongly: the free stream satisfies the discrete equations
     exactly at iteration 0 (the plate has no thickness), so SU2's first pressure residual is 1e-17 and the core
     measures every later residual against it. SU2's relative residual (against its running maximum, `COutput.cpp`) is
     not affected, nor is SU2's own stop: the core judges after the run. The core's verdict is recorded, not used.
   - `solve run` exits 1 after SU2 finishes because the core's force reader expects a 3-D breakdown (no `CSF` total in
     2-D); P13 met the same and reads SU2's own files. The tool records both exits.
4. **The staged CLI** for P14 is the develop build of 2026-12-09 11:39 (the core unchanged since `dee15fc`):
   `aerotrace` SHA-256 `32e344ed…`, `libAeroCore.0.dylib` `db99af77…` (the same library as the copy staged at 08:26),
   `SU2_CFD` `1bb05d4f…` (SU2 8.6.0). Every run records the three hashes it used.
5. **The app's wing path** (`case default` → `mesh run` → `solve`): Gmsh tetrahedra, no prism layers
   (`BoundaryLayerSettings.enabled` is "not available yet"). Presets, relative to L = the body's x extent (the chord):

   | Preset | surface | min | far | growth | curvature elements | wake box size |
   |---|---|---|---|---|---|---|
   | Draft | 0.04 | 0.01 | 3.0 | 1.30 | 12 | 0.2 |
   | Balanced | 0.02 | 0.005 | 2.5 | 1.22 | 20 | 0.10 |
   | High | 0.01 | 0.0025 | 2.0 | 1.15 | 32 | 0.06 |

   Domain distances are multiples of D, the body's largest extent (the span, 4 m, for the tracer wing): upstream 5,
   downstream 10, lateral 5, vertical 5.
6. **Gmsh is not repeatable** (V-2): the same case meshed twice gives a different mesh. Draft CL scatter: σ 0.010
   (3.4 %); three Balanced meshes gave 0.2987, 0.3115 and 0.3147 (s ≈ 0.0085, 2.8 %). Any wing comparison is between
   means of several meshes, with the scatter as its uncertainty.
7. **Machine.** 24 GB memory, 10 cores (4 performance), 14 GB free on the internal disk, where SU2 and its run folders
   must live (D-018, D-023). V-1: about 1.1 µs per cell and iteration, and 160 MB + 1.5 MB per 1,000 cells, in 3-D.

## 3. Part A — the laminar flat plate against Blasius

### 3.1 Case

- **Geometry.** A zero-thickness plate on y = 0 from x = 0 to x = L_p = **3 m**, wetted on both sides, in a rectangle
  x ∈ [−10 m, 13 m], y ∈ [−10 m, 10 m]. Markers: the plate is `wall`; the whole outer boundary is `farfield`. The
  core's config is used as written, with no line changed.
- **Flow.** α = 0, U = 30 m/s, ρ = 1.225 kg/m³, μ = ρ U (1 m) / 1e5 (manual fluid, as P13 set its viscosity): **Re
  1e5 per metre**, so Re_x = 1e5 x/m, 3e5 at the trailing edge. Laminar by construction (laminar solver).
- **Why 3 m.** The judged window is x = 0.1-0.8 m (section 3.6), far from the trailing edge, whose interaction with the
  boundary layer and wake would otherwise lift Cf above Blasius over the window by up to about 1.3 % (section 3.3).
- **Reference values (manual).** Length 1 m, area 1 m² (2-D: per metre of span), moment origin (0, 0, 0).

### 3.2 Meshes: one structured family, nested, r = 2

Written by the tool (`Validation/tools/p14_validation.py`, section 6) in SU2's native format: quadrilaterals, the
plate's interior nodes duplicated between the sides, its two end nodes shared, the lower duplicates written at
y = −0.0. Each segment maps a parameter s ∈ [0, 1] to x or y by one fixed function; level k samples it at N·2^k
points. Every node of a coarser level is therefore a node of every finer level (exact nesting, bit for bit).

| Segment | Mapping | Cells on L1 (L2, L3: ×2, ×4) |
|---|---|---|
| plate, 0 ≤ x ≤ 3 m | x = L_p (e^{c s} − 1)/(e^c − 1), c = 6: first cell 4.8e-4 m, 6.4 % growth per L1 cell, about 32 L1 cells in the window, 0.18 m at the trailing edge (not judged) | 96 |
| upstream, −10 m ≤ x ≤ 0 | x = −X (e^{b s} − 1)/(e^b − 1), X = 10 m, b ≈ 8.42 (L1 growth 1.23 per cell) | 40 |
| wake, 3 m ≤ x ≤ 13 m | x = L_p + X (e^{b s} − 1)/(e^b − 1), X = 10 m, b ≈ 1.43 (L1 growth 1.06) | 24 |
| normal, 0 ≤ \|y\| ≤ 10 m | y = Δ₁ (q^{48 s} − 1)/(q − 1), Δ₁ = 1e-4 m, q from y(1) = 10 m (q ≈ 1.233) | 48 per side |

The upstream and wake maps take b so that their slope per cell at the junction equals the plate map's, so the spacing
ratio across the leading and trailing edges tends to 1 with refinement. Every map has a finite, non-zero slope there.

Cells: **L1 15,360, L2 61,440, L3 245,760.** About 12 cells lie inside the Blasius δ99 at x = 0.1 m (Re_x 1e4) on L1,
24 on L2, 48 on L3. The tool checks the nesting (L1's coordinates found exactly in L2 and L3), the orientation and the
marker counts before any run.

**Domain check.** L2's family with every outer distance doubled: each outer segment's map continued past s = 1 by
the whole number of L2 cells that first reaches twice its distance (x to at least −20 m and 23 m, y to at least
±20 m). The near-plate nodes are the same as L2's. It measures the far-field boundary's effect; it is not a level.

### 3.3 The reference: Blasius, computed here, and what it leaves out

The tool solves f''' + ½ f f'' = 0, f(0) = f'(0) = 0, f'(∞) = 1 (η = y √(U/(ν x))) by shooting on f''(0) with RK4
(step 1e-3, to η = 20), and checks f'(20) = 1 within 1e-10. From the solution, by the boundary-layer derivation:
- Cf(x) = 2 f''(0)/√Re_x (0.664…/√Re_x);
- u/U = f'(η); v √Re_x / U = ½ (η f' − f), with the edge value ½ β, β = lim (η − f);
- per side, the plate's integral 4 f''(0)/√Re_{L_p} (1.328…/√Re_{L_p}).

The tool's f''(0) = 0.3320573362 and β = 1.7207877 (tested before registration). Both reviewers' own solves agree;
the literature value is **0.33205733621519630** (J. P. Boyd, "The Blasius Function: Computations Before Computers, the
Value of Tricks, Undergraduate Projects, and Open Research Problems", SIAM Review 50(4):791-804, 2008, same convention).
The tool's value must agree with it to nine digits.

**What Blasius leaves out.** It is the first-order boundary-layer solution of a semi-infinite plate. A finite plate's
displacement body (√x on the plate, then the wake's) induces a favourable pressure gradient of order Re^(−1/2) over the
whole plate, and the trailing edge's triple deck adds to it near the end. The physics reviewer's thin-airfoil estimate
(`Validation/tools/p14_displacement_estimate.py`, the reviewer's script with this geometry, three wake models) gives a
Cf excess over the window of **+0.14 % to +0.20 %** (wake displacement frozen), up to **+0.24 % to +0.39 %** (wake
relaxing over 0.1 L_p); for a 1 m plate it would have been +0.27 % to +1.34 % (gentlest model). It is reported beside
the errors and not subtracted. Cf beyond the window (0.8-2.0 m) is reported, not judged, to show the effect grow.

### 3.4 Runs

| Run | Mesh | Limiter | Cap |
|---|---|---|---|
| A-L1, A-L2, A-L3 | L1, L2, L3 | the core's default (Venkatakrishnan, K 0.05) | 20,000; 40,000; 80,000 |
| N-L1, N-L2, N-L3 | the same files | `none` (a case setting the core supports) | the same |
| D-L2 | L2 with the doubled domain | default | 40,000 |

- **Stopping.** Residual target 10 orders (`residualReduction` 10: SU2 stops at relrms[P] ≤ −10), or the cap.
- **Rerun rule (P13's).** A run that misses the criterion (section 3.5) at its cap is rerun once from scratch with the
  cap doubled. A second miss is reported as not converged and gives no figures. Restarts are never evidence. An L3 rerun
  that cannot finish before this session's budget stop is not started here: it is listed in NEXT_SESSION.md with its
  command, and Part A's report waits for it.
- **Divergence.** SU2 does not finish, or the last history row holds a number that is not finite. A diverged run is
  not rerun.
- **Evidence.** `Validation/runs/p14-2026-12-09/` (git-ignored), one folder per run: the case, config, `mesh.su2` and
  its `mesh.json` (level, parameters, SHA-256), SU2's log, history, breakdown and both VTU files, the core's status,
  and `run.json` (command, exit codes, seconds, the three binaries' SHA-256). Never overwritten. The report goes to the
  tracked `Documentation/reports/validation-p14/`.

### 3.5 Convergence

A run counts only if it is **converged** by SU2's own history:
- **it reached the target:** relrms[P] ≤ −10 on its last row, and CD varies by ≤ 1e-9 over its last 100 rows; or
- **it stopped at its cap:** P13's criterion (`p13_criterion`, `validation-naca0012.md` 4.2) with n = 1000, and the CD
  limits tightened to a span ≤ 1e-8 and an extrapolated drift ≤ 1e-8. The plate's CD (about 0.0146) then carries an
  iterative error below 1e-6 of itself, far below the mesh differences that Richardson reads.

CL is zero by symmetry, so its tests pass trivially. The core's verdict is shown beside it but not used (fact 3).

### 3.6 Error figures (fixed before any result)

**Where.** Cf is SU2's wall `Skin_Friction_Coefficient`, x component, on the upper side. The **window** W is
0.1 m ≤ x ≤ 0.8 m (Re_x 1e4 to 8e4). The **stations** are the plate's L1 nodes i = 49, 60, 68, 74 (s = i/96;
x = 0.1519, 0.3095, 0.5152, 0.7529 m): nodes on every level, so no interpolation.

**The sides.** The upper side is the wall nodes with y = +0.0 (the shared end nodes included), the lower the nodes with
y = −0.0. The tool checks the counts (96·m + 1 and 96·m − 1) and that every wall cell of SU2's surface file joins nodes
of one side or a shared end node. Otherwise the self-checks fail.

1. **Cf error per level.** e(x) = Cf/Cf_Blasius − 1 at every upper wall node in W: RMS, largest |e| (and where) and
   signed mean.
2. **Mesh convergence at the stations.** From L1, L2, L3: observed order p = ln|(f1 − f2)/(f2 − f3)| / ln 2, the
   Richardson value f3 + (f3 − f2)/(2^p − 1), the fine-grid GCI = 1.25 |f3 − f2| / (2^p − 1) / |f3| (Roache).
   - **Valid** if the three values change monotonically and 0.5 ≤ p ≤ 4.
   - **Mesh-converged** if |f2 − f3|/|f3| < 1e-4: the value is f3, its uncertainty 1e-4.
   - Otherwise the station has no extrapolated value; its uncertainty is the L1-L3 spread.
3. **Velocity profile** on the node column of station 68 (x = 0.5152 m): u/U against f'(η) for η ≤ 8, the largest
   absolute difference. v √Re_x/U at the node nearest η = 8 against ½(η f' − f) there: reported, not judged.
4. **Total drag**, both sides, from SU2's history: reported beside 2 · 4 f''(0) · L_p/√Re_{L_p} (0.014550 with the
   1 m² reference area), **not judged**: the leading edge's singularity and the trailing edge change the total by
   amounts this specification does not source.
5. **Domain.** RMS over W of Cf(D-L2)/Cf(A-L2) − 1, reported as the far-field part of the uncertainty.
6. **Beyond the window.** Cf/Cf_Blasius − 1 over 0.8-2.0 m on L3: reported, not judged.

**Self-checks, before any error figure is read:**
- the sides as above, and upper and lower Cf equal within 1e-4 relative at every node pair in W (the flow is
  symmetric);
- SU2's Cf x components times each wall node's dual length, summed over both sides, reproduce the history's CD within
  1e-5 relative. The dual lengths (half of each adjacent wall edge) come from the tool's double-precision plate
  coordinates, matched to SU2's nodes by x on each side. It is exact because SU2's friction force is the full traction
  times the vertex area, Cf is its tangential part, and every interior plate vertex has n_x = 0 (so the x components
  agree and the pressure has no x force); at the two shared end nodes the area and Cf are zero;
- the Blasius solve's checks (section 3.3).

**Verdict (A runs, the app's default numerics).** The first rule that applies decides:
1. **❌ not evaluated** if a self-check fails; **❌** if any A level fails to converge (the mesh study is then void) or
   L3's RMS error over W > 3 %.
2. **✅** if L3's RMS error over W ≤ 1.0 % and its largest ≤ 2.0 %, at least 3 of the 4 stations are valid or
   mesh-converged and each of those is within 1.0 % of Blasius, and the L3 profile error ≤ 0.01.
3. **⚠️** otherwise.

D-L2 and the N runs are not part of the verdict.

### 3.7 The limiter default on the plate (D-033's independent check)

- **Measure.** The paired, reference-free difference: P_K = RMS over W of (Cf_A − Cf_N)/Cf_Blasius, on every level
  where both A and N converge.
- **Rule.** K 0.05 counts as **costing accuracy on the plate** if P_K > 0.5 % on the finest level where both converge.
  If N fails to converge or diverges on a level, the limiter is recorded as needed for robustness on that level, and
  the rule is read on the finest level where both converge. Costing accuracy is reported to the user as an open
  decision (for example: no limiter for laminar runs). P14 changes no code.
- **Reported, not judged:** ΔK = RMS error of A − RMS error of N (percentage points) per level, and P_K's ratio from
  level to level ("fading" if it falls by at least 1.5 per level).
- **What it cannot show.** The plate's flow runs along the mesh axes, so it says nothing about D-033's frame dependence.

## 4. Part B — the 3-D wing, inviscid, through the app's path (registered now, run after Part A)

### 4.1 Case and rules for every wing run

- **Case.** The tracer wing `Validation/runs/gmsh-dev/wing.stl` (rectangular NACA 0012, chord 1 m, span 4 m, closed
  trailing edge, flat tips; the geometry of V-1, V-2, G4 and V-9; its SHA-256 recorded). The limit of every study here is
  that faceted body, not the smooth wing. `case default` with α 5°, inviscid, 30 m/s, standard air, auto reference
  values (through `--geometry`), residual target 10 orders, cap 3,000.
- **Converged:** SU2 reached the target and the core's verdict is "converged" (there is no slit artifact in 3-D); P13's
  criterion with n = a third of the rows is shown beside it.
- **Failures.** Meshes are made in a fixed order and none is replaced; a mesh Gmsh fails to make counts as a failure,
  not a reason to mesh again. A run that misses the target at its cap is rerun once from scratch on the same mesh with
  the cap doubled; after that it is reported and excluded, and its level's N is reduced and stated. A level with fewer
  than 2 converged runs has no mean.

### 4.2 Mesh study

| Level | Settings | Meshes |
|---|---|---|
| Draft | preset | 5 |
| Balanced | preset | 5 |
| High | preset | 3 |
| Fine | Custom: High's lengths over √2 (surface 0.00707, min 0.00177, wake box 0.0424), far 2.0, growth 1.15, curvature elements 45 | 3 |

Fine is High over √2, not over 2: the core's estimate for High over 2 is about 6.8 M cells (method reviewer), too much
next to the 24 GB with Gmsh and SU2.

**Measures:** per level the mean and sample s of CL, CD and CMy, and the cell count. The scatter is pooled: one relative
s over all levels (degrees of freedom Σ(N_i − 1)), and each level's 95 % half-width is t·s·|mean|/√N_i with that t.
Each preset's difference from Fine's mean is given with both half-widths. Richardson on Balanced, High and Fine with
h = cells^(−1/3) and the procedure for unequal ratios (Celik et al., "Procedure for Estimation and Reporting of
Uncertainty Due to Discretization in CFD Applications", J. Fluids Eng. 130(7), 2008), only if each successive
difference exceeds its combined half-width √(hw₁² + hw₂²). **Allowed outcome:** "not mesh-independent beyond the
mesher's scatter", with the numbers.

### 4.3 Far-field distance

- At Balanced sizes, the domain distances scaled by f ∈ {0.125, 0.25, 0.5} (5 meshes each); f = 1 is the Balanced level
  of 4.2. The far-field size is held at min(2.5, 1.25 f·D/L) so that the outer mesh does not collapse: 1.25 at f = 0.25
  and 0.625 at f = 0.125 (D = 4 m, L = 1 m).
- The effect is expected to be about 0.1 % in CL at f = 1 (image-vortex estimate, checked by the physics reviewer), far
  below the scatter, so it is **measured where it is large and extrapolated** with **p = 2 fixed**: a lifting body's
  far-field perturbation decays like a dipole, and a tunnel correction's S/C scales the same way. b is fitted by
  weighted least squares, CL(f) = a + b f^(−2), on the means at f = 0.25, 0.5 and 1 with their standard errors; the
  default domain's error is b at f = 1, with its 95 % interval from the fit.
- f = 0.125 is reported only (outside the asymptotic range: about 8 % of α by the tunnel analogue).
- A fitted p is reported only if both successive differences exceed 2 combined standard errors and p lies in [1, 3].
  A difference inside the scatter is reported as "below resolution".

### 4.4 The limiter default on the wing

The five Balanced meshes solved again with limiter `none`. Paired differences (same mesh) remove the mesher's scatter:
mean and s of ΔCL and ΔCD. A `none` run that diverges or misses its target counts as "limiter needed" on that mesh and
leaves the pair out of the statistics. Reported as the limiter's share beside the mesh error.

### 4.5 V-3's open check (Bernoulli)

For every wing run, Cp + |V/V∞|² over the volume nodes (5th and 95th percentiles, and the share of nodes above 1.05) and
the wall nodes' largest |V/V∞| against √(1 − Cp_min). Whether V-3's near-wall inconsistency shrinks with the mesh.

### 4.6 V-5, minimal (the user's yes)

The first Draft mesh and the first Balanced mesh of 4.2 solved with `ransSA` through the core's RANS path (its config,
no prism layers), cap 4,000, target 10, under 4.1's rules. Reported: CL, CD with SU2's pressure and friction parts, y+
(mean and largest), the verdicts. Context only: the inviscid means of 4.2, and a turbulent flat-plate friction estimate
with a form factor, each formula with a source fetched before use. Not judged: there is no reference for this wing in
RANS.

### 4.7 Context for the wing, never a gate

Helmbold's lift slope (V-1: CL 0.339 at 5°) and the induced drag CL²/(π A e), as V-1 has them. No new reference is
written for the wing: it is a study of the app's numerical error.

## 5. VALIDATION.md at the end of P14

- New entries: **V-10** the flat plate (the planned "V-3" clashes with the finished V-3); **V-4** the wing's mesh and
  far-field studies (the planned id; its scope is section 4, wider than the planned row); **V-5** the minimal RANS run;
  **V-6** marked done by the cross-check the CLI runs (`Scripts/cli-e2e.sh`: the core's integration against SU2 within
  1e-5, **CL only**), with a pointer.
- The Planned table resolved, V-1's missing reference and V-3's open check answered or carried forward, and a short
  summary at the top: what each physics and preset can be trusted for, with the error figures.
- Whatever does not run before the budget stop is listed in NEXT_SESSION.md with its exact command.

## 6. Tool

`Validation/tools/p14_validation.py` (standard library, Apple's Python, as P13's), importing P13's readers and
`p13_criterion`:
- `blasius` — the reference solve and its checks;
- `mesh LEVEL [--domain2] DIR` — writes and checks a plate mesh;
- `run NAME --level L --limiter default|none [--domain2] --cap N` — case, `solve run` through the CLI, status, evidence;
- `report` — sections 3.5-3.7 from every evidence folder, to `report.json`/`report.md` there and in
  `Documentation/reports/validation-p14/`;
- the wing commands follow when Part B starts.

Part B's commands are a separate tool, `Validation/tools/p14_wing.py` (section 10), so that Part A's tool stays as it
ran.

`Validation/tools/p14_displacement_estimate.py`: the physics reviewer's estimate of section 3.3, kept as written with
this geometry's parameters. The tool runs from the main checkout (its `Build/core/install`), like P13's driver; edits
are made in the worktree.

## 7. Cost

- **Compute, Part A.** L1 15k cells, L2 61k, L3 246k; at about 2 µs per cell and iteration. The iteration count is
  unknown: at 10,000-30,000, L3 takes 1.5-4 hours. **Worst case set by the caps:** L3 at 80,000 iterations about
  11 hours per run, and 22 hours for a rerun; the seven runs in parallel. Accepted: an L3 rerun that cannot finish in
  this session waits (section 3.4).
- **Compute, Part B.** Draft and Balanced runs take minutes, High about 10 minutes, Fine up to an hour each; about
  5-6 hours in all, less in parallel.
- **Usage.** Weekly 87 % at the start, about 90 % after the specification. The review and Part A are expected to fit
  under 97 %; Part B is registered so that a later session runs it unchanged.

## 8. Review

- **Advisor, before writing (2026-12-09):** ask the user for the budget and V-5 (done, section 1); probe the slit
  mesh's end nodes, 2-D laminar and the staged CLI first (done, facts 3-4); register the far field as a trend plus a
  bound, and allow "not mesh-independent beyond the scatter" (sections 4.2-4.3); keep `wing.stl`; judge local Cf, not
  total drag, unless the finite-plate corrections are sourced (3.6 item 4); no self-written vortex-lattice reference;
  the limiter comparison on every level (3.4, 3.7); the Cf-to-CD self-check (3.6); the plate end to end before any wing
  run.
- **Independent review (2026-12-09 13:59-14:07, two read-only reviewers at high effort, 355k tokens):** eleven
  findings, all taken (section 9). Both recomputed the Blasius numbers, the mesh counts, the stations and the case
  limits, and confirmed the self-check's exactness from SU2's source.

## 9. Changes from the review, before any run (2026-12-09 14:15)

No run had been made except the throwaway probe; nothing below was chosen with a result in view.

1. **The trailing edge moved from 1 m to 3 m** (physics reviewer, blocker): with the window at 0.1-0.8 m and the plate
   1 m long, the finite plate's displacement interaction could lift Cf above Blasius by 0.3-1.3 % (more with other wake
   models), and an exact solver could fail the rules. The domain grew with it (10 m outer distances) and the meshes were
   redrawn (3.2). The estimate is kept as a tool and reported (3.3).
2. **The limiter rule uses the paired measure** (both reviewers): a difference of two errors against Blasius could be
   steered by the reference's own offset. ΔK is now reported only (3.7). The rule says what happens when N fails.
3. **The verdict's holes closed** (method reviewer): at least 3 of 4 stations must be valid or mesh-converged; ❌ comes
   first; D-L2 is outside the verdict; a failed self-check gives "❌ not evaluated"; the sides are identified by the
   sign of y's zero and checked by counts and by the surface cells (3.6).
4. **Convergence tightened for the plate** (method reviewer): CD's iterative error must be far below the mesh
   differences, so the criterion's CD limits are 1e-8 (1e-9 when the target is reached), and the target is 10 orders,
   which the probe's rate makes reachable (3.4-3.5).
5. **The self-check uses double-precision dual lengths** and states why it is exact (physics reviewer).
6. **Part B's failure rules** (method reviewer): fixed mesh order, no replacement, one rerun, excluded runs counted
   (4.1, 4.4, 4.6).
7. **Part B's statistics** (both reviewers): a pooled scatter for the half-widths; Fine is High over √2 with 3 meshes and
   45 curvature elements; Richardson by Celik et al. for unequal ratios; the far field with p = 2 fixed, f = 0.125
   reported only, and the far-field size scaled with the domain (4.2-4.3).
8. **Cost** states the worst case the caps allow, and what waits (3.4, 7).
9. **V-6** says "CL only" (method reviewer, 5).
10. **A clarification of 3.5, after A-L1, N-L1, A-L2, N-L2 and D-L2 had finished and their results had been read
    (15:06).** The two L1 runs stopped before their caps: SU2's relrms[P] reached −10.002 (A-L1, row 12,340) and SU2
    printed "All convergence criteria satisfied", but the history's last row, written one iteration after SU2's test,
    shows −9.97. Neither branch of 3.5 named that case. Reading: a run SU2 stopped at its target is judged by the
    target branch (the target read on the last two rows); both branches are computed and shown for every run. Both
    L1 runs pass under either branch, and the L2 runs, which ran to their caps, pass the cap branch, so no outcome
    changes.

## 10. Part B's tool and its readings (2026-12-10, a cloud session, before any wing run)

No wing run had been made; nothing below was chosen with a wing result in view. The session had no advisor tool, so
**the advisor confirms these readings before the first wing run** (NEXT_SESSION.md, P14). The tool is
`Validation/tools/p14_wing.py`: `plan`, `status`, `all [--workers N] [--min-free-gb G] [--no-pause-at-cap]`,
`mesh NAME`, `run NAME`, `report`, `clean-abandoned`, `selftest SCRATCH`; its meshing and solving commands are tested
against a fake CLI by `Validation/tools/test_p14_wing.py`. The advisor reviewed this section and the tool on 2026-12-14
(pull request 2), before any wing run: the readings stand, and the changes it asked for are the dated notes below and
items 14-16; **the advisor re-checks those changes before the first wing run.** The advisor has no credits until
1 January 2027, so by the user's rule an independent audit (Opus 5.5, max effort, a cloud session) re-checked items
2 and 14-16 on 2026-12-15, before any wing run, against the tool, the core and CLI, SU2 8.6.0's source and two real
SU2 8.6.0 runs of the core's own `su2-tiny` wing case; its findings and fixes are the notes of 2026-12-15 below. Its
report: `Validation/runs/p14-wing/wing-report.{json,md}` and the same files in `Documentation/reports/validation-p14/`.

1. **The plan.** 31 meshes in a fixed order: D1-D5, B1-B5, H1-H3, F1-F3, then f050-1..5, f025-1..5, f0125-1..5. Every
   mesh is solved once inviscid with the default limiter (`NAME-inv`, cap 3,000), B1-B5 again with limiter `none`
   (`Bk-none`), D1 and B1 with `ransSA` (`D1-sa`, `B1-sa`, cap 4,000): 38 runs. A rerun is `NAME-r2`.
2. **Converged (4.1).** 4.1 asks that SU2 reach the target and that the core's verdict be "converged". The core judges
   the history's last row only, and SU2 writes that row one iteration after its own test (section 9 item 10: on the
   plate's L1 runs, −10.002 on the row that met the target and −9.97 on the last), so a wing run SU2 ended at its target
   can be "maxIterations" to the core. The core also asks CL and CD to change less than 1e-5 over 100 rows. **Reading:**
   a run is converged when SU2's log says "All convergence criteria satisfied", relrms[P] ≤ −10 on one of the last two
   rows, and the last row is finite. The core's verdict is recorded and shown, not used; P13's criterion with n = a third
   of the rows is shown beside it (4.1). The literal 4.1 test is computed for every run, and when any run is classified
   differently, every study is also reported under the literal test.

   *Note of 2026-12-14, before any wing run (no wing result in view; corrected 2026-12-15, still none).* D-036 (pull
   request 5) makes the core judge a run SU2 stopped at its target on the row SU2's test read, when relrms[P] rose at
   most 0.1 orders in the last iteration and the log has no "Interrupt signal". The one-row lag above then no longer
   makes the core say "maxIterations". **The reading is unchanged**, and so is the dual reporting. Once SU2 has printed
   its sentence, the literal test can still differ from the reading when relrms[P] rose more than 0.1 orders in the
   last iteration (the reading has no such limit), when the log also has "Interrupt signal" (the core then judges the
   last row, the reading SU2's sentence alone; 8.6.0 prints both only when a signal lands in the iteration whose test
   passed, 8.1 to 8.5 print the sentence after any SIGTERM), when the core's CL/CD test fails, when its divergence
   rules fire (a 3-order rise, or a non-finite value on any row of an rms or force-coefficient column, where the
   reading checks only that the last row is finite), or when SU2 ends with an error after the sentence. The tool's fake
   core (`test_p14_wing.py`) follows D-036's residual rule; its CL/CD test is not modelled.

   *Review of 2026-12-14 (no wing result in view).* The advisor confirms the reading. The core's CL/CD test (`measure`
   in `solver/status.cpp`: CL and CD change less than 1e-5 over the case's window, 100 rows) is a second reason, beside
   the residual row, why the literal test can differ from the reading, and it stays after D-036. Insurance, not a rule:
   the report lists under `converged_but_unsettled` every run the reading counts converged while P13's criterion with
   n = a third of the rows fails. Such a run still counts; the list is shown with the studies.

   *Audit of 2026-12-15 (no wing result in view).* The user asked whether the reading should take D-036's 0.1-order
   limit. **It does not; the reading stands.** The limit acts only when relrms[P] rose more than 0.1 orders in the very
   last iteration of a run SU2 ended at its target, at about 10 orders, where the iterative error is far below the
   mesh scatter (section 2 item 6: CL's σ 3.4 % on Draft, 2.8 % on Balanced); a run SU2 ended at its target is never
   rerun (item 3), so the limit would remove that run from its level for good (High and Fine have 3 runs and need 2),
   and the dual reporting and `converged_but_unsettled` already show every run it would change. The core needs the
   limit for any target the app is given; this study's target is fixed. **Expected instead:** the literal test will differ on runs that reach 10
   orders in about 100-200 rows, through the core's CL/CD test, not the residual: its 100-row window then still holds
   the start-up transient (D-015 skips the test only below 100 rows). Checked on SU2 8.6.0 with the core's `su2-tiny`
   case (3-D INC_EULER) at `CONV_RESIDUAL_MINVAL= -10`: SU2 stopped after 100 of 3,000 iterations with "All
   convergence criteria satisfied" (relrms[P] −10.024 and −10.120 on the last two rows, first at −10 on row 98); the
   core (develop 4e41dad) said "maxIterations": CL changed 0.192 and CD 0.182 over its window, while CL changed
   2.3e-9 over the last 50 rows and P13's criterion with n = 33 passes. V-9 went 8 orders in 75-92 iterations. The
   report now names each difference's cause from the core's `status.json` (`classification_differs_by_cause`:
   `cl_cd_test`, `rise`, `divergence`, `interrupt`, `error`, `reading`, `other`); a report line, never a rule.
   Whether the core's window should leave out the transient is a core decision for the user (a new DECISIONS entry),
   not part of this study.
3. **Reruns (4.1).** A run SU2 took to its cap (every iteration done, SU2's normal exit) without meeting its target is
   run once more from scratch on the same mesh with the cap doubled (6,000 inviscid, 8,000 RANS), whatever the core's
   verdict, a "diverged" by its residual-rise rule included. Not rerun: a run SU2 ended at its target (the same mesh
   and config would repeat it), a run SU2 stopped before its cap (a crash or SU2's own divergence stop: reported and
   excluded), and a `none` run (4.4 counts it as "limiter needed"). The rerun is the run's result; the first attempt
   stays in the evidence and in the report's run table.
4. **Fine (4.2).** A custom mesh at High's surface, minimum and wake-box sizes over √2 exactly (0.0070711, 0.0017678,
   0.042426; 4.2's table rounds them), far 2.0, growth 1.15, 45 curvature elements. The other mesh settings (wake length,
   optimisation, threads) are the default case's, as a preset leaves them (`resolve_presets`).

   *Review of 2026-12-14.* The mesher uses neither the minimum size nor the curvature elements (`mesh_plan.cpp` lists
   both under `unusedSettings`; `gmsh_script.cpp` writes `Mesh.MeshSizeFromCurvature = 0`). Fine therefore differs
   from High only in its wall size, the two distances derived from it (distMin = 2/3 of the wall size, and distMax) and
   its wake-box size. The 45 curvature elements and the minimum 0.0017678 are in Fine's case but do nothing, and the
   write-up must not credit them. Nothing computed changes: the refinement ratios come from cell counts (item 8).
5. **Far-field meshes (4.3).** Custom meshes at Balanced's sizes with the far-field size min(2.5, 1.25 f D/L): 2.5,
   1.25 and 0.625 at f = 0.5, 0.25 and 0.125; the four domain distances times f. The core warns that such domains are
   small (warnings, not errors). The tool reads D = 4 m and L = 1 m from `wing.stl` before the first mesh and stops if
   they differ.
6. **The far-field fit (4.3).** Each f's mean has the standard error s_f/√N_f of its own runs (f = 1: 4.2's Balanced
   level). The 95 % interval of b uses t with Σ(N_f − 1) degrees of freedom over the three fitted levels (12 with
   N = 5); the z interval and the fit's χ² (1 degree of freedom) are shown beside it. The fitted p is
   log₂((CL(0.25) − CL(0.5))/(CL(0.5) − CL(1))), reported only under 4.3's conditions.
7. **The pooled scatter (4.2)** is per measure (CL, CD, CMy) over the levels with at least 2 converged runs. Shown
   beside it and used by no rule: the absolute pooled s and its half-widths, because CMy about the quarter chord (the
   core's automatic moment origin) is near zero (V-1: −0.018 to −0.002), where a relative s is ill-conditioned; the
   report names any level whose mean lies inside its own s.
8. **Richardson (4.2).** h = (the mean cell count of the level's converged runs)^(−1/3); Celik et al.'s fixed-point
   iteration for p with s = sign(ε32/ε21); the extrapolated value, e_a21, e_ext21 and GCI_fine21 =
   1.25 e_a21/(r21^p − 1).
   Only when both successive differences exceed their combined half-widths; otherwise "not mesh-independent beyond the
   mesher's scatter", with the differences and half-widths.
9. **The limiter (4.4).** Pairs `Bk-inv` (or its rerun) with `Bk-none`; ΔX = default − none for CL, CD and CMy. A pair
   is left out when the `none` run is not converged ("limiter needed") or the default run is not. The limiter's share is
   the mean ΔX over 4.2's Balanced − Fine difference.
10. **Bernoulli (4.5)** for every run, from SU2's `flow.vtu` and `surface_flow.vtu`. SU2's velocity is V/V∞ here
    (`INC_NONDIM= INITIAL_VALUES`, V-3); the tool takes the scale from the volume nodes' median speed (above 5 means
    m/s) and records it. It is computed for the RANS runs too, where Bernoulli does not hold in the boundary layer; only
    the inviscid runs answer V-3's question.
11. **V-5 (4.6).** CD's pressure and friction parts from SU2's `forces_breakdown.dat`; y+ (mean and largest over the
    wall nodes) from `surface_flow.vtu`'s `Y_Plus`. The turbulent flat-plate friction estimate is not in the tool: 4.6
    wants each formula with a source fetched before use, so it belongs to the write-up. Helmbold's CL and the induced
    drag CL²/(π AR e), e 1.0 and 0.97, are computed from each level's mean CL as V-1 has them (4.7).
12. **Evidence and the internal disk.** Each mesh and run is made in `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14-wing`
    and copied to `Validation/runs/p14-wing/{meshes,runs}/NAME`; every copy is checked by SHA-256 before its working
    folder is deleted, and evidence is never overwritten (a folder without its `mesh.json` or `run.json` stops that
    mesh's chain until someone looks at it). A mesh's working folder goes after the last run on it; a mesh is restaged
    from the evidence with its `mesh-inputs.json`, which `solve run` needs in auto reference mode. A step starts only with
    `--min-free-gb` (default 3) free there; a `STOP` file in that folder stops `all` after the steps running; one
    meshing or solving command runs at a time (a lock). Every run records the three staged binaries' SHA-256 before and
    after, the wing's and the mesh's, and checks the core's `case.snapshot.json` against the plan.
13. **Workers.** `--workers N` meshes and solves N meshes' chains at a time, in the plan's order; Gmsh keeps
    `aerotrace.sh`'s 4 threads (V-2's setting) whatever N is. By the core's estimate (`mesh_estimate`, wetted area
    8.3 m²) Fine is about 3.4 M cells and 5.3 GB per SU2 run (V-1: 160 MB + 1.5 MB per 1,000 cells), so **N = 2** on
    the 24 GB machine.

    *Correction of 2026-12-14 (review; no wing run made).* "4 threads whatever N is" was not true of the tool as
    written: `Scripts/env.sh` exports `AEROTRACE_JOBS` = CPUs − 2 (8 on the 10-core Mac), `Scripts/aerotrace.sh` hands
    that to Gmsh as its thread count, and the tool sourced env.sh before every CLI call. D-019 fixes 4 (the mesh depends
    on the thread count; the app passes 4). Now every CLI call sources env.sh and then sets `AEROTRACE_JOBS=4`, an
    `AEROTRACE_TOOLS` already set in the shell is refused, and a mesh counts only when its own record says 4 (item 16).
14. **What counts as a result (review of 2026-12-14).** The CLI's exits (`cli/internal.hpp`): 0 done, 1 CLI failure,
    2 usage, 3 the engine ran and ended abnormally, logged errors or left an unusable mesh, 4 SU2 ended normally without
    convergence, 130 stopped by a signal. A mesh is a result on exit 0 or 3 and a run on 0, 3 or 4, each only with the
    CLI's JSON on stdout, without `"stopped"`, and without a signal from outside. An engine's own crash (SIGSEGV,
    SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGTRAP, SIGSYS) is its verdict and is recorded like any other. Anything else (130,
    1, 2, 126, 127, no JSON, SIGKILL or SIGTERM from outside) is not a result: no `mesh.json` or `run.json` is written,
    the working folder is moved to the temp folder's `abandoned/` with a `why.txt`, the batch halts, and the next
    attempt's record lists the abandoned attempts. `status` shows them with their size; only `clean-abandoned` deletes
    them, and the free-space guard names them. Ctrl-C or SIGTERM on the tool halts it: queued steps are cancelled, the
    steps in flight are waited for and never killed (a killed CLI leaves its engine running: `cli/process.cpp` sends
    the engine's process group SIGTERM, then SIGKILL), the lock is held until they end, and the exit is 130. Before the
    review any nonzero exit counted as the engine's verdict, so an interrupted mesh would have been recorded as failed
    for good.

    *Audit of 2026-12-15 (no wing result in view).* The allowlist matches `cli/internal.hpp`. One way through was
    left: a SIGTERM that reaches SU2 from outside the CLI. SU2 8.6.0 catches it (`COutput.cpp`: "Interrupt signal (15)
    received, saving files and exiting."), ends its loop, writes its files and exits 0 ("Exit Success (SU2_CFD)"), so
    the CLI sees a normal end and exits 4 with no signal; the run was recorded, and a run SU2 stopped before its cap is
    not rerun (item 3), so it was lost for good (8.1 to 8.5 also print "All convergence criteria satisfied", so it
    would have counted as SU2 reaching its target). Seen on a real 8.6.0 run in the cloud: killed after 75 rows, exit
    0, both "Interrupt signal" lines in its log, the core's verdict "maxIterations". Now a run whose `solver.log` has
    "Interrupt signal" is not a result (the words the core's `solver_log.cpp` looks for; SU2 prints them only from its
    SIGTERM handler and the exit blocks after it). Also: `solve status` must exit 0 with the core's JSON and its
    "state", or the run is not a result (it was recorded with no verdict); and a history row that does not parse
    (P13's reader skips a short one) no longer stops the tool with an exception: after SU2's own crash or error stop
    the run is recorded with `history_error` and counts as not converged; after SU2's normal end it is not a result
    (recorded with 0 rows, it would have skipped 4.1's rerun for good).
15. **The pause at a cap, and High's and Fine's target (review of 2026-12-14).** 10 orders on High and Fine is
    unproven: V-1 went 6 orders in 59-83 iterations, and the plate's runs reached their caps. The review's worst case,
    every High and Fine run at its cap and rerun, is about 65 hours of solver time (about 33 with 2 workers), against
    section 7's 5-6 hours; and a level with fewer than 2 converged runs has no mean, so no Richardson. Hence, with no
    rule of 4.1 changed (the pause only orders the work):
    - `all` pauses (exit 1, as a STOP) when an inviscid default-limiter run reaches its cap without SU2's target, before
      its rerun. `run NAME` then makes that rerun after a person has looked at the run's history; `all
      --no-pause-at-cap` lets every rerun go on. A RANS run (V-5) or a `none` run never pauses the batch.
    - On the T7, `run D1-inv` first, then `run H1-inv` alone, and look at its rows to the target and at the residual's
      floor (not at CL) before `all`.
    - If H1-inv stalls above 10 orders, no other wing run is made until the user decides what follows, and that
      decision is written here, dated, before the next wing run. The tool has no fallback rule.

    *Audit of 2026-12-15 (no wing result in view).* `run NAME` made the rerun at once when its own first attempt
    reached the cap, so `run H1-inv` would have spent 3,000 + 6,000 iterations before anyone looked at the floor. Now
    `run NAME` pauses like `all` when it has just taken an inviscid default-limiter run to its cap; `run NAME` again
    makes the rerun. Every `run.json` records relrms[P]'s floor (`relrms_p`: the last value, the lowest and its row,
    the first row at the target), and the pause's message prints it.
16. **Checks added (review of 2026-12-14).** (a) The mesher's own record: `mesh-inputs.json` (the case it read, the
    domain, the plan: L = 1 m, D = 4 m, wall and far sizes, growth, distMin, distMax, the box, the wake box, threads)
    and `domain.geo`'s `General.NumThreads` are compared with the plan before a mesh counts; a difference makes it not
    a result (item 14). (b) The mesh's cell count from the CLI's report (`report.cells`; it was read from the wrong key
    and always empty). (c) The far-field fit is also made with one pooled s over the three fitted levels and shown
    beside the per-level fit (each f's s comes from 5 runs, about ±35 %); the per-level fit stays the result (item 6).
    (d) The unsettled list of item 2.

    *Audit of 2026-12-15 (no wing result in view).* (a)-(d) checked against `mesh_plan.cpp`, `domain.cpp`,
    `gmsh_script.cpp`, `case.hpp` and the CLI's JSON: correct. Added (e), **one staged core for the whole batch**:
    `aerotrace.sh` restages whatever was installed since its last call, so a core or SU2 rebuilt during the batch
    would have split it between builds unnoticed (each record kept its hashes; only a change within one run was
    flagged). The first step that starts records the three staged binaries' SHA-256 in
    `Validation/runs/p14-wing/binaries.json`; a later step that finds others is not started (the batch halts; the
    tool does not carry a batch on with another core, so what follows is a person's decision, written here first),
    and a step whose binaries changed while it ran is not a result. Evidence made before `binaries.json` must have
    used the binaries staged now, or a person decides. An `AEROTRACE_CLI_STAGE` set in the shell is refused (`aerotrace.sh`
    would run the CLI and SU2 from that folder while the tool records the default one). The report names the core and
    every mesh or run not made on it.

    (f), the same day, after the P16 thread's notice of D-037 (pull request 6, not merged; no wing result in view):
    **a mesh whose wall encloses a volume more than 2 % off the surface's counts as a failed mesh (4.1).** When 4.1
    was registered, the core judged such a mesh unusable (CLI exit 3), so 4.1 counted it as a failure; D-037 makes
    2-10 % "poor" (exit 0), and its message asks to treat results on such a mesh as indicative. Such a mesh is of
    another body than the wing, not a sample of the mesh study, so the tool keeps 4.1's meaning whichever core runs
    the batch. A mesh the core calls poor for its cells is used, as before: cell quality is part of the mesh error the
    study measures. Every `mesh.json` records the core's verdict, its issue codes, the wall-volume difference and why
    a mesh failed; the report lists the failed meshes with their reasons and the poor meshes used. Draft-like meshes
    of the wing measured −0.2 to −0.4 % (`core-volmesh.md`), so the band is not expected.
