# Integration through the C API — solver half (session 10, 2026-11-17)

The front half (geometry → domain → meshing → Gmsh → mesh report) first ran in session 9
(`core-geometry.md`). This run drives the whole chain, SU2 included, the way a host would.

## What ran

`Validation/tools/smoke_solver.py WORK OUT [ALPHA]` under `/usr/bin/python3 -I`, loading
`libAeroCore.dylib` with `ctypes`:

tracer wing STL → `aero_geometry_validate_json` → `aero_domain_json` (reference values copied into the
case, as `aerocore.h` requires for "auto" mode) → `aero_meshing_prepare` → Gmsh job →
`aero_meshing_report_json` → `aero_solver_prepare` → SU2 job, polled with `aero_solver_history_json` and
`aero_solver_status_json` every 0.2 s → `aero_solver_status_json`, `aero_solver_forces_json` → error paths.

Jobs run exactly as the contract describes: `executable` + `arguments` in `workingDirectory`,
`environment` added, stdout+stderr captured into `log`. Tools:
`{"gmsh": ["/usr/bin/python3", "-I", ".../MeshingTools/gmsh-run.py"], "su2": "<WORK>/bin/SU2_CFD", "threads": 4}`.
SU2's binary, the mesh and the run directory are on the internal disk (D-012); the script copies the
evidence to the T7. Evidence (git-ignored): `Validation/runs/solver-check/evidence/` and
`evidence-reference-not-copied/`.

Case: `aero_case_default_json` with α = 5° (the default is 0°): 30 m/s, sea level, inviscid, at most
1000 iterations, draft mesh preset.

## Results

| Step | Result |
|---|---|
| Gmsh job | exit 0, 1.0 s, 91,386 cells; volmesh `acceptable` (issue `some_poor_cells`) |
| SU2 job | exit 0, 5.2 s; `converged` after 37 iterations, pressure residual down 4.23 orders |
| Live polling | 25 polls while SU2 ran: states `notStarted` → `running` → `converged`; history rows only grew; no errors |
| CL | **0.2975** (tracer bullet 0.3052 at 195k cells: −2.5 %; V-1 0.308–0.318) |
| CD | −0.0134 (wrong sign, as in V-1: no usable drag on draft meshes) |
| CMy (¼ chord) | −0.0213 (tracer bullet −0.0167) |

Independent checks in the script: the forces JSON equals `forces_breakdown.dat` and the last row of
`history.csv` for CL, CD and CMy to every printed digit; lift = CL·q·S exactly; q = ½ρV² = 551.25 Pa.
The generated configuration differs from the tracer bullet's only in `ITER` (1000 vs 1500), the
surface CSV output, the mesh file name and number formatting.

## Findings

1. **"auto" reference values are a host step the core does not check.** Without the copy from
   `aero_domain_json`, `aero_solver_prepare` accepted the case's stored values (area 1 m², length 1 m,
   moment origin 0) and SU2 normalised by them: CL 1.2189 and CMy −0.397, four times the true CL. Nothing in
   the job, `run-inputs.json`, the status or the forces JSON flags it; only the forces JSON's
   `reference.area` (1.0) shows it. Dimensional lift is unaffected. The mesh job's `mesh-inputs.json`
   already holds the derived values (`domain.reference`: length 1, area 4, origin [0.25, 0, 0]).
   Options for the lead (none implemented): (a) in "auto" mode `aero_solver_prepare` compares the case's
   values with `mesh-inputs.json` next to the mesh and fails (or notes) on a mismatch; (b) hosts switch
   the mode to "manual" when they copy, and the core refuses "auto"; (c) keep it a host duty and say so
   at `aero_solver_prepare` as well.
2. **Gmsh does not repeat itself; SU2 does.** Five more Gmsh runs of the same `domain.geo`: 91,547,
   91,352 and 91,428 elements with `-nt 4`; 90,866 and 91,843 with `-nt 1`; every `mesh.su2` differs.
   SU2 on one mesh gives CL 0.297477 twice; with `REF_AREA = 1` it gives exactly 4× (1.189908), so the
   reference values only rescale. Over seven meshes of the same case: CL 0.280–0.308 (mean 0.294,
   σ 0.010), CD −0.0122 to −0.0139, CMy −0.016 to −0.024. Re-meshing alone moves draft lift by about ±5 %,
   and rerunning an unchanged case gives a different answer. Recorded as V-2 in `VALIDATION.md`. Cause not
   investigated (candidates: surface remeshing, optimisation, containers ordered by pointer).
3. **Error paths: 39 checks, 28 against documented codes (all right), 11 undocumented behaviours recorded.** Every code `aerocore.h` documents is
   returned (null pointers → `INVALID_ARGUMENT`, malformed JSON → `INVALID_JSON`, a non-object or a negative
   speed → `INVALID_CASE`, missing mesh → `IO`, leaky wing → `GEOMETRY`, junk `.stl` → `FORMAT`). No output
   pointer is set on failure; a failed `aero_solver_prepare` creates no directory; a foreign `mesh.su2` in
   the run directory is refused and left untouched; preparing again removes and lists old outputs; a case that
   differs from the run's snapshot gets a note and the run's own reference values. Behaviour the header does
   not state: history of a prepared, unrun directory → `OK`, 0 rows; `from_row` past the end → `OK`, empty
   series; negative `from_row` → `INVALID_ARGUMENT`; forces before a run → `IO`; a missing run directory →
   `IO` for history, status and forces; mesh report without a mesh → `IO`; unknown extension → `UNSUPPORTED`;
   `aero_string_free(NULL)` is safe.
4. **A VTK pipeline error still reaches stderr.** Loading a text file named `.stl` printed
   `vtkExecutive.cxx:730 ERR| ... vtkSTLReader returned failure` (status and message were right). The
   observer added in session 9 catches the reader's errors, not the executive's.
5. **The Gmsh job captures into Gmsh's own log file.** The job's `log` is `gmsh.log`, which is also the
   `-log` target. On success the file is intact (138 `Info` lines; Gmsh prints nothing to stdout in API
   mode). Not reproduced: on failure the wrapper's stderr line would land at offset 0 of the same file, over
   Gmsh's first line. A separate capture name (for example `gmsh.out`) would remove the question.

## Cost

About 10 % of a 5-hour window (83 % → 93 %), weekly 11 % → 12 %; the conversation reached about 265k tokens,
175k of them before any work.
