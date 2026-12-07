# AEROTRACE — Validation

What has actually been run, against what, and how far the numbers can be trusted.
Nothing here is a claim of research-grade accuracy. Every entry states its limits.

Status legend: ✅ run and assessed · 🚧 partly done · ⬜ planned.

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
| V-7 | NACA 0012, 2-D RANS (SA), M 0.15, Re 6 million, α = 0, 10, 15° | NASA Turbulence Modeling Resource 2DN00 (CL, CD, Cp; Cf optional) | 🚧 P13 in progress: `Documentation/reports/validation-naca0012.md` (was planned as V-2, which the finished repeatability case already uses) |
| V-3 | Laminar flat plate | Blasius skin friction | ⬜ |
| V-4 | Wing of V-1 with leading-edge refinement and a larger far field | V-1, lifting-surface theory | ⬜ |
| V-5 | Wing of V-1, RANS-SA without prism layers | to quantify how wrong viscous drag is on tetrahedra | ⬜ config exists, not run |
| V-6 | Independent surface integration of forces vs the solver's own | SU2 forces breakdown | ⬜ (needs the results module) |
