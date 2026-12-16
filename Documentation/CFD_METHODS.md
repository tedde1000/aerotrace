# AEROTRACE — CFD methods

_Started 2026-12-08 with the two methods of the tilt conversion (D-032; the specification is
`Documentation/reports/tilt-as-flow-angle.md`, built in the core at `8a4dbd4`, `babadff`,
`a6b9bb0` and `dee15fc`). D-011 planned this file; until now each method was described where it
was decided: the solver set-up in `Documentation/reports/core-solver.md`, the meshing recipe in
`core-meshing.md`, the validation method in `validation-naca0012.md` section 4. Further methods
move here as they are revisited._

## 1. The model's attitude is a flow angle (D-032)

**Frames.**

| Frame | From file coordinates | Holds |
|---|---|---|
| Wind axes (X downstream, Y starboard, Z up) | P = T·R·A·S | the case's α, β, moment origin and translation; everything shown to the user |
| Model frame = mesh frame | M = T·A·S | `surface.stl`, `domain.geo`, the mesh, SU2's input and output |

S is the scale, A the axis mapping (Forward to −X, Up to +Z), R = Rz·Ry·Rx the rotation
(`geometry.rotationDeg`) and T the translation t. Mesh to wind axes is W = P·M⁻¹ = T·R·T⁻¹, a
rotation about t; the core builds it from R and t, never by inverting M. With all three rotation
components 0 (−0 counts as 0) the frames coincide and no conversion code runs: nothing SU2 or Gmsh
reads changes, bit for bit.

**The free stream in the mesh frame.** In wind axes d(α, β) = (cos α cos β, sin β, sin α cos β).
The mesh sees d_m = Rᵀ·d, with α_m = atan2(d_m,z, d_m,x) and β_m = asin(d_m,y). Signs: a positive
rotation about Y lifts the nose (at −X), so in pure pitch α_m = α + θ; in pure yaw β_m = β − ψ.
Pure pitch (rotation (0, θ, 0), β = 0) takes the angle path: d_m = d(α + θ, 0), with α + θ wrapped
exactly into [−180°, 180°], so a tilt and the same α give the same SU2 input digit for digit
whenever α + θ is exact.

**What SU2 gets.** `INC_VELOCITY_INIT` = V∞·d_m. The `AOA` and `SIDESLIP_ANGLE` lines carry α_m
and β_m for readers only: SU2 derives its incompressible angles from the velocity. The moment
origin: in auto reference mode the mesh's recorded model-frame origin exactly; in manual mode
W⁻¹ of the case's origin, so the moments are about the same physical point as the user gave.

**Reference values.** In auto mode the length is the model's X extent and the area its
projection on the model's XY (planform) or YZ (frontal) plane: wind XY and YZ at zero rotation.
They do not depend on the attitude, as they never depended on α. The moment origin p_m (a quarter
of the length behind the model's front, on its centre line) is a model-frame point; hosts copy
its wind-axis image W(p_m) into the case, and D-025's check compares W⁻¹ of the case's origin with
the recorded p_m.

**Meshes.** `mesh-inputs.json` records `"meshFrame": "model"`. One kept mesh serves every
attitude. A mesh recorded before D-032 with a rotation applied is refused ("mesh again"); one
made at rotation 0 holds the same body and stays valid. A mesh without a record is the caller's
responsibility and is taken as the model frame.

**Checks** (`validate_case`, on the flow the mesh sees):
- error `flow_from_behind` when d_m,x < −1e-12 (the flow would enter through the box's
  downstream face; the tolerance keeps a nominal 90° allowed);
- warning `flow_leaves_side` when the angle between d_m and +X exceeds
  atan(min(lateral, vertical) / downstream) of the domain, 26.6° with the defaults: the wake would
  leave through a side face. It applies at zero rotation too;
- warning `alpha_high` on α_m when rotated (on α otherwise), above 15°;
- info `rotation_is_attitude` for a rotation component above 45°: to orient a model, use Forward
  and Up.

**Limits.** Free air only: a tilted body near a ground or symmetry plane is not a turned flow. The
wake box stays along the model's X, as for α. The conversion buys agreement, not correctness
(V-8, D-033): a tilt and the same α now agree, but α's own answer still moves with the flow's
angle to the mesh axes.

## 2. Coefficients on the case's wind axes (the projection rule)

**What SU2 writes.** CFx–CFz and CMx–CMz in the mesh frame. CL, CD and CSF on SU2's own axes,
which an incompressible run derives from `INC_VELOCITY_INIT` as α_su2 = atan(v_z/v_x) and
β_su2 = atan(v_y/v_x). These are the case's wind axes only when there is no rotation and α or β is
0; at α = β = 10° SU2's sideslip is 10.15°.

**The rule.** One attitude has one set of coefficients, however it is given:
- SU2's values pass through bit for bit when the run's `run-inputs.json` has no `meshToWind`
  record and the run's α or β is exactly 0. Every V-entry, fixture and self-test case before D-032
  is of this kind.
- Otherwise the core recomputes, for the total and each part (pressure, friction, momentum):
  F = R·F_m and M = R·M_m (R the identity without a record), then CL = F·l, CD = F·d and CSF = F·s
  with l = (−sin α, 0, cos α), d = (cos α cos β, sin β, sin α cos β) and
  s = (−sin β cos α, cos β, −sin β sin α); CL/CD is the ratio of the new totals.
- R comes only from the run's `meshToWind` record (it must be a rotation, det R = +1); the angles
  from the run's `case.snapshot.json`, else the caller's case. A run made before D-032 with a
  rotation has no record: its body was rotated in the mesh, and its numbers pass through as before.
- SU2's moments are about W⁻¹(m) in the mesh frame; turned by R (det R = +1) they are the moments
  about m in wind axes.

The same rule serves `aero_solver_forces_json` (breakdown and parts, and the history fallback),
`aero_solver_history_json` (every row, CEff included) and `aero_solver_status_json` (its
coefficient window). Residual columns stay in the mesh frame: they are norms of the mesh-frame
equations. A note says when the core recomputes, and another when the run has a record. SU2's
`solver.log` screen columns (LIFT, DRAG, MOMENT_Y) stay on its own axes; the core does not read
them.

**Precision.** `forces_breakdown.dat` prints 6 decimals, so a recomputed breakdown value carries
up to about 2e-6; `history.csv` carries 10 significant digits.

**Results.** With a record, `aero_results_open` maps every point by W and turns `Velocity`,
`Vorticity` (a pseudovector: R·ω because det R = +1), `Skin_Friction_Coefficient` and `Normal` by
R before anything is derived, so slices, probes, streamlines, derived fields and the core's own
force integration are in wind axes. Any other point array with more than one component is refused
then, so nothing is shown in the wrong frame. The list was pinned from a real 3-D viscous run
(G4's ransSA files; `tests/data/results/g4-ransSA-point-arrays.json`). SU2 writes these files in
single precision.

**What changed for existing runs.** Only runs at zero rotation with α and β both non-zero: their
CD and CSF moved from SU2's axes to the case's. No V-entry, fixture or self-test case had both.
