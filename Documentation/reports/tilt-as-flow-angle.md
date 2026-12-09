# Tilt in placement as a flow angle: specification (D-032, item 1)

_2026-12-08 · P13's side session. Written before any code; the advisor reviewed the design and its gaps. The user then
said "Yes, build it", after hearing that the conversion buys agreement with α, not correctness (V-8). Amended the same
day after the two-reviewer review and the advisor's choices (section 14)._

## 1. Decision and purpose

The user, 2026-12-08: "turn tilt in placement into a flow angle automatically" (D-032).

**Today.** `placement_matrix` (`Source/Core/src/model/case.cpp`) maps file coordinates to wind axes as T·R·A·S:
- S, the scale;
- A, the axis mapping (Forward to −X, Up to +Z);
- R = Rz·Ry·Rx, the rotation (`geometry.rotationDeg`);
- T, the translation.

`aero_meshing_prepare` exports the surface with that whole matrix. A tilted body is therefore meshed tilted, with the
flow at the case's α and β. That is V-7's variant (a): at 10° and 15°, about 3 % less CL and 35 % less CD than the
same attitude given by α (D4). The auto reference length, area and moment origin also come from the tilted body's
bounding box and projections, so they change with the tilt as well.

**After.** R is not meshed. The body is meshed with T·A·S, and the free stream is turned by Rᵀ. The same attitude,
given through placement or through α and β, then:
- meshes alike (one kept mesh serves every attitude, as for α and β: D-022's correction);
- uses the same reference values;
- computes alike;
- reports alike: CL, CD and CSF are on the case's wind axes for every run (section 7).

## 2. Frames and matrices

| Frame | From file coordinates | Used for |
|---|---|---|
| Wind axes (X downstream, Y starboard, Z up) | P = T·R·A·S, unchanged (`aero_case_placement_matrix`) | the case's α, β, moment origin and translation; everything shown to the user |
| Model frame = mesh frame | M = T·A·S | `surface.stl`, `domain.geo`, the mesh, SU2's input and output |

- **Mesh to wind:** W = P·M⁻¹ = T·R·T⁻¹, a rotation R about the point t (the translation). For points,
  p_w = R(p_m − t) + t; for vectors, v_w = R·v_m. **W is built as T·R·T⁻¹** from the case's rotation and
  translation, never by inverting M.
- **R = I** means all three rotation components equal 0 (−0 counts as 0). The conversion code is then not entered.
- **Signs**, from `math.hpp` and `placement_matrix`:
  - the rotation matrices are right-handed;
  - Y = Z × X is starboard;
  - a positive Y rotation lifts the nose (at −X);
  - a positive α turns the free stream towards +Z.

  So in pure pitch, a nose-up rotation θ equals α + θ, and in pure yaw a rotation ψ equals β − ψ. The core's tests
  fix these signs, not this text.
- **Free stream.** In wind axes, d(α, β) = (cos α cos β, sin β, sin α cos β) (`flow_state`). In the model frame it is
  d_m = Rᵀ·d. The mesh sees the angles α_m = atan2(d_m,z, d_m,x) and β_m = asin(d_m,y).

## 3. What converts, and its limits

- **The whole of `rotationDeg` converts.** The field becomes the model's attitude to the wind. Forward and Up orient a
  model (axis-aligned turns).
- **Checks in `validate_case` on the flow the mesh sees,** whatever its source. When R ≠ I they use d_m; at R = I they
  see the case's α and β exactly as today.
  - **Error `flow_from_behind`:** d_m,x < −1e-12, so the flow meets the model more than 90° off its X axis and would
    enter through the box's downstream face. The tolerance keeps a nominal 90° from a matrix product allowed, as
    α = 90° is today.
  - **Warning `flow_leaves_side`:** the angle θ_m between d_m and +X exceeds atan(min(lateral, vertical) / downstream)
    of the case's domain: 26.6° with the defaults 5, 5 and 10. Beyond it the wake leaves the box through a side face
    instead of the downstream face. **It applies at R = I too:** a case above α 26.6° with the default box newly gets
    it.
  - **Warning `alpha_high`** uses α_m when R ≠ I. A body pitched 20° through placement at α 0 gets it; one pitched
    −20° at α 20°, with the flow along its axis, does not. At R = I it uses the case's α, as today.
  - **Info `rotation_is_attitude`:** a rotation component above 45°. "Rotation is the model's attitude to the wind
    and is computed as a flow angle (D-032). To orient a model, use Forward and Up."
- **Unchanged:** `alpha_range` and `beta_range`, on the case's own α and β.
- **Today's use** (searched 2026-12-08): no project, self-test or end-to-end case has a non-zero rotation. The core's
  matrix tests use 90° turns of `placement_matrix` only.

## 4. Meshing and the domain

- **The model frame for meshing.** `aero_meshing_prepare`, `aero_meshing_estimate_json` and `aero_domain_json`
  compute the bounds, projected areas, domain and `surface.stl` with M instead of P, through one shared helper. Today
  there are two copies of `domain_of` (`api_meshing.cpp:26`, which also feeds the cost estimate, and
  `api_domain.cpp:19`), plus the export at `api_meshing.cpp:71`. `domain.geo` and the body and box numbers of
  `aero_domain_json` are in the model frame.
- **What stays on P:** the placed bounds, the CLI's `geometry export` and the self-test's placement check.
- **`mesh-inputs.json` records the frame:** `"meshFrame": "model"`. A record without it is from before this change.
  At R = I the files Gmsh reads (`surface.stl`, `domain.geo`) are byte-identical to today's. `mesh-inputs.json` gains
  `meshFrame` and the domain's `momentOriginModel` (section 5).
- **The mesh key** (D-022, D-027) keeps its definition. `surface.stl` and `domain.geo` no longer depend on the
  rotation, so one kept mesh serves every attitude.
- **Meshes kept before this change** are safe:
  - a rotated one has another `surface.stl`, so its key never matches a new one;
  - one made at rotation 0 is identical and stays valid.
- **`aero_solver_prepare` checks the frame** whenever `mesh-inputs.json` can be read beside the mesh (in auto and
  manual mode). It refuses with `AERO_ERR_INVALID_CASE` when the record lacks `"meshFrame": "model"` and its embedded
  case has a non-zero rotation: "the mesh was made with the rotation applied; mesh again". In manual mode a missing or
  unreadable record counts as none, and the check is skipped: manual mode never read the file before
  (`run.cpp:135-150`), so an error would refuse runs that work today. A mesh without a record (the CLI's `--mesh` with
  a foreign file) is the caller's responsibility, as in D-025, and `aerocore.h` says so.

## 5. Reference values

- **Auto length and area** come from the model frame: the X extent, and the projection on the model's XY (planform)
  or YZ (frontal). They do not depend on attitude, as for α. Texts that say "projected on XY/YZ" (`case.hpp`,
  `aerocore.h`, the app's help) become "on the model's XY/YZ (wind XY/YZ at zero rotation)".
- **Auto moment origin.** The domain module's point p_m (a quarter of the length behind the model's front, on its
  centre line) is in the model frame and moves with the body. The frame of each key:

  | Where | Key | Frame |
  |---|---|---|
  | `aero_domain_json` | `reference.momentOrigin` | wind axes, W(p_m): the value hosts copy into the case, as today |
  | `aero_domain_json` | `reference.momentOriginModel` | model frame, p_m |
  | `mesh-inputs.json` (the same domain JSON, `meshFrame` "model") | `domain.reference.momentOriginModel` | model frame: what D-025 reads; it does not depend on attitude |
  | `mesh-inputs.json` | `domain.reference.momentOrigin` | wind axes of the meshing case's own attitude; stale for any other attitude, never read |
  | `mesh-inputs.json` without `meshFrame` | `domain.reference.momentOrigin` | the old frame: the model frame at rotation 0; at any other rotation the frame check refuses the mesh |
  | the case | `reference.momentOrigin` | wind axes, as today |

  Hosts that copy `reference.momentOrigin` keep working unchanged: the CLI's `copy_reference` (`commands.cpp:27`),
  used by `solve --geometry` (`commands.cpp:53-56`) and the `run` pipeline (`pipelines.cpp:355-360`); the app
  (`CaseDomain.swift:184-190`); `EngineProbe.swift:104`. `SimulationView.swift:207` shows it.
- **D-025's comparison** maps the case's origin back with W⁻¹ and compares it with `momentOriginModel`, within
  today's tolerance of 1e-9 (`run.cpp:126-127`), which absorbs the round trip.
- **What SU2 receives** as `REF_ORIGIN_MOMENT_X/Y/Z`:
  - at R = I, the case's value, as today;
  - when R ≠ I in auto mode, the record's `momentOriginModel` exactly (already read at `run.cpp:169-173`), so a tilt's
    config matches the α path's digit for digit;
  - when R ≠ I in manual mode, W⁻¹(m). A manual origin is not attached to the body, so moments about it are exactly
    today's.
- **What changes for a case that is already tilted:** the auto values. Its reference length, area and moment origin
  become those of the untilted body, as α has always had. A note on each run says so (section 10).

## 6. Solver configuration

- **Velocity:** `INC_VELOCITY_INIT` = V∞·d_m.
- **Angle lines.** SU2 overwrites `AOA` and `SIDESLIP_ANGLE` for incompressible runs (`CConfig.cpp:3929-3930`), so the
  core writes them "for readers". They carry α_m and β_m; in pure pitch `AOA` is α + θ, never an atan2 that can print
  4.999999999999999. A comment line names the case's α, β and rotation.
- **Moment origin:** section 5.
- **At R = I nothing SU2 or Gmsh reads changes:** the config, `surface.stl` and `domain.geo` stay bit-identical to
  today's. `test_su2_config`, the pinned fixture and V-1 to V-8 stay valid. `run-inputs.json` gains nothing, because
  `meshToWind` is written only when R ≠ I. `mesh-inputs.json` gains two keys (section 4).
- **Pure pitch** (rotation (0, θ, 0) and β = 0): d_m comes from the angle α + θ through `flow_state`'s own
  expression, not a matrix product. With the auto origin from the record, the config then equals the α path's apart
  from comment lines whenever α + θ is exact in floating point (for example 0 + 5 or 2.5 + 2.5).

## 7. Forces, history and status in wind axes

**What SU2 writes.**
- **Forces and moments:** CFx, CFy, CFz and CMx, CMy, CMz, in the mesh frame (`CFVMFlowSolverBase.inl:1977-1985`).
- **Lift, drag and side force:** CL, CD and CSF, along SU2's own axes. For incompressible runs it derives those axes
  from `INC_VELOCITY_INIT` as α_su2 = atan(v_z/v_x) and β_su2 = atan(v_y/v_x) (`CConfig.cpp:3906-3930`), and it
  projects with them (`CFVMFlowSolverBase.inl:1974-1976`). They are not the case's wind axes:
  - when R ≠ I;
  - also at R = I when α and β are both non-zero, because SU2's "drag" axis is then not along the free stream (at
    α = β = 10° SU2 uses β = 10.15°). Today the core passes SU2's values through with a note (`forces.cpp:124-131`,
    `force_integration.cpp:130`). `core-solver.md` left this as an open question and named the fix: "an independent
    projection of CFx/CFy/CFz onto the case's wind axes".

**The rule: the core reports CL, CD and CSF on the case's wind axes for every run.** One attitude then has one set of
coefficients, however it is given (D-032).
- **Pass-through, bit for bit,** when the run has no `meshToWind` record and α or β is exactly 0. SU2's axes are then
  the case's. Every V-entry, fixture and self-test case today is of this kind.
- **Otherwise the core recomputes:**
  - F = R·F_m and M = R·M_m, with R the identity when there is no record;
  - CL = F·l, CD = F·d and CSF = F·s, with `flow_state`'s l, d and s for the case's α and β;
  - CL/CD as the ratio of the new CL and CD, never turned.
- **The predicate is the same in every reader:**
  - `aero_solver_forces_json`: the breakdown's total and each part (pressure, friction, momentum);
  - `aero_solver_history_json`: every row's CFx-CFz, CMx-CMz, CL, CD, CSF and CEff;
  - `aero_solver_status_json`: its coefficient window;
  - the forces fallback with source "history".

  The CLI's live `solve: iteration` line (`pipelines.cpp:215-231`) and the app's live monitor read these calls, so
  they follow.
- **Residual columns stay in the mesh frame:** `rms[U]`, `rms[V]` and `rms[W]` and their relative forms. They are norms
  of the mesh-frame equations, not vectors.
- **Where R comes from:** only the run's `meshToWind` record in `run-inputs.json` (section 8), with no record meaning
  the identity. Never from the snapshot's `rotationDeg`: a run made before this change with a rotation had its body
  rotated in the mesh, and turning its forces again would save wrong numbers. Forces and status are given a case
  (`aerocore.h:328, 338`), history only the run directory (`aerocore.h:321`). The app passes the run's snapshot
  (`AppAnalysis.swift:58, 64`; `CaseSolver.swift:349-350`; `RunOrphans.swift:89-90`).
- **Precision.**
  - `forces_breakdown.dat` prints 6 decimals, so a recomputed breakdown value carries up to about 2e-6.
  - `history.csv` carries 10 significant digits (`OUTPUT_PRECISION`'s default, `CConfig.cpp:2365-2368`).

  Tests take their tolerances from these.
- **Notes.**
  - **Whenever the core recomputes,** `aero_solver_forces_json` says: "CL, CD and CSF are projected on the case's wind
    axes by AeroCore from SU2's CFx-CFz. SU2's own axes come from the inflow velocity (atan(Vz/Vx), atan(Vy/Vx))."
  - **With a `meshToWind` record** it adds: "Model meshed unrotated; the flow was turned by the rotation (D-032).
    Coefficients and force components are in wind axes."
  - **The old sideslip note goes** (`forces.cpp:124-131`).
  - **`force_integration.cpp`'s note** is worked out from d_m (SU2's angles in the mesh frame), never from the
    wind-axis flow.
- **What changes for today's runs:** only runs at R = I with α and β both non-zero, whose CD and CSF move from SU2's
  axes to the case's. No V-entry, fixture or self-test case has both non-zero. Two unit tests check today's note
  (`test_forces.cpp:217`, `test_su2_config.cpp:324`) and are rewritten.

## 8. Results

- **The run records its frame when R ≠ I.** `aero_solver_prepare` writes
  `"meshToWind": {"rotationDeg", "about", "matrix"}` into `run-inputs.json`; the matrix is W, 16 numbers,
  column-major. Runs without the record are read as the identity:
  - every run at R = I;
  - every run made before this change, whose mesh held the rotated body. They are shown as before.
- **`aero_results_open` applies W** to every volume and surface point. It applies R to these 3-component point arrays by
  name:
  - `Velocity`;
  - `Vorticity` (SU2's `VORTEX_IDENTIFICATION`, in every viscous run: `su2_config.cpp:228-230`), which is a
    pseudovector and turns as R·ω because det R = +1;
  - `Skin_Friction_Coefficient`;
  - `Normal` when present.

  When R ≠ I, any other 3-component point array makes `aero_results_open` fail with `AERO_ERR_UNSUPPORTED`, so nothing
  is shown in the wrong frame. A test pins the list from a 3-D viscous `flow.vtu` and `surface_flow.vtu` (G4's ransSA
  run).
- **Precision:** SU2 writes `flow.vtu` and `surface_flow.vtu` in single precision (`VOLUME_OUTPUT_PRECISION`'s default,
  `CConfig.cpp:1266-1270`).
- **Downstream code stays as it is,** now in wind axes:
  - derived fields (vorticity, Q-criterion, total-pressure coefficient), computed after the transform;
  - slices, probes and streamlines;
  - the core's own force integration (`force_integration.cpp`, with the run's flow state).

## 9. What hosts are given

Everything the core hands a host to draw is in wind axes, or comes with the matrix that puts it there:
- **The placed surface and its bounds:** P, unchanged.
- **The domain box:** `aero_domain_render_mesh` returns it with W applied, so the box is drawn tilted around the
  tilted body. Hosts draw it as today.
- **Kept-mesh previews** (`aero_volume_mesh_*` and the slice "crinkle cut") stay unchanged, in the mesh frame.
  - A new call, `aero_case_mesh_to_wind_matrix(case_json, mesh_dir, out[16])`, sits next to
    `aero_case_placement_matrix` and gives W. Hosts apply it when drawing, as they apply P to the surface
    (`aerocore.h:186`; the app at `AppModel.swift:587`).
  - With a `mesh_dir` whose `mesh-inputs.json` lacks `meshFrame` and whose case had a rotation, the mesh was made with
    the rotation applied, and the call gives the identity. A record without `meshFrame` made at rotation 0 holds the
    model-frame body (section 4) and gets W, as does a mesh without a readable record. _(Amended 2026-12-08 at the
    build: the first text said "lacks `meshFrame`" alone; both build reviewers confirmed this reading.)_
  - The core must not bake W into the previews. The app caches a kept mesh's wall under `caseID/keptID`
    (`AppMeshing.swift:446-456`): a rotation edit keeps the same mesh and key, so a baked wall would be drawn at the
    old attitude. The app calls only `aero_volume_mesh_open` and `aero_volume_mesh_boundary`
    (`CoreBridge.swift:393-401`); `aero_volume_mesh_slice` has no app or CLI caller.
- **Results:** section 8.

`aero_domain_json`'s body and box numbers stay in the model frame; it adds `"meshToWind"` and the moment-origin keys of
section 5.

**The app's help** for Rotation becomes: "The model's attitude to the wind, in degrees about X, Y and Z. AeroTrace
meshes the model unrotated and turns the flow instead, so a rotation computes like α and β (D-032). To orient a model,
use Forward and Up."

## 10. Old projects and runs

- **Runs** made before this change have no `meshToWind`, keep the identity and are shown as before. Their case snapshot
  says what they were; its rotation is never applied again (section 7).
- **A case with a rotation** meshes again on its next run (new key). Its auto reference values change (section 5).
- **Each run with R ≠ I** gets a note in `aero_solver_forces_json` (section 7) and in the app's run summary.
- **Runs at R = I with α and β both non-zero** report CD and CSF on the case's axes from now on (section 7).

## 11. Limitations

- **Free air only,** the only domain kind. A ground or symmetry plane would break the equivalence: a tilted body
  near a ground is not a turned flow. A future domain kind must then refuse the conversion or mesh the rotation; that
  will be its own decision.
- **The wake box stays along the model's X.** A body tilted in placement loses the wake-box alignment it has today,
  where the box follows wind X; it is the same as α today.
- **Orientation fixes off the axes** (a model drawn yawed in its file) now count as attitude (section 3's info).
- **Agreement, not correctness** (D-033, V-8): a tilt and the same α now agree, but α's own answer moves with the
  flow's angle to the mesh axes.

## 12. Tests and acceptance

**Core unit tests:**
1. **R = I.** Every existing test stays unchanged, except the two that check the old sideslip note (section 7).
2. **Matrices:**
   - W = T·R·T⁻¹ equals P·M⁻¹ within 1e-12 for random placements;
   - d_m = Rᵀ·d;
   - pure pitch: the angle path equals α's bit for bit, including the `AOA` line;
   - the sign table of section 2: pitch to α, yaw to −β, and roll mixing lift and side.
3. **`validate_case`:**
   - the new checks at their boundaries;
   - `alpha_high` on α_m;
   - `flow_from_behind`'s tolerance;
   - R = I unchanged, apart from `flow_leaves_side` above 26.6°.
4. **`aero_solver_prepare`:**
   - refuses an old-frame mesh with a rotation and accepts one at rotation 0;
   - in manual mode, treats an unreadable record as none;
   - writes `meshToWind` only when R ≠ I;
   - in auto mode, gives SU2 the record's model-frame origin exactly.
5. **Forces, history and status.** Synthetic `forces_breakdown.dat` and `history.csv` with known F_m and M_m (roll, yaw
   with pitch, a translation):
   - the rotated values within the printed precision;
   - the pass-through predicate bit for bit;
   - R = I with α and β both non-zero recomputes;
   - a run whose snapshot has a rotation but which has no `meshToWind` passes through unchanged.
6. **Results.** A fixture opened with a `meshToWind`:
   - has its points and its `Velocity`, `Vorticity` and `Skin_Friction_Coefficient` turned;
   - gives a probe and a slice equal to the baseline's turned by R;
   - refuses an unknown 3-component array.

   The list is pinned from G4's ransSA files.

**End-to-end, real SU2 on one kept mesh, CLI** (its own script):
- **The setup:** the draft wing, inviscid, with a residual target of 8 orders, so every run passes the core's 8-order
  verdict and last-digit differences in a velocity line do not matter.
- **Tolerances:** 2e-6 for breakdown values, 1e-9 relative for history values, and 1e-6 of the range for VTU values.
1. **Pitch pair.** Rotation (0, 5, 0) with α 0 (A), and rotation 0 with α 5 (B):
   - byte-identical `surface.stl` and `domain.geo`, so the same kept mesh;
   - configs identical apart from comment lines;
   - SU2's own files identical: `history.csv` apart from its time columns, and `forces_breakdown.dat`;
   - A's reported CL, CD, CSF, CL/CD, CFy and CMy equal B's within 2e-6 (A recomputes from the 6-decimal breakdown);
   - A's CFx, CFz, CMx and CMz equal B's turned by Ry(5°), within 2e-6.
2. **Pitch-and-yaw pair, the oracle for section 7.** Rotation (0, 8, 6) with α = β = 0, against rotation 0 with
   α 8 and β −6: the same physical attitude.
   - No R enters the comparison: the reported CL, CD and CSF must agree within the tolerances.
   - B (R = I, α and β both non-zero) is recomputed. Under today's pass-through its CD and CSF would differ by SU2's
     axis skew, so this pair fails if the rule of section 7 is not applied.
3. **General rotation.** R = Rz(20°)·Ry(10°)·Rx(15°) with the translation (0.3, −0.2, 0.1) m, so the moment origin is
   not at t. α ≈ −10.63° and β ≈ 19.68° make d_m = +X; the test script writes R out by itself, not with the core's
   code. Against the zero-attitude baseline on the same kept mesh:
   - every reported force and moment equals the baseline's turned by R, about a manual moment origin, also turned;
   - probe values and velocity vectors equal the baseline's turned by R.

   Roll leaves SU2's run unchanged (Rx·e_x = e_x), so roll is tested only in the outputs. This test also covers yaw,
   the moment origin with a translation, and the results transform.

**App:** package tests for the help text and the display frames (the box with W, previews drawn with
`aero_case_mesh_to_wind_matrix`). The self-test adds the pitch pair's coefficient check on a real run. The package tests
wait for the user's DeepGuard rule for `xctest` on the T7 (NEXT_SESSION item 20).

## 13. Steps

1. **Core, model and meshing:**
   - the matrices (W = T·R·T⁻¹), the checks, meshing in the model frame through one domain helper;
   - `meshFrame` and `momentOriginModel`, the frame check, the config;
   - until step 3, `aero_solver_prepare` refuses R ≠ I ("the tilt conversion is not complete in this build"). `develop`
     then never holds a build that meshes unrotated but reports in the mesh frame: the app saves status and forces
     when a run ends (`CaseSolver.swift:349-350`).

   Tests 1-4.
2. **Core, forces, history and status:** the projection rule of section 7, in wind axes. Test 5.
3. **Core, results transform and display frames:** `aero_domain_render_mesh` with W,
   `aero_case_mesh_to_wind_matrix`, and the removal of step 1's refusal. Test 6.
4. **CLI end-to-end:** the three pairs.
5. **App:** the help text, previews drawn with W, and the self-test check. The D-025 copy of the moment origin is
   unchanged (section 5).
6. **Documents:**
   - ARCHITECTURE (frames);
   - CFD_METHODS (attitude as flow angle; the projection rule);
   - VALIDATION, a V-entry for the end-to-end pairs;
   - the reference-value texts.

**Building.**
- **Before L3's evidence is collected:** in this session's git worktree with `Scripts/build-core.sh --tree NAME`,
  with no install. The worktree needs the main checkout's ignored tools linked in and a space-free root (CLAUDE.md).
- **Why:** until then `Scripts/aerotrace.sh` must keep staging the study's CLI (`limiter-default.md`, amendment C).
- **End-to-end runs** need an installed core. They wait for L3, or use their own install prefix and stage folder.

## 14. Review

**The advisor reviewed the design before this text was written.** It confirmed the frames and named the gaps the
first version closed:
- a reused mesh in the wrong frame (section 4);
- the history and status in SU2's own axes (section 7);
- an acceptance test that pure pitch cannot reach (section 12, test 3);
- a limit taken from the box and wake (section 3);
- display frames and the R = I bit-identity (sections 6 and 9);
- precision, the named vector arrays and the reference-value texts (sections 5, 7 and 8);
- the limitations (section 11).

**The two-reviewer review** (CLAUDE.md), 2026-12-08: two max-effort agents, read-only, at `16e82f7`; one on physics
and SU2, one on code integration. Twelve findings, all adopted. The reports exist nowhere else, so their evidence is
kept here.

| # | Finding | Evidence | Now |
|---|---|---|---|
| 1 | `Vorticity` (3 components in 3-D viscous runs) was missing from the list of turned arrays, so every viscous run with R ≠ I would be refused | `su2_config.cpp:228-230`; SU2's `CFlowOutput.cpp:1628-1630` and `CParaviewXMLFileWriter.cpp:161-182` (x, y, z joined into one array); `fields.cpp:250, 433, 446-483`; G4's ransSA `flow.vtu` and `surface_flow.vtu` | section 8 (both reviewers) |
| 2 | The hosts copy `reference.momentOrigin`; moving that key to the model frame would make D-025 refuse every auto-mode rotated case | `commands.cpp:27, 53-56`; `pipelines.cpp:355-360`; `CaseDomain.swift:184-190`; `EngineProbe.swift:104`; `SimulationView.swift:207`; `cli-e2e.sh:138` runs in auto mode | section 5's key table |
| 3 | Where R comes from was not said; taking it from the snapshot turns an old rotated run twice | `aerocore.h:321, 328, 338`; `AppAnalysis.swift:58, 64`; `CaseSolver.swift:349-350`; `RunOrphans.swift:89-90` | section 7: only `meshToWind` |
| 4 | Step 1 alone would let a rotated run save mesh-frame numbers | `CaseSolver.swift:349-350` (status and forces saved at the end of a run) | section 13: refusal until step 3 |
| 5 | The test plan's numbers could not all hold: A's CFx, CFz, CMx and CMz are B's turned; `format_number` prints the shortest round-trip form; VTU values are Float32 | `text.cpp:39-44`; `run.cpp:169-173` | sections 5, 6 and 12 |
| 6 | Baking W into kept-mesh previews draws a stale attitude, because the app caches the wall by kept mesh | `AppMeshing.swift:446-456`; `CoreBridge.swift:393-401`; `AppModel.swift:587`; `aerocore.h:186` | section 9 |
| 7 | SU2's sideslip is atan(v_y/v_x): at R = I with α and β both non-zero its axes are skewed, so one attitude had two CDs | SU2's `CConfig.cpp:3906-3930` and `CFVMFlowSolverBase.inl:1974-1976`; `su2_config.hpp:32-37`; `forces.cpp:124-131`; `force_integration.cpp:130` | section 7 |
| 8 | Precision claims were wrong: VTU single precision, history 10 digits | SU2's `CConfig.cpp:1266-1270, 2365-2368` | sections 7, 8 and 12 |
| 9 | `alpha_high` used the case's α, not the flow the mesh sees; `flow_from_behind` needed a tolerance; `flow_leaves_side` warns at R = I too | `case.cpp:575-578` | section 3 |
| 10 | CL/CD is a ratio, never turned | `forces.cpp:20` | section 7 |
| 11 | Minor: build W as T·R·T⁻¹; "mesh inputs bit-identical" contradicted the new keys; the two `domain_of` copies and the export; what stays on P; manual mode's unreadable record | `math.hpp` (Mat4 sums start at +0.0); `api_meshing.cpp:26, 71`; `api_domain.cpp:19`; `run.cpp:135-150` | sections 2, 4 and 6 |
| 12 | The general-rotation test reaches neither SU2's skew nor roll in SU2's run | Rx·e_x = e_x | section 12, test 2 added |

**Checked and found sound by the reviewers:**
- the signs (`math.hpp:84-106`): W = T·R·T⁻¹, d_m = Rᵀ·d, pitch to α + θ, yaw to β − ψ;
- the moments: M = R·M_m about W⁻¹(m) (`CFVMFlowSolverBase.inl:1977-1985`);
- the angle lines, which SU2 overwrites (`CConfig.cpp:3929-3930`);
- the general-rotation test's α ≈ −10.63° and β ≈ 19.68°, within ±90° and below `alpha_high` (`case.cpp:572-583`);
- the `flow_leaves_side` angle;
- D-025's tolerance absorbs the W⁻¹ round trip (`run.cpp:126-127`);
- the old meshes and the mesh key (`MeshKey.swift:31-46`);
- R = I bit-identity when the conversion is skipped at exactly 0.

**The advisor's choices after the review:**
- **The projection rule:** the case's wind axes for every run, with pass-through decided from exact inputs, not a
  tolerance on derived vectors.
- **The pitch-and-yaw pair** as the oracle.
- **The key frames, per file.**
- **Building in a fresh session** from this text.

**The build review** (2026-12-08, at `a6b9bb0`): two read-only reviewers (physics and frames; code integration), each
finding checked by an adversarial verifier. Four findings survived, all fixed in `dee15fc`:
- pure pitch did not wrap α + θ (rotation 355 read 355, with a false `alpha_high` and `AOA= 355`): now
  `remainder(α + θ, 360)`, exact, so the pitch pair stays digit for digit;
- `read_run_frame` accepted a reflection: det R = +1 is now required;
- the G4 pin compared a list with itself: `tests/data/results/g4-ransSA-point-arrays.json`, extracted from the files'
  headers, and a run carrying exactly those arrays opens with a record;
- `aero_geometry_export_stl` was still documented "for the mesher": it keeps the rotation (section 4), so a mesh made
  from it fits only rotation 0; the header and the CLI's help say so.

As built, beyond section 12's list: three tests checked an old sideslip note (the third is the integration note's,
`tests/results/test_forces.cpp`), and two key-list tests gained the documented keys. Two notes for step 4: SU2's
`solver.log` screen columns (LIFT, DRAG, MOMENT_Y) are on its own mesh-frame axes and are not read by the core; and the
end-to-end pairs are inviscid, so step 4 should also open one rotated viscous run's results with its record.

**Step 4 as built** (2026-12-09, `Scripts/tilt-e2e.sh`, V-9): 54 of 54 checks. Beyond section 12's text:
- CL/CD is judged by propagating the 2e-6 on CL and CD, not by 2e-6 itself (a ratio of 6-decimal values);
- history and status values are judged against 1e-9 of the force or moment vector's size, not of each coefficient;
- a field constant everywhere (density) is judged against its magnitude, since its range is 0; fields derived from
  velocity gradients are reported, not judged;
- pair 3's baseline carries the same translation, so it shares A's kept mesh (M = T·A·S includes t);
- one rotated laminar run checks that viscous results open with their record (the review's note).

**Step 5 as built** (2026-12-09, `e92fae1`): the app computes W per kept mesh at each case refresh
(`CaseSummary.meshToWind`, through `CoreAccess.meshToWindMatrix`), never stored with the cached wall, and shows a wall
only with its W; the renderer draws it with view-projection × W. The Rotation help and the area labels have section 9's
and section 5's texts. The forces notes reach the run summary and Analysis unchanged (section 10). The self-test's real
run adds the pitch pair on the same kept mesh (CL, CD and CSF within 1e-7; 26 of 26). A package test checks that W
follows a rotation edit while the wall is neither reloaded nor rebaked: compiled, not run (item 20).

