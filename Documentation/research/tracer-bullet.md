# Tracer bullet: first SU2 runs on the NACA 0012 wing

Date: 2026-11-11. Author: tracer-bullet engineer. Status: **BLOCKED / PARTIAL, NO SOLVER RUN**.

Case: rectangular NACA 0012 wing, chord c = 1 m, span b = 4 m (AR = 4, S = 4 m^2), ISA sea level
(rho = 1.225 kg/m3, mu = 1.789e-5 Pa.s, 288.15 K, 101325 Pa), |V| = 30 m/s, alpha = 5 deg.
Wind axes: X downstream, Y spanwise, Z up. Freestream (29.885840, 0, 2.614672) m/s.
Re_c = 2.054e6, q = 551.25 Pa.

## 1. Bottom line

* No SU2 simulation was run, so this note has **no** residuals, CL, CD, CMy, wall times,
  memory figures, observed array names or observed stop-signal behaviour. Everything in
  sections 5 to 8 that is not marked "observed" comes from the v8.6.0 source or from hand
  calculations, and is labelled that way.
* Two independent blockers, both confirmed again in this session:
  1. **No runnable SU2_CFD exists.** `find R -name 'SU2_CFD*'` (outside the source tree) finds
     only the official `Dependencies/su2-official-bin/bin/SU2_CFD` (x86_64, `codesign -dv`:
     "code object is not signed at all"). Running it was refused by the permission classifier
     in the SU2 session (code from an external source). The from-source build
     (`Scripts/build-su2.sh`, which writes to `R/Build/su2` and `R/Solvers/su2`, outside the
     locations this task owns) was refused in the SU2 session and in the earlier tracer session.
     I did not retry either refused action.
  2. **Ad-hoc-signed processes cannot do file I/O on the T7 volume.** My probe
     `Validation/runs/tracer-probe/t` (clang-built, `Signature=adhoc`, flags
     `adhoc,linker-signed`) printed, this session:
     `open in.txt: Operation not permitted` and `create out: Operation not permitted`
     (in an earlier session it could still create a file but not reopen it). Every file on the
     SSD carries `com.apple.provenance`. `security find-identity -v -p codesigning` reports
     "0 valid identities found", so a locally built SU2_CFD could not be signed with a real
     identity either. **Even a successful arm64 build would therefore fail to read the .cfg and
     the mesh** when run directly from the SSD. Rosetta is present (`arch -x86_64 /usr/bin/true`
     ran), but the unsigned x86_64 binary would get the same ad-hoc treatment.
* What IS ready: the mesh (reused, identical configuration), both .cfg files with every option
  checked against the v8.6.0 sources, exact run/inspect/signal commands
  (`Validation/tracer/README.md`), and the pre-computed plausibility targets (section 6).

## 2. What is needed to unblock (pick one)

1. Grant a permission rule that allows building SU2 (meson + ninja, about 10 to 20 min on 10 cores)
   **and** run the binary from a process that may open SSD files. Options, best first:
   a. Sign SU2_CFD with a Developer ID / Apple Development identity (none exists on this
      machine; the Gmsh note shows Developer-ID-signed tools are not affected). This is also what
      the shipped app needs.
   b. Same trick as `MeshingTools/gmsh-run.py`: build SU2 as a shared library
      (or the pywrapper `pysu2`, which needs SWIG, not available without Homebrew) and drive it
      from Apple-signed `/usr/bin/python3` via ctypes, so all file I/O happens in the python3
      process. The Gmsh colleague proved python3 can dlopen an ad-hoc dylib from the SSD.
   c. Run SU2_CFD from a normal Terminal session (outside the agent sandbox) to check whether the
      EPERM restriction exists there at all.
2. Decide who owns `R/Build/su2` and `R/Solvers/su2`; this task may not write there.

## 3. Commands (exact; see `Validation/tracer/README.md` for the full blocks)

```sh
cd /Users/theodor/T7/aerotrace && source Scripts/env.sh
SU2=$AEROTRACE_SOLVERS/su2/bin/SU2_CFD              # does not exist yet
cd Validation/runs/tracer-euler && cp ../../tracer/wing_inc_euler.cfg .
/usr/bin/time -l $SU2 wing_inc_euler.cfg > $AEROTRACE_LOGS/tracer-euler.log 2>&1
```
Case B is identical with `tracer-rans` / `wing_inc_rans_sa.cfg`, guarded by a 600 s SIGTERM.

## 4. Mesh (step 1) - reused, not regenerated

`Validation/runs/tracer-mesh/wing.su2` is a byte-identical copy of the Gmsh colleague's
`Validation/runs/gmsh-dev/wing.su2` (SHA-256 prefix `54f2d368b2e4aa9f9f81`), made from exactly this
geometry (NACA 0012, c 1 m, b 4 m, 4-solid STL with TE/tip curves) with the recipe defaults.
A fresh Gmsh run was refused by the classifier in the earlier tracer session, so I did not mesh again.
Numbers copied from `Logs/gmsh-wing-final.log` and the colleague's report:

| Item | Value |
|---|---|
| Sizes | lc_wall 0.03 m, lc_wake 0.12 m, lc_far 2.0 m, dist_min 0.02, dist_max 6.0, 8 threads |
| Domain box | x -10..21 m (10 c upstream, 20 c downstream), y -12..12 m (10 c beyond tips), z -10..10 m |
| Nodes / tets | NPOIN= 38048, NELEM= 195436 (all tetrahedra, no prism layer) |
| Markers | wall 22036 triangles, farfield 2238 triangles; 134 wall nodes on the TE |
| Quality | ICN worst/avg 0.234/0.786, IGE 0.205/0.808, gamma min 0.0616 (2 tets < 0.1) |
| Time | 3D step "Wall 0.618366s"; whole run "From start: Wall 1.58576s, CPU 7.30927s" |

## 5. Configuration choices (checked against the v8.6.0 source, not yet run)

Common to both cases: `INC_DENSITY_MODEL= CONSTANT`, `INC_ENERGY_EQUATION= NO`,
`INC_VELOCITY_INIT= (29.885840, 0, 2.614672)`, `AOA= 5.0` (consistent with that vector),
`INC_NONDIM= INITIAL_VALUES`, `REF_AREA= 4.0`, `REF_LENGTH= 1.0`, moment origin (0.25, 0, 0),
`MARKER_MONITORING`/`MARKER_PLOTTING= ( wall )`, `MARKER_FAR= ( farfield )`,
`OUTPUT_FILES= ( RESTART, PARAVIEW, SURFACE_PARAVIEW, SURFACE_CSV )` (PARAVIEW = binary .vtu),
`WRT_FORCES_BREAKDOWN= YES`, `HISTORY_WRT_FREQ_INNER= 1`, `OUTPUT_WRT_FREQ= 250`,
FGMRES + ILU(0), stop at `REL_RMS_PRESSURE` < -4 (CONV_STARTITER 10).

| Option | Case A `INC_EULER` | Case B `INC_RANS` + SA |
|---|---|---|
| Wall BC | `MARKER_EULER= ( wall )` | `MARKER_HEATFLUX= ( wall, 0.0 )` |
| Convection | FDS, MUSCL, Venkatakrishnan K = 0.05 | same; turbulence SCALAR_UPWIND 1st order |
| Gradients | GREEN_GAUSS | WEIGHTED_LEAST_SQUARES |
| CFL | 10, adaptive (0.5, 1.2, 5, 200) | 5, adaptive (0.5, 1.1, 2, 100) |
| Lin. solver tol / iters | 1e-2 / 10 | 1e-3 / 10 |
| ITER | 1500 | 3000 (plus a 600 s SIGTERM guard) |
| VOLUME_OUTPUT | COORDINATES, SOLUTION, PRIMITIVE | + VORTEX_IDENTIFICATION |
| Turbulence inflow | - | `FREESTREAM_NU_FACTOR= 3.0` |

Source facts behind these choices:
* `PRESSURE_COEFF` ("Pressure_Coefficient") is in the PRIMITIVE group (CFlowIncOutput.cpp:351),
  so Cp is available for Euler too.
* Vorticity and Q-criterion (group VORTEX_IDENTIFICATION, CFlowOutput.cpp:1626-1634) are only
  registered when `config->GetViscous()` is true, so they are **not valid for INC_EULER** and are
  requested only in case B. The app must compute them itself from the velocity field for Euler.
* `Y_PLUS`, skin friction and heat flux are PRIMITIVE fields only in viscous runs
  (CFlowIncOutput.cpp:355-367).
* The "CL converged to 1e-4 over 50 iterations" criterion cannot be ORed with the residual
  criterion inside SU2 (multiple CONV_FIELDs are ANDed), so it must be checked by the app from
  history.csv, which then stops SU2 with SIGTERM.

## 6. Plausibility targets (hand calculation, to compare against once runs exist)

| Quantity | Value | Source |
|---|---|---|
| Lift slope, AR 4 (Helmbold) | 3.883 /rad | a = 2 pi A / (2 + sqrt(A^2 + 4)) |
| CL at 5 deg | 0.339 (accept 0.30 to 0.42) | a * 0.08727 |
| Lift at CL 0.339 | 747 N | q S CL |
| CDi = CL^2 / (pi A), e = 1 | 0.0091 (0.0072 to 0.0140 over the CL band) | lifting line |
| Euler CD expected | about CDi plus spurious entropy/numerical drag (no physical friction) | |
| Flat-plate friction, 2 sides, turbulent / laminar | CDf 0.0081 / 0.0019 | 0.074 Re^-0.2, 1.328 Re^-0.5 |
| First-cell y+ on this mesh | about 2000 (y = 0.0245 m, u_tau 1.211 m/s) | 1/7-law Cf 0.00326 |
| Wall spacing for y+ = 1 | 1.2e-5 m | nu / u_tau |

Expected deviations to look for: (1) the far-field box is only 10 c above/below and beside the tips,
and the far-field BC fixes the freestream there although the trailing vortices still induce
velocity, so CL may be a few percent off the free-air value; (2) lc_wall 0.03 m gives only about
33 surface points per chord, with a coarse LE, so the suction peak is clipped and CL tends to be low;
(3) Venkatakrishnan limiting and first-order behaviour near the sharp TE add numerical dissipation,
which shows up as spurious drag (Euler CD above CDi) and a weaker tip vortex.

Case B on this mesh: y+ near 2000 means the boundary layer is not resolved at all (no prism layer,
SA without wall functions needs y+ about 1). The wall shear stress is then computed across a single
2.5 cm cell, so skin-friction drag is badly wrong (usually far too low compared with the 0.0081
turbulent estimate) and the pressure drag picks up artefacts. Treat case B only as a pipeline and
robustness test, not as a drag prediction.

## 7. Results tables (to be filled; nothing measured)

| Iter | log10 RMS P | log10 RMS Vx | CL | CD | CMy |
|---|---|---|---|---|---|
| 50, 100, ... | not run | not run | not run | not run | not run |

| Run | Iterations | Wall time | Peak RSS | CL | CD (p / f) | CMy | y+ range |
|---|---|---|---|---|---|---|---|
| A Euler | not run | - | - | - | - | - | n/a |
| B SA-RANS | not run | - | - | - | - | - | - |

## 8. Output names expected from the source (NOT observed)

Volume fields registered by CFlowIncOutput.cpp for this setup (energy equation off):
`Pressure`, `Velocity_x/_y/_z` (SOLUTION), `Pressure_Coefficient` (PRIMITIVE); case B adds
`Nu_Tilde`, `Laminar_Viscosity`, `Skin_Friction_Coefficient_x/_y/_z`, `Heat_Flux`, `Y_Plus`,
`Vorticity_x/_y/_z`, `Vorticity`, `Q_Criterion` (and eddy viscosity from the turbulence output).
The ParaView XML writer searches for `_x` suffixes (CParaviewXMLFileWriter.cpp:162, 289) and
writes such triples as one 3-component array, so the .vtu files will most likely contain `Velocity`
and `Skin_Friction_Coefficient` as vectors, not the `_x` names. **Verify with**
`grep -a -o 'Name="[^"]*"' flow.vtu | sort -u` once a run exists. history.csv header: not observed.

Stop signals, expected from source only: COutput.cpp:175-177 installs a SIGTERM handler, and
CSinglezoneDriver.cpp:70 ends the iteration loop, after which the final restart and visualisation
files are written and the process exits normally. No SIGINT handler was found, so SIGINT should kill
the process at once and leave only history.csv up to the last iteration and files from the last
OUTPUT_WRT_FREQ (250) write. The app should therefore always stop SU2 with SIGTERM.

## 9. Recommended presets (provisional, from source and theory, not from observed runs)

**Draft (inviscid, INC_EULER)**: FDS + MUSCL + Venkatakrishnan (K 0.05), Green-Gauss gradients,
implicit Euler, adaptive CFL 5 to 200 starting at 10, FGMRES + ILU(0) at 1e-2 with 10 iterations,
stop at a 4-order drop of the pressure residual or 1500 iterations, plus an app-side CL Cauchy check
(1e-4 over 50 iterations) that sends SIGTERM. Reason: these are SU2's standard robust settings for
incompressible external flow on unstructured tets; a loose linear-solver tolerance keeps each
iteration cheap, which matters more than per-iteration accuracy in a steady pseudo-time march.
Volume output: COORDINATES, SOLUTION, PRIMITIVE (vorticity/Q computed by the app).

**Balanced (INC_RANS + SA)**: as Draft, but weighted least-squares gradients, first-order turbulence
convection, adaptive CFL 2 to 100 starting at 5, linear tolerance 1e-3, 3000 iterations or a
wall-time limit, VORTEX_IDENTIFICATION output. **It must not run on a mesh without a prism layer**:
the app should refuse or warn when the estimated first-cell y+ exceeds about 5 (or enable SU2 wall
functions and accept y+ 30 to 300). For this case y+ = 1 needs about 1.2e-5 m first-cell height.

These numbers must be revalidated by real runs; nothing here has been observed converging.

## 10. Problems and fixes

| Problem | Status / fix |
|---|---|
| No arm64 SU2_CFD; build and official binary blocked by the permission classifier | Open. Needs a permission rule and an owner for R/Build and R/Solvers. |
| Ad-hoc binaries get EPERM on SSD file I/O (worse this session: even file creation fails) | Open. Developer-ID signing, or run SU2 as a dylib inside /usr/bin/python3 like gmsh-run.py. |
| No codesigning identity on this machine | Open. Needed for (a) above and for the shipped app. |
| Gmsh re-run refused in the earlier tracer session | Worked around: reused the identical mesh. |
| Vorticity/Q not available for INC_EULER | Fixed in cfg: requested only for RANS; app computes them for Euler. |
| CL Cauchy and residual criteria cannot be ORed in SU2 | Design: app monitors history.csv and sends SIGTERM. |
| Tet-only mesh unusable for RANS drag (y+ about 2000) | Need a working prism-layer recipe (the colleague's only works with Delaunay, TE unverified). |

## 11. Files

* `Validation/tracer/wing_inc_euler.cfg`, `Validation/tracer/wing_inc_rans_sa.cfg`, `Validation/tracer/README.md`
* `Validation/runs/tracer-mesh/wing.su2` (mesh copy)
* `Validation/runs/tracer-probe/` (file-access probe: t.c, t, in.txt)
* Not created because nothing ran: `Validation/runs/tracer-euler/`, `tracer-rans/`, `Logs/tracer-*.log`.
