# The default limiter coefficient: a study registered in advance (D-032)

_2026-12-08 · P13's side session. Registered before any of its runs; anything changed after the commit that adds this
file is dated in section 9._

## 1. Question

Which coefficient K of SU2's Venkatakrishnan limiter should the core write by default? Today it writes 0.05
(`Source/Core/src/solver/su2_config.cpp`, `write_numerics`). The user left the choice to the session, quality before
speed (D-032).

Two findings of V-7 (`Documentation/VALIDATION.md`) raise it. Neither is evidence by P13's standard.
- **D4.** On one mesh the answer depends on the angle between the free stream and the Cartesian axes. (b)'s L1 mesh,
  turned 10° node by node and run with the flow along X, gives CL 1.022618 and CD 0.0083293. Unturned, with the flow
  turned, it gives 1.066851 and 0.0138999: 4.1 % in CL and 56 counts (40 %) in CD.
- **D2 and D3.** With the flow along X, restarts at K 1.0 close most of the pressure-drag gap to CFL3D.

That D4 and the limiter share a cause is a hypothesis. No run at a larger K has had the flow at an angle to the axes.

## 2. What SU2 8.6.0 does (its source, `Dependencies/src/SU2`)

- **The threshold is one constant for the whole mesh.** `CLimiterDetails<VENKATAKRISHNAN>` uses
  eps² = (K · L)³, with L = `RefElemLength` = 1 m (`CConfig.cpp` 5348; not a config option). So eps² = K³:
  1.25e-4 at K 0.05, 0.027 at 0.3, and 1 at 1.0. The limiter function is
  φ = (y + Δp) / (y + 2p²), with y = Δ(Δ + p) + eps² (`venkatFunction`). φ stays near 1, with no limiting, where the
  changes p and Δ are small against eps = K^1.5: 0.011 at 0.05, 0.16 at 0.3, 1 at 1.0.
- **What it limits.** The incompressible solver's primitive variables, which `INC_NONDIM= INITIAL_VALUES` (the core's
  setting) makes non-dimensional: velocity by |V∞| and pressure by ρV∞² (`CIncEulerSolver.cpp` 431-436; Length_Ref 1
  m). A coefficient therefore acts alike at any speed, density or model size. Because eps does not shrink with the
  cell size, the limiter fades as a mesh is refined, at any K.
- **Each Cartesian velocity component is limited separately.** This can make the answer depend on the frame, the
  hypothesis behind D4.
- **SU2's own test cases** use 0.01 (`TestCases/incomp_rans/naca0012`) and 0.05 (Ahmed body). Most of its laminar
  incompressible tests use no limiter.
- **No limiter** diverged in P13, from scratch at CFL 10 (`attempts/`) and from a converged restart (D1, within 17
  iterations).

## 3. Candidates

_Amended: section 9, A2 (adds 0.1) and A5 (one bisection step)._

K = **0.05** (today), **0.3** and **1.0**. 0.3 lies between the two in eps (0.16 between 0.011 and 1), so the outcome
need not be all or nothing.

**Not studied:**
- the Venkatakrishnan-Wang form, which scales eps with each variable's range: the variables are already
  non-dimensional;
- no limiter, which diverged;
- other limiters.

## 4. Common setup

- **Case, criterion, numerics:** P13's unchanged (`validation-naca0012.md`):
  - TMR's 2DN00 at M 0.15 and Re 6 million, RANS-SA;
  - the core's config, fixed CFL 10, residual target 14, so the cap decides;
  - the iterative-convergence criterion of section 4.2 over the last 1,000 iterations.
- **Config changes.** Each run changes the core's config only in named lines: `VENKAT_LIMITER_COEFF` for K, and
  `INC_VELOCITY_INIT` for (b). The driver checks that no other line changed.
- **Meshes: V-7's own files, reused byte for byte,** so K is the only difference from V-7. In (b) one unrotated mesh
  per level serves every angle (D-031).

  | Level | File (in `Validation/runs/p13-naca0012-2026-12-07/`) | Cells | SHA-256 starts |
  |---|---|---|---|
  | L1 | `L1-a10-xcheck/mesh.su2` | 64,706 | `92b301f15e50` |
  | L2 | `L2-a10-b/mesh.su2` | 144,220 | `cbed5b591f9e` |
  | L3 | `L3-a10-b/mesh.su2` | 323,470 | `22e1991f81bf` |

- **Variants:**
  - **(b):** the unrotated mesh, with the free stream turned by α;
  - **(r):** the same mesh turned α nose-up about the quarter chord, node by node (D4's construction), with the flow
    along X and the config unchanged at α 0.

  (b) and (r) are one mesh in two frames.
- **Rerun rule.** A run that misses the criterion at its cap is rerun once, from scratch, with its cap doubled. The
  rerun follows from this rule, not from its values. A second miss is reported as not converged and gives no figures.
  Restarts are never evidence.
- **Divergence.** A run diverges when SU2 does not finish, or the last line of its history holds a number that is not
  finite. A diverged run is not rerun, since a larger cap cannot help it. Its K fails G1 in stage 1 and G2 in stage 2.
- **Evidence.** `Validation/runs/limiter-study-2026-12-08/` (git-ignored, mirrored as data). The report and tables
  go to `Documentation/reports/limiter-default/` (tracked). V-7's folder and report are not touched.
- **Driver.** `Validation/tools/p13_naca0012.py` with:
  - `run … --evidence DIR --mesh-from FILE --venkat-coeff K [--crosscheck | --rigid]`;
  - `study DIR`.
- **Determinism check.** The K 0.05 pair repeats `L1-a10-xcheck` and D4 through the driver. Identical inputs must give
  identical histories; if they do not, that is resolved before anything else is read.

## 5. Stage 1: the frame test on L1 at 10°

_Amended: section 9, A3 and A4 (frames 45° and 90°, FD per quantity)._

Six runs: K ∈ {0.05, 0.3, 1.0} × {(b), (r)}. Each uses the L1 mesh at α 10° with a cap of 30,000 (P13's for L1).

Each K gets a frame difference FD(K) = max(|CL_b − CL_r| / CL_b, |CD_b − CD_r| / CD_b). Its two runs must both
converge. On V-7's numbers, FD(0.05) = 40 %, from CD.

The frame difference **counts as removed** if |CD_b − CD_r| ≤ 1 count and |CL_b − CL_r| ≤ 0.2 % of CL_b. The noise
floor is about 0.2 counts: leftover drift ≤ 1e-5, and 0.13 counts between mesh instances.

## 6. Selection rule (no reference values)

_Amended: section 9, A4, A5, A6, A8 and A13 (cost gates, the rule restated, coded in `select`)._

1. **G1, convergence.** A K qualifies when both stage-1 runs converge (with the rerun rule) and FD(K) ≤ FD(0.05) / 5.
2. **Which K goes to stage 2:**
   - If exactly one qualifying K removes the frame difference, that K goes.
   - If both remove it, the smaller goes, because more limiting leaves more margin for robustness.
   - If neither removes it, the one with the smaller FD goes. If their FDs differ by less than one percentage point,
     the smaller K goes.

   Robustness is tested by G2 and G4, not by this choice.
3. **If no K qualifies,** the default stays 0.05 and stage 2's matrix is not run. The 15° mesh study (section 7)
   runs at 0.05.
4. **If the K in stage 2 fails G2, G3 or G4,** the other qualifying K, if there is one, goes through stage 2.
   Otherwise the default stays 0.05.

The distance to CFL3D, to the seven codes or to Ladson is reported as context and never decides. With one validation
case, choosing by it would be tuning. P14, the second validation case, is the independent check of the default
chosen here.

## 7. Stage 2: the chosen K's matrix, the 15° mesh study, the 3-D cases

_Amended: section 9, A1, A7, A9, A12 and A14 (scope by physics, G3, the inviscid frame test, G4, the repeat at K)._

**Runs at the chosen K:**

| Run | Level | α | Variant | Cap |
|---|---|---|---|---|
| 0° | L2 | 0 | (b) | 30,000 |
| 10° mesh study | L1 (stage 1), L2, L3 | 10 | (b) | 30,000; 30,000; 60,000 |
| 15° mesh study (D-032's item 3) | L1, L2, L3 | 15 | (b) | 60,000; 60,000; 120,000 |
| 15° frame check | L2 | 15 | (r) | 60,000 |

The 15° caps follow V-7: L2 at 15° needed 60,000, and L3 at 10° needed twice L2's iterations.

The 15° frame check is not a gate. With stage 1's pair, it decides what the user is told about the frame difference
(section 8): V-7's frame difference was larger at 15° than at 10°.

**Gates, all without reference values:**
- **G2, convergence.** Every run converges, with the rerun rule.
- **G3, mesh behaviour at 10°.** Both must hold for CL and for CD:
  - **Consistency.** The effect of K shrinks with the mesh, as SU2's constant eps predicts:
    |f_L3(K) − f_L3(0.05)| ≤ |f_L1(K) − f_L1(0.05)|, with 0.001 in CL and 0.5 counts in CD added for noise.
  - **Coarse meshes not worse.** The L1-L3 spread at K is no larger than at 0.05 (V-7: 0.0092 in CL, 17.8 counts in
    CD).
- **G4, the app's 3-D cases.** These are cases from the app's own path:
  - the tracer wing, inviscid, draft preset, α 5° (the self-test's `run.realSU2` and D-020's case);
  - the tracer wing in RANS-SA through the core's RANS path.

  Each runs from scratch on one kept mesh, at 0.05 and at K, with the app's default targets and iteration limits.
  It passes if K reaches the core's "converged" verdict wherever 0.05 does, and the inviscid CL stays inside D-020's
  band (0.268-0.327). If one physics fails, its default stays 0.05.

**If no K qualifies,** the 15° mesh study runs at 0.05 instead: L1, L2 and L3 at 15° in (b), with the same caps.

## 8. What follows

_Amended: section 9, A16 (the message to the user covers RANS only until A9 has run)._

- **If the default changes:**
  - its own decision entry with this study's numbers;
  - the core's config writer and its tests;
  - `Scripts/cli-e2e.sh` and the self-test's real-SU2 check with D-020's band;
  - a new V-entry from stage 2.

  V-7 stays as the record for 0.05. The pinned results fixture is data and stays as it is.
- **Tilt conversion.** The user is told before the tilt conversion is built (D-032) if the frame difference counts as
  removed at the chosen K, both on L1 at 10° (stage 1) and on L2 at 15° (stage 2's frame check). The accuracy reason
  for the conversion would then be gone; its specification goes ahead either way. Before stage 2 has run, a stage-1
  result is reported only as "at 10° on L1".

## 9. Changes after registration

- **2026-12-08 12:40, while stage 1 ran, before any of its histories or results was opened.** The determinism check's
  inputs, compared config to config with comments removed:
  - The K 0.05 (b) run differs from `L1-a10-xcheck` in one line: `CONV_RESIDUAL_MINVAL` is −14, where that early run
    had −8. The setting only decides when SU2 stops, and `L1-a10-xcheck` ran all 30,000 iterations, so its history
    should still be identical.
  - The K 0.05 (r) config is identical to D4's.
- **Amendment A, 2026-12-08 13:30 (in fact 12:29; corrected 2026-12-09, below), after the two-reviewer review and the advisor's third review.** Stage 1 was still
  running. Its completion notice had not arrived, and none of its histories, logs or files had been opened. Where
  this conflicts with sections 1-8, A governs. The study's code (`select`, `study`, the turned variant) is written
  and tested after this commit, on fabricated folders, before it reads a real run.
  1. **Scope by physics.**
     - **Turbulent branch.** The 2-D study decides the core's turbulent branch, tested in SA. SST shares the flow
       numerics, and the limiter acts only on the flow variables. SST gets the chosen K only if it passes G4;
       otherwise it keeps 0.05 (the core then writes K per physics).
     - **Inviscid and laminar** (Green-Gauss gradients and adaptive CFL by default) keep 0.05 unless the inviscid
       frame test (item 9) shows a benefit. Laminar has no test and keeps 0.05.
     - Until item 9 has run, every statement about the frame difference says that it covers RANS only.
  2. **Candidates.** K = 0.05, 0.1, 0.3 and 1.0. The study and the values 0.3 and 1.0 were chosen after D2 and D3
     showed that 1.0 closes the gap to CFL3D at 0°. The rule below never uses CFL3D; the choice of candidates did.
  3. **Frames, all on the L1 mesh at α 10°**, at every candidate:
     - (r): the mesh turned 10° nose-up; the flow along X.
     - (b): the mesh unturned; the flow at 10°.
     - (t45): the mesh turned 35° nose-down; the flow at 45°.
     - (q90), at 0.05 only: the mesh turned 90° nose-up by exact component swaps; the flow at −80°, with its velocity
       (b)'s vector permuted exactly. The component-wise limiter is exactly symmetric under quarter turns
       (`venkatFunction` is even in its two arguments), so (q90) must reproduce `L1-a10-xcheck` to round-off:
       |ΔCL| ≤ 1e-6, |ΔCD| ≤ 1e-7, final rms[P] within 0.01 decades, with rms[U] and rms[V] swapped. A miss means
       another frame-dependent cause, which no K can cure; it is reported, and the selection still runs.
  4. **Frame difference, per quantity.** For q in {CL, CD}: FD_q(K) = max over the frames (b) and (t45) of
     |q_frame − q_r| / |q_b|. FD is computed only when all three runs pass P13's criterion, the setup checks (item
     10), the axes check (the flow angle in mesh axes), C1 and C2.
     - **Qualifies** (G1): FD_CL(K) ≤ FD_CL(0.05) / 5 and FD_CD(K) ≤ FD_CD(0.05) / 5.
     - **Removed:** in both frames, |ΔCD| ≤ 1 count and |ΔCL| ≤ 0.2 % of CL_b.
     - **Score:** S(K) = max(FD_CL(K) / FD_CL(0.05), FD_CD(K) / FD_CD(0.05)).
  5. **Rule 2, restated for four candidates:**
     - If some qualifying K removes the frame difference, the smallest such K is chosen.
     - Otherwise the qualifying K with the smallest S is chosen. Among Ss within 0.05 of the smallest, the smallest
       K wins.
     - **Bisection, one step.** The value between the chosen K and the next smaller candidate, at their geometric mean
       (0.071, 0.17 or 0.55), runs (b), (r) and (t45) on L1. It replaces the chosen K if it qualifies, passes C1 and
       C2, and meets the same test the chosen K met: it removes the frame difference if the chosen K did; otherwise
       S ≤ S(chosen K) + 0.05.
     - If no candidate qualifies, the default stays 0.05 (rule 3 unchanged).
  6. **Cost gates, on every run at K** (stages 1 and 2):
     - **C1, stagnation:** the wall's largest Cp within 0.02 of 1 (V-7's self-check).
     - **C2, total pressure** in the volume, Cp_t = Cp + |V/V∞|²:
       - the largest Cp_t − 1 at most max(2 × its value at 0.05, 0.05) where a K 0.05 run on the same mesh and frame
         exists, otherwise at most 0.10;
       - nodes with Cp_t above 1.05 at most 0.1 % of the nodes.
       - V-7's K 0.05 values, measured before amending (copied with SHA-256 into `v7-volume/`): the largest Cp_t is
         1.0433 (L1), 1.0144 (L2) and 1.0289 (L3) at 10°, and 1.0381 on L2 at 15° (its own instance); no node is
         above 1.05.
     - A K that fails C1 or C2 fails like G1 or G2.
  7. **G3, stricter.** For CL and CD, with noise 0.001 in CL and 0.5 counts in CD:
     - **Agreement:** the extrapolated values of K and 0.05 agree within the larger of their two L2-to-L3 changes.
       The extrapolated value is Richardson's where the study is monotone, else the L3 value.
     - **Shrinking:** |d3| < |d1| − noise, where d_i = f_Li(K) − f_Li(0.05). d1, d2 and d3 are reported.
     - **Not worse:** spread(K) ≤ spread(0.05) + noise.
  8. **Rule 4, one way.** A K that fails G2 or G4 (convergence) never sends a larger K to stage 2. One that fails G3,
     C1 or C2 may send the next qualifying K, in either direction.
  9. **The inviscid frame test,** registered now and built later:
     - **Case:** the tracer wing, inviscid, α 5°, on one kept mesh.
     - **Frames:** (b), the flow turned; (r), the mesh turned 5° nose-up about Y with the flow along X.
     - **Runs:** at 0.05 and at the turbulent branch's chosen K.
     - **Setup:**
       - manual reference values equal to the auto ones;
       - the app's numerics, with a cap of 4,000 and target 14;
       - P13's criterion.
     - **Outcome:** the inviscid default moves to that K only if FD_CL and FD_CD both fall to a fifth of 0.05's and C2
       passes.
  10. **Setup checks**, by `select` and `study`, on every run:
      - CFL_NUMBER 10 and CFL_ADAPT NO;
      - a Venkatakrishnan K in the run's own config;
      - the unturned mesh's SHA-256 equal to the registered file of its level.

      A run that fails is listed and never used. The rerun rule is coded:
      - the first attempt at the registered cap;
      - one rerun at twice that cap, only after a miss, never after divergence;
      - any other pattern gives no figures.
      Values are printed only for runs P13's criterion accepts.
  11. **Divergence and interruption.** A run diverged if:
      - SU2 printed "SU2 has diverged";
      - its history holds a non-finite number;
      - or the core's verdict is "diverged".
      A run that ends otherwise without "Exit Success" was interrupted: it is rerun at the same cap, outside the rule.
  12. **G4, revised.**
      - **Cases:** SA, SST and inviscid on the tracer wing's kept mesh, with the app's numerics (adaptive CFL).
      - **Runs:** a cap of 4,000 and target 14, so the cap decides, judged by P13's criterion.
      - **Pass:** K converges wherever 0.05 does, and C2 passes (from `results info`).
      - **Reported:** the paired ΔCL and ΔCD on one mesh. D-020's fresh-mesh band is dropped: on one kept mesh the
        pair is exact.
      - **Baselines first.** The 0.05 baselines run before any K. A physics whose baseline does not converge by the
        criterion is "not evaluable" and keeps 0.05, so the gate is never passed vacuously.
  13. **Selection is coded:** `p13_naca0012.py select DIR` writes `selection.json` and `selection.md` without any
      reference value, and is read before `study`'s report, which holds the CFL3D context.
  14. **Determinism at K.** Stage 2 repeats the chosen K's L1 (b) run, and its history must be identical.
  15. **Section 2, added:**
      - `MUSCL_TURB= NO`, with no turbulence limiter, so K acts only on pressure and the velocity components;
      - the gradients are weighted least squares in the turbulent branch and Green-Gauss otherwise;
      - `LIMITER_ITER` defaults to 999999, so the limiter is never frozen within a cap.
  16. **Section 8's message to the user** is narrowed to what was measured: the frames 10° and 45°, 2-D RANS-SA, L1,
      and L2 at 15°. Until item 9 has run, it says RANS only.
  17. **Volume files.** The driver copies `flow.vtu` into new runs' evidence. Stage 1's six runs began before that, so
      their `flow.vtu` is copied from their temp folders with SHA-256, as V-7's were.
- **Amendment B, 2026-12-08 13:55 (in fact 12:34; corrected 2026-12-09, below), before any G4 run, with stage 1 still unopened.**
  1. **C2's count rule becomes relative where a baseline exists.** Nodes above 1.05 may number at most
     max(2 × the count at 0.05 on the same mesh and frame, 0.1 % of the nodes), and 0.1 % where no baseline exists.
     The reason is V-3 (session 10): on the 3-D draft wing at 0.05, Cp_t reaches 1.31, at 198 of 18,983 nodes above
     1.02. An absolute 0.1 % could fail every K there, the baseline included. On V-7's 2-D meshes the count at 0.05 is
     0, so nothing changes there.
  2. **G4's inviscid run at 0.05 is also (b) of item A9's frame pair.** The pair's (r) run turns the kept mesh 5°
     nose-up about Y, around the origin, with the flow along X and manual reference values copied from (b)'s
     snapshot.
  3. **The first stage-1 additions' smoke** (20 iterations, scratch folder, not evidence): the exact 90° turn at 0.05
     reproduced `L1-a10-xcheck`'s first 20 rows bit for bit in CL, CD and rms[P]. rms[U] and rms[V] swap from
     iteration 1; iteration 0's values are round-off of a uniform field.
- **2026-12-08, about 14:40, before `select` or `study` read any real run, and with stage 1 still unopened.**
  - **`select` and `study` implement amendments A and B.** They pass 17 checks on fabricated run folders
    (`Validation/tools/test_limiter_select.py`):
    - every branch of the choice: one, several or no K removing the frame difference; S near and apart; the
      bisection replacing and not replacing;
    - diverged, set-up and interrupted runs;
    - the rerun rule, kept and broken;
    - the 90° check passing and failing;
    - G3 through `study`;
    - no value printed for a run the criterion does not accept.
  - **G4 works from the temp folder** (`aerotrace-limiter-g4`). The CLI cannot open the workspace until the user's
    DeepGuard rule exists (NEXT_SESSION item 21). Its first start failed at meshing for that reason, before any run.
- **Outcome of stage 1, 2026-12-08 about 15:20 (in fact 13:29; corrected 2026-12-09, below)** (`select`, `selection.md`; then `study`). The code is as committed in
  `b021f94`.
  - **All 13 L1 runs pass P13's criterion.**
  - **Determinism.** The K 0.05 (b) history is identical to `L1-a10-xcheck`'s over all 30,000 rows, and its
    `flow.vtu` has the same SHA-256. The (r) history is identical to D4's.
  - **The exact 90° turn reproduces (b):** ΔCL = 0 and ΔCD = 0 exactly; rms[P] within 1e-9 decades. The frame
    dependence comes only from turns other than quarter turns.
  - **The choice: the default stays 0.05** (rule 3: no K qualifies):

    | K | FD_CL | FD_CD | S | Result |
    |---|---|---|---|---|
    | 0.05 | 5.37 % | 77.5 % | | the baseline |
    | 0.1 | 6.15 % | 93.2 % | 1.20 | larger than 0.05's; does not qualify |
    | 0.3 | | | | fails C2: 124 to 133 nodes above Cp_t 1.05, limit 38; 0 to 7 at 0.05 |
    | 1.0 | | | | fails C2: 164 to 184 nodes above Cp_t 1.05, limit 38 |

    At 0.3 and 1.0 the largest excess stays within its own limit.
  - **For information only, not used** (the frame difference at the K that failed C2, from `study`'s values):
    - at 1.0, (b) against (r) differs by 0.40 % in CL and 5.7 counts in CD, but the 45° frame against (r) by 0.79 %
      and 61.8 counts (55 % of CD);
    - at 0.3, by 2.25 % and 71.0 counts.

    No K removes the frame difference: the 45° frame keeps it even at 1.0. That the changes of order V∞ still limited
    at 1.0, as in the boundary layer, cause it is a hypothesis.
  - **What-if, not used:** without C2, K 0.3 and 1.0 would still not qualify (FD_CD 55.3 % and 55.2 %, against the
    15.5 % G1 allows).
  - **Consequences:**
    - the turbulent branch keeps 0.05;
    - G4 and the inviscid frame test (A9) were to test a chosen K, so they run only at 0.05, as information on the
      app's default physics;
    - the 15° mesh study runs at 0.05 (`stage2.sh 0.05 15`, started about 15:25; in fact 13:30, corrected
      2026-12-09, below);
    - D-032's message to the user (A16): in 2-D RANS no K removes the frame difference, so a tilt and the same α still
      differ unless the conversion is built. The conversion makes them agree, not right (V-8: α's pressure drag is
      23, 78 and 130 counts with the flow at 0°, 10° and 45° to the axes). The app's default physics is measured only
      by G4's inviscid pair at 5°.

**Amendment C (2026-12-08, about 18:10): stage 2's evidence recovered after the primary was deleted (D-034).** Written
before any 15° coefficient was read.
- **What was lost.** At about 17:33 the primary workspace `/Users/theodor/Documents/aerotrace` was deleted. With it went
  the evidence folders `s2-L1-a15-b-K0.05` and `s2-L2-a15-b-K0.05` (written at 14:31 and 15:41, after the last sync to
  the T7) and stage 2's logs. SU2's complete output stayed in each run's temp folder
  (`$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p13/s2-*-20261208T1330*`). `s2-L3-a15-b-K0.05` still runs; its driver was
  started from the deleted folder and cannot write its evidence.
- **How it is recovered.** `p13_naca0012.py collect` (`75a65b6`, committed before any 15° coefficient was read)
  repeats the driver's own evidence step (`write_evidence`, the code `run` uses) on the temp folder. First it checks:
  - the mesh against the registered mesh's `mesh.json` and SHA-256;
  - the case against the options;
  - the config: only the run's named lines changed.

  It was tested on a scratch folder first.
- **The same CLI as the rest of the study:** the staged build in `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-cli/` (from
  2026-12-02 18:29). Its SHA-256:
  - `aerotrace` `df3f71d64e8f06f13b5c3b4e685e30bbed228e5cd93bd5f8083da6db66637867`;
  - `libAeroCore.0.dylib` `7a92366b80748632896ff8f36c70c0e011ec55c0fde52b0e3ca723a118d4036c`;
  - `SU2_CFD` `1bb05d4f610bf1872bc8ffd02182d55c1ba1f87ff8e67a0a476f39460ef8e72c`.

  The T7's `Scripts/aerotrace.sh` keeps this build (its own install is older). No core is installed until L3 is
  collected.
- **What is not original,** and each `run.json` says so under "recovered":
  - `seconds` is the time the driver printed (L1 3698.3 s, L2 7864.0 s), entered again; L3's will come from file times;
  - SU2's return code was not kept (`exit` null), nor `mesh.json`'s `seconds` (null);
  - `status.json` and `status-default.json` were made again by the same CLI from the same files.
- **The T7 copy is now the only copy of this folder.** Both SHA-256 lists (`v7-volume/SHA256.txt`,
  `stage1-volume-SHA256.txt`) were checked against it at 18:05: all 10 `flow.vtu` files match.
- **L3, collected 2026-12-09 at 08:24,** in the same way and before any L3 coefficient was read.
  - SU2 ended at 23:14:04 on 2026-12-08 with "Exit Success" after 120,000 iterations. The driver then failed at its
    evidence step, as expected. A placeholder file kept it from recreating the deleted folder, and nothing was
    written there; the file was removed at 08:35.
  - `seconds` is 35039.1, from file times read with `stat`. It is `run/solver.log`'s last modification
    (23:14:04.461, SU2's last write) minus `derived.json`'s (13:30:05.312). `derived.json` was written just before
    the driver's timer started.
  - The staged CLI's three SHA-256 were the same before and after the collect. All 14 copies match the temp
    folder's files.
  - `Scripts/aerotrace.sh` copies `SU2_CFD` again on every call from the T7: the staged copy's modification time is
    28 ns older than the source's. The bytes are identical (the SHA-256 above), so the staged build did not change.

**Outcome of the 15° mesh study, 2026-12-09 about 08:30** (`study`, `68c8b5c`). Added afterwards, additions only:
order-2 extrapolations and figures against CFL3D in `study`, and `wall` for the Cp and Cf measures.
- **All three levels pass P13's criterion at their caps:**
  - worst relative residual −9.64, −8.67 and −10.46;
  - CL spans 2.3e-7, 2.4e-6 and 3.7e-8.

  So the rerun rule does not apply. The core's verdict is maxIterations with the run's 14-order target, and converged
  with the default 4.
- **CL is 1.48166, 1.50492 and 1.51409, and CD 0.032671, 0.025365 and 0.022663, on L1, L2 and L3.** Both change
  monotonically, with observed orders 2.3 and 2.5. Richardson gives 1.52006 and 0.021077; with order 2, 1.52142 and
  0.020501.
- **C1 and C2 pass on all three.** The study's own L2 run is now the 0.05 baseline at 15°. C2's limit for V-7's
  `L2-a15-b-60k` is therefore twice the baseline's largest excess, 0.0763, instead of 0.1; its verdict is unchanged.
- **The frame check on L2 at 15°** ((b) against (r)) was not run. No K qualified, so stage 2's matrix did not run
  (section 6, rule 3).
- **What it means for V-7** is written there (2026-12-09). Most of L2's +41 counts at 15° is discretization error:
  L3 has +14, and the extrapolations are 2-7 counts below CFL3D's.

**Correction, 2026-12-09 (P13's side session, after the advisor): several times in this section were estimates, and
wrong.** The commits and the files give:
- amendment A committed at 12:29 (`0637ba7`), not 13:30; amendment B at 12:34 (`c7615cb`), not 13:55;
- stage 1's runs started from 12:05:45 to 12:32:07 (the `s1-*` temp folders' names);
- `select` wrote `selection.md` at 13:28:55, and the outcome and D-033 were committed at 13:31-13:35 (`252c8de`,
  `c1832d5`), not about 15:20;
- `stage2.sh 0.05 15` started the 15° runs at 13:30:05, 13:30:10 and 13:30:15 (the `s2-*` folders' names), not
  about 15:25;
- G4 was committed at 13:36 (`16e82f7`), not about 16:00.

The order each entry states holds. Both amendments came before any stage-1 result was opened. The 15° runs started
after the selection, at the coefficient it left, as registered.

## 10. Review

**The advisor reviewed the plan, then this registration and the driver before the commit.** Changes made before the
commit:
- runs from scratch only; restarts are not evidence;
- the cheap L1 frame test before any L3 run;
- gates without reference values, including the app's 3-D cases and the inviscid path;
- a check that K acts on non-dimensional variables (section 2);
- divergence, in the registration and in `study`, which now reports a diverged run instead of failing;
- the stage-2 choice, which no longer passes over a K that removes the frame difference;
- the message about the frame difference, now tied to L2 at 15° as well.

**Driver checks, made before the commit** (scratch folder, 20-iteration runs):
- the turned L1 mesh is byte-identical to D4's (SHA-256 `961d25e46604…`);
- its first 20 iterations reproduce D4's history exactly, through `solve prepare` instead of D4's `solve run`;
- only the named config lines change;
- V-7's folder is refused;
- a diverged attempt is reported as diverged.

**Two-reviewer review (CLAUDE.md, a new specification).** Two Sonnet reviewers, read-only, ran while stage 1 ran
(2026-12-08, about 12:10-12:30). Their findings and the advisor's were adopted as amendments A and B before any stage-1
result was read (section 9). The results (section 9's outcome) were reviewed by the advisor with 33 % of the 5-hour
window left, so no second workflow ran.
- **G4 at 0.05, information only (no K was chosen), 2026-12-08 about 16:00 (in fact committed at 13:36; corrected
  2026-12-09, in section 9)** (`g4/g4.md`; the tracer wing, draft
  mesh, α 5°, the app's numerics with the cap 4,000):
  - **Inviscid passes P13's criterion** (residual −11.5). Its frame pair differs:
    - (b), the flow turned 5°: CL 0.29315 and CD −0.01255;
    - (r), the mesh turned 5°: CL 0.28945 and CD −0.01133;
    - so 1.26 % in CL and 12 counts in CD. The draft wing's inviscid CD is numerical, so CL is the measure.
  - **SA and SST** (configs checked: `KIND_TURB_MODEL` SA and SST) miss the criterion on the residual alone: −3.75
    against −4, with CL spans of 4.5e-6 and CD spans of 9e-8. Under A12 they are "not evaluable".
  - **So the app's default physics has the frame dependence too,** at 5° on its draft mesh.
