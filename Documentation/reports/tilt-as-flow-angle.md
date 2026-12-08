# Tilt in placement as a flow angle: specification (D-032, item 1)

_2026-12-08 · P13's side session. Written before any code; the advisor reviewed the design and its gaps (section 14).
Implementation waits for the message D-032 and the limiter study (`limiter-default.md`, section 8) owe the user._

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
- computes alike.

## 2. Frames and matrices

| Frame | From file coordinates | Used for |
|---|---|---|
| Wind axes (X downstream, Y starboard, Z up) | P = T·R·A·S, unchanged (`aero_case_placement_matrix`) | the case's α, β, moment origin and translation; everything shown to the user |
| Model frame = mesh frame | M = T·A·S | `surface.stl`, `domain.geo`, the mesh, SU2's input and output |

- **Mesh to wind:** W = P·M⁻¹ = T·R·T⁻¹, a rotation R about the point t (the translation). For points,
  p_w = R(p_m − t) + t; for vectors, v_w = R·v_m.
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
- **New checks in `validate_case`**, on the flow the mesh sees, whatever its source (rotation, α or β):
  - **Error `flow_from_behind`:** d_m,x < 0, so the flow meets the model more than 90° off its X axis and would
    enter through the box's downstream face. α = 90° stays allowed, as today.
  - **Warning `flow_leaves_side`:** the angle θ_m between d_m and +X exceeds atan(min(lateral, vertical) / downstream)
    of the case's domain: 26.6° with the defaults 5, 5 and 10. Beyond it the wake leaves the box through a side face
    instead of the downstream face.
  - **Info `rotation_is_attitude`:** a rotation component above 45°. "Rotation is the model's attitude to the wind
    and is computed as a flow angle (D-032). To orient a model, use Forward and Up."
- **Unchanged:** the case's own α and β checks (`alpha_range`, `alpha_high` above 15°, `beta_range`).
- **Today's use** (searched 2026-12-08): no project, self-test or end-to-end case has a non-zero rotation. The core's
  matrix tests use 90° turns of `placement_matrix` only.

## 4. Meshing and the domain

- **`aero_meshing_prepare` and `aero_domain_json`** compute the bounds, projected areas, domain and `surface.stl` with
  M instead of P. `domain.geo` and every number of `aero_domain_json` are in the model frame.
- **`mesh-inputs.json` records the frame:** `"meshFrame": "model"`. A record without it is from before this change.
- **The mesh key** (D-022, D-027) keeps its definition. `surface.stl` and `domain.geo` no longer depend on the
  rotation, so one kept mesh serves every attitude.
- **Meshes kept before this change** are safe:
  - a rotated one has another `surface.stl`, so its key never matches a new one;
  - one made at rotation 0 is identical and stays valid.
- **`aero_solver_prepare` checks the frame** (with D-025's read of `mesh-inputs.json`, in auto and manual mode). It
  refuses with `AERO_ERR_INVALID_CASE` when the record lacks `"meshFrame": "model"` and its embedded case has a
  non-zero rotation: "the mesh was made with the rotation applied; mesh again". A mesh without the record (the CLI's
  `--mesh` with a foreign file, manual mode) is the caller's responsibility, as in D-025. `aerocore.h` says so.

## 5. Reference values

- **Auto length and area** come from the model frame: the X extent, and the projection on the model's XY (planform)
  or YZ (frontal). They do not depend on attitude, as for α. Texts that say "projected on XY/YZ" (`case.hpp`,
  `aerocore.h`, the app's help) become "on the model's XY/YZ (wind XY/YZ at zero rotation)".
- **Auto moment origin.** The domain module's point (a quarter of the length behind the model's front, on its centre
  line) is in the model frame. The case stores it in wind axes, as W(point), which moves with the body. D-025's
  comparison maps the case's value back with W⁻¹ and compares in the model frame. Hosts copy W(point).
  `aero_domain_json` gives both: `reference.momentOrigin` (model) and `reference.momentOriginWind`.
- **Manual moment origin.** Given in wind axes as today; SU2 receives W⁻¹(m). A manual origin is not attached to the
  body, so moments about it are exactly today's.
- **What changes for a case that is already tilted:** the auto values. Its reference length, area and moment origin
  become those of the untilted body, as α has always had. A note on each run says so (section 10).

## 6. Solver configuration

- **Velocity:** `INC_VELOCITY_INIT` = V∞·d_m.
- **Angle lines:** the `AOA` and `SIDESLIP_ANGLE` lines, written "for readers", carry α_m and β_m. A comment line
  names the case's α, β and rotation.
- **Moment origin:** `REF_ORIGIN_MOMENT_X/Y/Z` = W⁻¹(m).
- **At R = I nothing changes:** config, mesh inputs and every number stay bit-identical to today. The conversion
  code is not entered, so `test_su2_config`, the pinned fixture and V-1 to V-7 stay valid.
- **Pure pitch** (rotation (0, θ, 0) and β = 0): d_m comes from the angle α + θ through `flow_state`'s own
  expression, not a matrix product. Pitch through placement and the same α then give bit-identical velocity lines
  whenever α + θ is exact in floating point (for example 0 + 5 or 2.5 + 2.5).

## 7. Forces, history and status in wind axes

SU2 writes CFx, CFy, CFz and CMx, CMy, CMz in the model frame. It writes CL, CD and CSF along its own axes, which it
derives from `INC_VELOCITY_INIT` (α_m, β_m). Those equal the case's axes only at R = I and in pure pitch.

- **When R ≠ I, the core reports in wind axes:**
  - F = R·F_m;
  - M = R·M_m, about the case's moment origin, which SU2 used as W⁻¹(m);
  - CL = F·l, CD = F·d, CSF = F·s, with `flow_state`'s l, d and s for the case's α and β.
- **Where:**
  - `forces_breakdown.dat`: the total and each part (pressure, friction, momentum), so `aero_solver_forces_json` with
    source "solver";
  - every `history.csv` row, from its CFx-CFz and CMx-CMz: `aero_solver_history_json` (the live monitor and the
    saved plots), `aero_solver_status_json` (the verdict's coefficient window), and the forces fallback with source
    "history".
- **Precision.** The breakdown prints 6 decimals, so rotated breakdown values carry up to about 2e-6. The history has
  full precision. Tests set their tolerances from this.
- **At R = I** values pass through unchanged, bit for bit.
- **Notes:** `aero_solver_forces_json` adds one: "Model meshed unrotated; the flow was turned by the rotation
  (D-032). Coefficients are in wind axes."

## 8. Results

- **The run records its frame.** `aero_solver_prepare` writes `"meshToWind": {"rotationDeg", "about", "matrix"}` into
  `run-inputs.json`; the matrix is W, 16 numbers, column-major. Runs made before this change have no record and are
  read as identity: their mesh held the rotated body, and they are shown as before.
- **`aero_results_open` applies W** to every volume and surface point, and R to these 3-component point arrays by
  name: `Velocity`, `Skin_Friction_Coefficient`, and `Normal` when present. When R ≠ I, any other 3-component point
  array makes `aero_results_open` fail with `AERO_ERR_UNSUPPORTED`, so nothing is shown in the wrong frame. A test
  pins today's list of SU2's arrays.
- **Downstream code stays as it is,** now in wind axes:
  - derived fields (vorticity, Q-criterion, total-pressure coefficient), computed after the transform;
  - slices, probes and streamlines;
  - the core's own force integration (`force_integration.cpp`, with the run's flow state).

## 9. What hosts are given

Everything the core hands a host to draw is in wind axes:
- the placed surface and its bounds (P, unchanged);
- the domain box (`aero_domain_render_mesh`, with W applied, so the box is drawn tilted around the tilted body);
- mesh previews from `mesh.su2` (`aero_volume_mesh_*` and the slice "crinkle cut"), with W applied. W comes from the
  case being shown, because one kept mesh serves every attitude; these calls gain the case or the matrix as an
  argument;
- results (section 8).

`aero_domain_json`'s numbers stay in the model frame; it adds `"meshToWind"`.

**The app's help** for Rotation becomes: "The model's attitude to the wind, in degrees about X, Y and Z. AeroTrace
meshes the model unrotated and turns the flow instead, so a rotation computes like α and β (D-032). To orient a model,
use Forward and Up."

## 10. Old projects and runs

- **Runs** made before this change keep identity and are shown as before. Their case snapshot says what they were.
- **A case with a rotation** meshes again on its next run (new key). Its auto reference values change (section 5).
- **Each run with R ≠ I** gets a note in `aero_solver_forces_json` (section 7) and in the app's run summary.

## 11. Limitations

- **Free air only,** the only domain kind. A ground or symmetry plane would break the equivalence: a tilted body
  near a ground is not a turned flow. A future domain kind must then refuse the conversion or mesh the rotation; that
  will be its own decision.
- **The wake box stays along the model's X.** A body tilted in placement loses the wake-box alignment it has today,
  where the box follows wind X; it is the same as α today.
- **Orientation fixes off the axes** (a model drawn yawed in its file) now count as attitude (section 3's info).

## 12. Tests and acceptance

**Core unit tests:**
1. **R = I.** Every existing test stays unchanged: configs, mesh inputs, forces, history, results.
2. **Matrices:**
   - W = P·M⁻¹ for random placements;
   - d_m = Rᵀ·d;
   - pure pitch: the angle path equals α's bit for bit;
   - the sign table of section 2: pitch to α, yaw to −β, and roll mixing lift and side.
3. **`validate_case`:** the three new checks at their boundaries.
4. **`aero_solver_prepare`:** refuses an old-frame mesh with a rotation; accepts one at rotation 0; writes
   `meshToWind`.
5. **Forces and history:** synthetic `forces_breakdown.dat` and `history.csv` with known F_m and M_m (roll, yaw with
   pitch, a translation) give the rotated values within the printed precision; at R = I, bit-identical.
6. **Results:** a fixture opened with a `meshToWind` has its points and vectors turned. A probe and a slice equal the
   baseline's turned by R. An unknown 3-component array is refused.

**End-to-end, real SU2 on one kept mesh, CLI** (`Scripts/cli-e2e.sh` or its own script):
1. **Pitch pair.** Rotation (0, 5, 0) with α 0, and rotation 0 with α 5:
   - byte-identical `surface.stl` and `domain.geo`, so the same kept mesh;
   - configs identical apart from comment lines;
   - histories identical in every column but wall time;
   - identical forces.
2. **General rotation.** R = Rz(20°)·Ry(10°)·Rx(15°) with a non-zero translation. α and β are chosen so that d_m is
   +X: then SU2's run is the zero-attitude baseline's, the same kept mesh with the flow along X.
   - Every reported force and moment (about a manual moment origin, also turned), probe value and velocity vector
     must equal the baseline's turned by R. The tolerance is 1e-6 for breakdown values; for the rest, about 1e-9 of
     their range, since the velocity line differs from the baseline's only in the last digits.
   - This test exercises roll, yaw, the moment origin with a translation, and the results transform. The pitch pair
     cannot.

**App:** package tests for the help text and the display frames (box and previews drawn with W); the self-test adds
the pitch pair's coefficient check on a real run.

## 13. Steps

1. **Core, model and meshing:** the matrices, the checks, meshing in the model frame, `meshFrame`, the frame check in
   `aero_solver_prepare`, the config. Tests 1-4.
2. **Core, forces, history and status in wind axes.** Test 5.
3. **Core, results transform and display frames.** Test 6; the core's render and volume-mesh calls.
4. **CLI end-to-end:** the pitch pair and the general rotation.
5. **App:** help text, display, the D-025 copy of the moment origin, the self-test check.
6. **Documents:**
   - ARCHITECTURE (frames);
   - CFD_METHODS (attitude as flow angle);
   - VALIDATION, a V-entry for the two end-to-end tests;
   - the reference-value texts.

## 14. Review

**The advisor reviewed the design before this text was written.** It confirmed the frames and named the gaps this
specification now closes:
- a reused mesh in the wrong frame (section 4);
- the history and status in SU2's own axes (section 7);
- an acceptance test that pure pitch cannot reach (section 12, test 2);
- a limit taken from the box and wake (section 3);
- display frames and the R = I bit-identity (sections 6 and 9);
- precision, the named vector arrays and the reference-value texts (sections 5, 7 and 8);
- the limitations (section 11).

**The two-reviewer review** that CLAUDE.md names for a new specification follows once it is committed, if the
5-hour window allows. Its changes are listed here.
