# P14 — Laminar flat plate against Blasius; the 3-D wing's mesh and far-field studies

_Specification, registered before any run that is judged (2026-12-09). The advisor reviewed the approach before it was
written (section 8). Order of work: the flat plate end to end (runs, report, VALIDATION.md, push), then the wing. The
wing waits for the weekly window if the budget stops the session first (the user's cap: 97 % weekly)._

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
   (`MARKER_FAR`). There is no symmetry or outlet marker.
2. **SU2's limiter threshold** is one constant, eps = K^1.5 = 0.011 at K 0.05, on non-dimensional primitive variables
   (`limiter-default.md` section 2). It does not shrink with the cell size, so its effect should fade as the mesh is
   refined, but a boundary layer resolved by 20-50 cells has velocity changes per cell of several times eps. SU2's own
   laminar incompressible test cases mostly use no limiter.
3. **The probe** (scratch folder, not evidence; a 864-cell mesh, 300 iterations, the current CLI): a zero-thickness
   plate with its nodes duplicated between the two sides and shared at the leading and trailing edges runs through
   `solve run` with the core's config unchanged.
   - No value is NaN or infinite. SU2 reports Cf = 0 at the two shared end nodes (their wall normals cancel; its mesh
     statistics show a face aspect ratio of 1.5e30 there and an infinite surface curvature, both diagnostics only).
   - The upper and lower sides give the same Cf to six digits.
   - **The core's verdict is "diverged" on this case**, wrongly: the free stream satisfies the discrete equations
     exactly at iteration 0 (the plate has no thickness), so SU2's first pressure residual is 1e-17 and the core
     measures every later residual against it. SU2's own relative residual (against its largest value) is not
     affected. The core's verdict is therefore recorded but not used for the plate (section 4.3).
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

- **Geometry.** A zero-thickness plate on y = 0 from x = 0 to x = L, L = 1 m, wetted on both sides, in a rectangle
  x ∈ [−5 L, 6 L], y ∈ [−5 L, 5 L]. Markers: the plate is `wall`; the whole outer boundary is `farfield`. The core's
  config is used as written, with no line changed.
- **Flow.** α = 0, U = 30 m/s, ρ = 1.225 kg/m³, μ = ρ U L / Re_L with **Re_L = 1e5** (manual fluid, as P13 set its
  viscosity). Re_x runs from 0 to 1e5 along the plate; the flow is laminar by construction (laminar solver).
- **Reference values (manual).** Length 1 m, area 1 m² (2-D: per metre of span), moment origin (0, 0, 0).

### 3.2 Meshes: one structured family, nested, r = 2

Written by the tool (`Validation/tools/p14_validation.py`, section 6) in SU2's native format: quadrilaterals, the
plate's interior nodes duplicated between the sides, its two end nodes shared. Each segment maps a parameter s ∈ [0, 1]
to x or y by one fixed function; level k samples it at N·2^k points. Every node of a coarser level is therefore a node
of every finer level (exact nesting).

| Segment | Mapping | Cells on L1 (L2, L3: ×2, ×4) |
|---|---|---|
| plate, 0 ≤ x ≤ L | x = L (s − A sin(2πs)/(2π)), A = 0.97: fine at both ends, end cells 1.5 % of the middle ones | 64 |
| upstream, −5 L ≤ x ≤ 0 | x = −X (e^{b s} − 1)/(e^b − 1), X = 5 L | 24 |
| wake, L ≤ x ≤ 6 L | x = L + X (e^{b s} − 1)/(e^b − 1), X = 5 L | 24 |
| normal, 0 ≤ \|y\| ≤ 5 L | y = Δ₁ (q^{48 s} − 1)/(q − 1), Δ₁ = 1e-4 L, q from y(1) = 5 L (q ≈ 1.21) | 48 per side |

Every map has a finite, non-zero slope at the plate's ends. The upstream and wake maps take b so that their slope per
cell at the junction equals the plate map's (1 − A) L / 64 per L1 cell. The spacing ratio across the leading and
trailing edges is then the same on every level and tends to 1; a map with zero slope there (a cosine) would make the
jump grow with refinement.

Cells: **L1 10,752, L2 43,008, L3 172,032.** On L1 about 12 cells lie inside the Blasius δ99 at x = 0.1 L (Re_x 1e4),
about 50 on L3. The tool checks the nesting (L1's coordinates found exactly in L2 and L3), the orientation and the
marker counts before any run.

**Domain check.** L2's family with every outer distance doubled: each outer segment's map continued past s = 1 by
the whole number of L2 cells that first reaches twice its distance (x to at least −10 L and 11 L, y to at least
±10 L). The near-plate nodes are the same as L2's. It measures the far-field boundary's effect; it is not a level.

### 3.3 The reference: Blasius, computed here

The tool solves f''' + ½ f f'' = 0, f(0) = f'(0) = 0, f'(∞) = 1 (η = y √(U/(ν x))) by shooting on f''(0) with RK4
(step 1e-3, to η = 20), and checks f'(20) = 1 within 1e-10. From the solution, by the boundary-layer derivation:
- Cf(x) = 2 f''(0)/√Re_x (0.664…/√Re_x);
- u/U = f'(η); v √Re_x / U = ½ (η f' − f), with the edge value ½ β, β = lim (η − f);
- per side, the plate's integral 2·2 f''(0)/√Re_L (1.328…/√Re_L).

Its f''(0) must match a literature value read from a source (not from memory) to six digits; the source is cited in
the report. Blasius is the first-order boundary-layer solution: near the leading edge (Re_x small) and the trailing
edge it is not the Navier-Stokes answer, which is why the window below leaves both ends out.

### 3.4 Runs

| Run | Mesh | Limiter | Cap |
|---|---|---|---|
| A-L1, A-L2, A-L3 | L1, L2, L3 | the core's default (Venkatakrishnan, K 0.05) | 20,000; 40,000; 80,000 |
| N-L1, N-L2, N-L3 | the same files | `none` (a case setting the core supports) | the same |
| D-L2 | L2 with the doubled domain | default | 40,000 |

- **Stopping.** Residual target 11 orders (`residualReduction` 11: SU2 stops at relrms[P] ≤ −11), or the cap.
- **Rerun rule (P13's).** A run that misses the criterion (section 3.5) at its cap is rerun once from scratch with the
  cap doubled. A second miss is reported as not converged and gives no figures. Restarts are never evidence.
- **Divergence.** SU2 does not finish, or the last history row holds a number that is not finite. A diverged run is
  not rerun. If an N run diverges, the limiter is recorded as needed for robustness on that level.
- **Evidence.** `Validation/runs/p14-2026-12-09/` (git-ignored), one folder per run: the case, config, `mesh.su2` and
  its `mesh.json` (level, parameters, SHA-256), SU2's log, history, breakdown and both VTU files, the core's status,
  and `run.json` (command, exit codes, seconds, the three binaries' SHA-256). Never overwritten. The report goes to the
  tracked `Documentation/reports/validation-p14/`.

### 3.5 Convergence

A run counts only if it passes **P13's criterion** (`p13_criterion`, `validation-naca0012.md` 4.2) on SU2's own
history: over the last n iterations the worst relrms[P] ≤ −4, CL and CD spans ≤ 1e-5 and 1e-6, and extrapolated drift
≤ 1e-4 and 1e-5; n = 1000, or a third of the rows when SU2 reached its target in fewer than 3,000 iterations. The
core's verdict is shown beside it but not used (fact 3).

### 3.6 Error figures (fixed before any result)

**Where.** Cf is SU2's wall `Skin_Friction_Coefficient`, x component, on the upper side. The **window** W is
0.1 L ≤ x ≤ 0.8 L (Re_x 1e4 to 8e4). The **stations** are the plate's L1 nodes i = 20, 24, 32, 40 (s = 0.3125,
0.375, 0.5, 0.625; x ≈ 0.1699, 0.2658, 0.5, 0.7342 L): nodes on every level, so no interpolation.

1. **Cf error per level.** e(x) = Cf/Cf_Blasius − 1 at every wall node in W: RMS, largest |e| (and where) and signed
   mean.
2. **Mesh convergence at the stations.** Observed order p = ln|(f1 − f2)/(f2 − f3)| / ln 2 from L1, L2, L3, the
   Richardson value f3 + (f3 − f2)/(2^p − 1) and the fine-grid GCI = 1.25 |f3 − f2| / (2^p − 1) / |f3| (Roache). Valid
   only if the three values change monotonically and 0.5 ≤ p ≤ 4; otherwise the station gets no extrapolated value
   and its uncertainty is the L1-L3 spread.
3. **Velocity profile** at x = 0.5 L (the station's node column): u/U against f'(η) for η ≤ 8, the largest absolute
   difference. v √Re_x/U at the node nearest η = 8 against ½(η f' − f) there: reported, not judged (it depends on the
   far field).
4. **Total drag**, both sides, from SU2's history: reported beside 2 × 2·2 f''(0)/√Re_L, **not judged**. The leading
   edge's singularity and the finite plate's trailing edge change the total by amounts this specification does not
   source.
5. **Domain.** RMS over W of Cf(D-L2)/Cf(A-L2) − 1, reported as the far-field part of the uncertainty.

**Self-checks, before any error figure is read** (a failure stops the evaluation and is reported):
- upper and lower Cf equal within 1e-4 relative at every node in W (the flow is symmetric);
- SU2's Cf vectors times each wall node's dual length (half its two wall edges; zero at the shared end nodes, as SU2
  has it), summed over both sides, reproduce the history's CD within 1e-5 relative;
- the Blasius solve's own checks (section 3.3).

**Verdict (A runs, the app's default numerics).**
- ✅ if every A run converges, L3's RMS error over W ≤ 1.0 % and its largest ≤ 2.0 %, every station with a valid
  extrapolation is within 1.0 % of Blasius, and the L3 profile error ≤ 0.01;
- ⚠️ if L3's RMS error ≤ 3 % but a condition above fails;
- ❌ otherwise, or if any A level fails to converge (the mesh study is then void).

### 3.7 The limiter default on the plate (D-033's independent check)

- **Measures, per level:** ΔK = RMS error of A − RMS error of N over W (percentage points), and the paired
  RMS over W of (Cf_A − Cf_N)/Cf_Blasius.
- **Rule.** K 0.05 counts as **costing accuracy on the plate** if ΔK > 0.5 percentage points on L3, or if A's RMS error
  does not fall from L1 to L3 while N's does. That is reported to the user as an open decision (for example: no limiter
  for laminar runs). P14 changes no code.
- **What it cannot show.** The plate's flow runs along the mesh axes, so it says nothing about D-033's frame dependence.

## 4. Part B — the 3-D wing, inviscid, through the app's path (registered now, run after Part A)

### 4.1 Case

The tracer wing `Validation/runs/gmsh-dev/wing.stl` (rectangular NACA 0012, chord 1 m, span 4 m, closed trailing edge,
flat tips; the geometry of V-1, V-2, G4 and V-9; its SHA-256 recorded). The limit of every study here is that faceted
body, not the smooth wing. `case default` with α 5°, inviscid, 30 m/s, standard air, auto reference values (through
`--geometry`), residual target 10 orders, cap 3,000. Converged: the core's verdict "converged" (there is no slit
artifact in 3-D) and SU2 reaching the target; P13's criterion with n = a third of the rows is shown beside it.

### 4.2 Mesh study

| Level | Settings | Meshes |
|---|---|---|
| Draft | preset | 5 |
| Balanced | preset | 5 |
| High | preset | 3 |
| Fine | Custom: High's lengths halved (surface 0.005, min 0.00125, wake box 0.03), far 2.0, growth 1.15, curvature elements 64 | 2 |

Fine runs only if the core's own estimate (`mesh-inputs.json`/the mesh estimate) predicts ≤ 6 M cells; otherwise Fine
uses surface 0.007, min 0.00175, wake box 0.042 (High's lengths over √2). That choice is made from the estimate alone.

**Measures:** per level the mean and sample s of CL, CD and CMy, the cell count, and the 95 % half-width t·s/√N. Each
preset's difference from the finest level's mean, with both half-widths. Richardson on the means only if they change
monotonically with h = cells^(−1/3) and the differences exceed the half-widths. **Allowed outcome:** "not
mesh-independent beyond the mesher's scatter", with the numbers.

### 4.3 Far-field distance

At Balanced sizes, the domain distances scaled by f ∈ {0.125, 0.25, 0.5} (5 meshes each); f = 1 is the Balanced level
of 4.2. The far-field effect is expected to be small at f = 1 (an image-vortex estimate gives about 0.1 % in CL), far
below the scatter, so it is **measured where it is large and extrapolated**: the trend of the means over f = 0.125,
0.25, 0.5 is fitted as a + b f^(−p) (p from the three means when they change monotonically, else p = 2 stated as an
assumption), and the default domain's error is reported as b at f = 1, with the f = 1 mean as a check. A difference
inside the scatter is reported as "below resolution".

### 4.4 The limiter default on the wing

The five Balanced meshes solved again with limiter `none`. Paired differences (same mesh) remove the mesher's scatter:
mean and s of ΔCL and ΔCD. Reported as the limiter's share beside the mesh error.

### 4.5 V-3's open check (Bernoulli)

For every wing run, Cp + |V/V∞|² over the volume nodes (5th and 95th percentiles, and the share of nodes above 1.05) and
the wall nodes' largest |V/V∞| against √(1 − Cp_min). Whether V-3's near-wall inconsistency shrinks with the mesh.

### 4.6 V-5, minimal (the user's yes)

The first Draft mesh and the first Balanced mesh of 4.2 solved with `ransSA` through the core's RANS path (its config,
no prism layers), cap 4,000, target 10. Reported: CL, CD with SU2's pressure and friction parts, y+ (mean and largest),
the verdicts. Context only: the inviscid means of 4.2, and a turbulent flat-plate friction estimate with a form
factor, each formula with a source fetched before use. Not judged: there is no reference for this wing in RANS.

### 4.7 Context for the wing, never a gate

Helmbold's lift slope (V-1: CL 0.339 at 5°) and the induced drag CL²/(π A e), as V-1 has them. No new reference is
written for the wing: it is a study of the app's numerical error.

## 5. VALIDATION.md at the end of P14

- New entries: **V-10** the flat plate (the planned "V-3" clashes with the finished V-3); **V-4** the wing's mesh and
  far-field studies (the planned id, its scope as in section 4); **V-5** the minimal RANS run; **V-6** marked done by
  the cross-check the CLI runs (`Scripts/cli-e2e.sh`, the core's integration against SU2 within 1e-5), with a pointer.
- The Planned table resolved, V-1's missing reference and V-3's open check answered or carried forward, and a short
  summary at the top: what each physics and preset can be trusted for, with the error figures.
- Whatever does not run before the budget stop is listed in NEXT_SESSION.md with its exact command.

## 6. Tool

`Validation/tools/p14_validation.py` (standard library, Apple's Python, as P13's), importing P13's readers and
`p13_criterion`:
- `blasius` — the reference solve and its checks;
- `mesh LEVEL [--domain2]` — writes and checks a plate mesh;
- `run NAME --level L --limiter default|none [--domain2] --cap N` — case, `solve run` through the CLI, status, evidence;
- `report` — section 3.6-3.7 from every evidence folder, to `report.json`/`report.md` there and in
  `Documentation/reports/validation-p14/`;
- the wing commands follow when Part B starts.

It runs from the main checkout (its `Build/core/install`), like P13's driver; edits are made in the worktree.

## 7. Cost

- **Compute.** Plate: L1 about 10k cells, L3 172k; at about 2 µs per cell and iteration and an unknown 5,000-20,000
  iterations, L3 takes 0.5-2 hours. The seven runs fit in about 2-3 hours with runs in parallel. Wing: Draft and
  Balanced runs take minutes; High about 10 minutes; Fine up to an hour each; about 4-5 hours in all, less in parallel.
- **Usage.** Weekly 87 % at the start. Specification, its review and Part A are expected to fit under 97 %; Part B is
  registered here so that a later session runs it unchanged.

## 8. Review

- **Advisor, before writing (2026-12-09):** ask the user for the budget and V-5 (done, section 1); probe the slit
  mesh's end nodes, 2-D laminar and the staged CLI first (done, fact 3-4); register the far field as a trend plus a
  bound, and allow "not mesh-independent beyond the scatter" (sections 4.2-4.3); keep `wing.stl`; judge local Cf, not
  total drag, unless the finite-plate corrections are sourced (3.6 item 4); no self-written vortex-lattice reference;
  the limiter comparison on every level (3.4, 3.7); the Cf-to-CD self-check (3.6); the plate end to end before any wing
  run.
- Independent review of this specification: to follow.
