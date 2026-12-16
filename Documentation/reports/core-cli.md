# The `aerotrace` command-line tool — report

_Session 11 (2026-11-17): third part (specification, stage A), fourth part (stage B item 7) and fifth part (stage B
item 8), sixth part (D-020). Specification: `CLI` + `PRE` in `Scripts/workflows/core-modules.workflow.js`, reviewed by the advisor before
coding. Code written by the lead session; no workflow for the code._

## Status

Stages A and B are done: every item of the specification is implemented and tested, except item 9's section in
`Documentation/DEVELOPMENT.md` (that file does not exist; the usage notes are below). The [B] criterion was "CL within 5 %
of 0.2975"; Gmsh's mesh-to-mesh scatter is wider, so it is now 10 % for a fresh mesh, plus an exact check that
`solve run` repeats on one mesh (D-020, see "End to end").

```
Scripts/build-core.sh   ->  100% tests passed out of 11 (test_cli: 13 cases, 246 assertions)
Scripts/cli-e2e.sh      ->  through the launcher on the tracer wing: 17/17 since D-020 (16 checks before, five attempts below)
```

| Item | State |
|---|---|
| 1 shape (`cli/`, namespace `aerotrace`, C API only, `run_cli`) | tested |
| 2 conventions (JSON on stdout, exit codes, usage errors, path check) | tested; the D-012 hint checked by hand only |
| 3 commands without files | tested |
| 4 case files | tested |
| 5 geometry and domain | tested |
| 6 prepared and finished runs (incl. the auto-mode reference copy) | tested |
| 7 running an engine (`cli/process.cpp`, `run_job`) | tested: 4 cases with `/bin/sh` scripts; Gmsh, SU2 and a stop through the launcher |
| 8 pipelines (`cli/pipelines.cpp`: `mesh run`, `solve run`, `run`) | tested: failing engines in `test_cli`; the tracer wing with `Scripts/cli-e2e.sh` |
| 9 help text | tested; usage notes below |
| 10 launcher `Scripts/aerotrace.sh` | checked by hand and by `Scripts/cli-e2e.sh` |
| 11 tests [A] / [B] | passing; the [B] CL criterion failed in three of ten checks (above) |

## End to end (`Scripts/cli-e2e.sh`, 2026-11-17)

Case: the defaults with α = 5° (session 10's case): 30 m/s, sea level, inviscid, draft preset. Tools from the launcher:
Gmsh inside Apple's Python, SU2 staged on the internal disk. Each attempt meshes twice: once for `mesh run` (whose
mesh `solve run` then uses) and once inside `run`. Every attempt is listed; none was repeated to get a pass.

| Attempt | `mesh run` cells | `solve run` CL | `run` cells | `run` CL | cross-check − SU2 | checks |
|---|---|---|---|---|---|---|
| 1 | 90,919 | 0.296931 | 91,628 | 0.286469 | 4.3e-7 | 16/16 |
| 2 | 91,442 | **0.281660** (−5.3 %) | 91,202 | 0.283796 | 4.8e-7 | 15/16 |
| 3 | 91,744 | 0.287796 | 91,564 | 0.299001 | −2.0e-7 | 16/16 |
| 4 (after the review fixes) | – | **0.274381** (−7.8 %) | 91,206 | **0.278012** (−6.6 %) | – | 14/16 |
| 5 (after the advisor's fixes) | – | 0.289098 | 92,017 | 0.294266 | – | 16/16 |

Every run converged (37–38 iterations, SU2 about 4 s; Gmsh about 0.6 s; the script about 13 s). Mesh verdicts:
acceptable. The ten CL values: 0.2744–0.2990, mean 0.287, σ 0.008; three are more than 5 % below 0.2975, and two (attempt 4)
are below the lowest of V-2's seven meshes (0.280). Checks that separate the CLI from the mesh: the CLI's
`config.cfg` equals session 10's byte for byte; its `domain.geo` and `mesh-inputs.json` differ from session 10's only
in Gmsh's thread count (`General.NumThreads` 8 from the launcher, CPUs − 2, against 4); SU2 gives CL 0.278012 twice on
one mesh, the value `run` reported. So the spread comes from the meshes. Tested at the user's request (five attempts with `AEROTRACE_JOBS=4`, so `General.NumThreads = 4`): ten CL
values 0.2812–0.2991, mean 0.2926, σ 0.0050, one more than 5 % low (0.2812); with 8 threads: mean 0.2871, σ 0.0080,
three low. The difference (+0.0055, t ≈ 1.8 with ten values each) points to the thread count but does not prove it;
with 4 threads the mean is close to V-2's 0.294. The user then made 4 threads the launcher's default (D-019);
the 5 % criterion stayed. After the V-2 troubleshooting (no Gmsh setting repeats a mesh) the user replaced it (D-020):
a fresh mesh's CL within 10 %, and a second `solve run` on the `mesh run` mesh must give identical coefficients.
First run with 17 checks: 17/17 (CL 0.285664 twice on one mesh, `run` 0.294571).
Decision for the user: `NEXT_SESSION.md` section 4, item 16. The other checks: labels (draft, inviscid, converged,
indicative, drag not reliable), the reference area copied into the case (4.0 m², not the case's 1.0), and the stop.

Stop check: `solve run` with an unreachable residual target, `kill -INT` after the first progress line: exit 130,
"aerotrace: stopped" on stderr, the document with `"stopped": true`, no `SU2_CFD` left running.

## Review (session 11, fifth part)

One read-only review agent (Sonnet) checked `83d97ef` and `6402cb7` after the advisor's review before coding (a
four-agent review workflow was refused by the permission check). Five findings, all confirmed by reading the code:

1. Bug: a relative executable (`"su2":"bin/SU2_CFD"`) was looked up after the child changed into the job's working
   directory. Fixed: `resolve_executable` makes it absolute (test: a relative executable).
2. A stop during a core call between engines in `run` (validation, domain, prepare, cross-check) killed the CLI
   without the document. Fixed: `run` holds a `StopSignals` guard for its whole run and checks it before each step
   (test: `run` stopped in its mesh step).
3. SIGHUP and SIGQUIT were not handled, so a closed terminal left SU2 running. Fixed: they stop the job like SIGINT;
   a SIGHUP the caller ignores (`nohup`) stays ignored (the advisor caught the first fix overriding it). Checked by
   hand through the launcher: SIGHUP gives exit 130 with no `SU2_CFD` left; with SIGHUP ignored the run goes on and
   SIGTERM then gives 130.
4. A stop while the engine was still starting (child blocked before `execve`) was not seen; an inherited SIG_IGN for
   SIGCHLD would make `waitpid` fail. Fixed: the start-up wait polls and kills the child on a stop; SIGCHLD gets its
   default action while a guard exists. Not tested.
5. Processes an engine leaves behind after it exits on its own are not stopped. Not fixed: doing it safely needs
   `waitid(WNOWAIT)` before reaping (otherwise `kill(-pid)` could reach a reused process group); Gmsh and SU2 leave
   none. Known limitation.

Also from the review: the polling test now shows ticks while the engine runs (not only the final one).

## Facts (checked 2026-11-17)

- An ad-hoc-signed program cannot load `libAeroCore.dylib` from the T7 (dyld `open()` errno 1); a staged copy of
  `bin/aerotrace` with `lib/libAeroCore.0.dylib` runs from the internal disk (41 MB with `SU2_CFD`). D-018.
- The staged CLI can start Apple's `/usr/bin/python3` with `gmsh-run.py` on the T7: Gmsh ran and wrote its mesh to
  the internal disk.
- The core's messages for a T7 file carry no errno ("exists but cannot be opened for reading"), so the CLI opens every
  path argument itself first.
- The core keeps a relative `workingDirectory` in a job spec; `job_from_json` makes it absolute (the child changes
  into it before opening the log).
- SU2 ends with exit code 0 after SIGTERM.
- `aero_solver_history_json` on a prepared run that never ran returns `"rows": 0`, not an error.
- Gmsh's "Meshing 2D..." line is not reported: its fraction (0.3) equals that of "Done meshing 1D".
- On macOS a command word such as `results` can match a file in the working directory (paths ignore case): the
  launcher only treats words containing "/" as paths.
- A test binary started by hand puts its files in `Build/core/Release/test-tmp` on the T7 and fails with EPERM
  (D-012). `Scripts/build-core.sh` points `AERO_TEST_TMP_DIR` and `AERO_TEST_DATA_DIR` at the internal disk; do the
  same for single cases.

## Deviations

1. `results forces`, `solve status` and `solve forces` read `RUN/case.snapshot.json` when `--case` is missing (the
   specification after the advisor's review; the case the run was prepared with).
2. `geometry export` prints `{"path","bytes"}`; `bytes` is `null` if the size cannot be read.
3. A failed start (working directory, log, `execve`) is reported by the child through a close-on-exec pipe (step and
   errno), not as text the child writes: `strerror` is not async-signal-safe. The CLI appends the text to the log
   and fails with exit 3, so an engine's own exit code 127 stays an ordinary result.
4. `run_job` sends SIGKILL to the group after a second stop signal or 10 s after SIGTERM; the engine's stdin is
   `/dev/null`; SIGHUP and SIGQUIT stop a job like SIGINT and SIGTERM, but an ignored SIGHUP (`nohup`) stays
   ignored. Besides the signal count the CLI keeps the
   number of live `StopSignals` guards and the handlers they replaced (item 1 allows only the signal flag).
   Leading arguments of a tool command (`gmsh-run.py`'s path) are passed unchanged: give absolute paths.
5. Items 2 and 8 conflict for failures. `mesh run` and `solve run` print their document for exit 0, 3, 4 and 130,
   and nothing for exit 1 (a failed core call), as item 2 says. `run` prints what it has with `stoppedAt` for any
   failed step, exit 1 included (item 8). Its geometry file is checked before it starts (exit 1, nothing printed).
6. Engine steps add `"signal"` (null, or the signal that ended the engine; `"exit"` is then null) and
   `"stopped": true` when stopped. `"events"` lists the messages of the warnings and errors.
7. After a failed engine the follow-up calls (mesh report, solver status) are best effort: null, with the core's
   message on stderr. After a normal end they must succeed (exit 1 otherwise).
8. `run` validates the geometry, not the case: an invalid case fails in `aero_domain_json` (exit 1, `stoppedAt`
   "domain").
9. Progress lines start with "mesh: " or "solve: "; each step also prints the engine it starts and a closing line
   ("mesh: done in 0.6 s: 91628 cells, verdict acceptable"; "solve: done in 4.0 s: converged, cl …, cd …"), and
   `run` prints the cross-check's two CL values.

## Not checked

- The D-012 hint inside a test (EPERM cannot be produced on the internal disk); checked by hand.
- `--out` for `surface` and `isosurface` (only `slice` and `streamlines` were written and read back).
- Ctrl-C typed in a terminal (the stop check sends SIGINT with `kill`), and stopping `mesh run` (Gmsh takes 0.6 s).
- A Gmsh run with an "error" event but exit 0 (exit 3 by design, not produced).

## Usage

`aerotrace` (`Source/Core/cli`) prints one JSON document per command; `Scripts/aerotrace.sh help` lists the commands.
On this Mac it runs only through `Scripts/aerotrace.sh`, which copies the CLI, `libAeroCore.0.dylib` and `SU2_CFD`
to the internal disk and sets `AEROTRACE_TOOLS` (D-018). Its inputs and outputs must be on the internal disk too:

```bash
W="$TMPDIR/aerotrace-run" && mkdir -p "$W" && cp Validation/runs/gmsh-dev/wing.stl "$W/"
Scripts/aerotrace.sh case default > "$W/case.json"
Scripts/aerotrace.sh run "$W/wing.stl" --case "$W/case.json" --dir "$W/work" > "$W/result.json"
Scripts/aerotrace.sh results slice "$W/work/run" --origin 0 0 0 --normal 0 1 0 --out "$W/slice.vtk"
```

`run` meshes in `WORK/mesh` and solves in `WORK/run`; `mesh run` and `solve run` do one step each. Exit codes:
0 success, 1 failed, 2 usage error, 3 unusable (a check said no, or an engine failed), 4 not converged, 130 stopped.
`Scripts/cli-e2e.sh` repeats the end-to-end checks.

## Files

- `Source/Core/cli/`: `cli.hpp`, `internal.hpp`, `main.cpp`, `args.cpp`, `core.cpp`, `commands.cpp`, `process.cpp`,
  `pipelines.cpp`
- `Source/Core/tests/cli/test_cli.cpp`, `test_process.cpp`; the `test_cli` block in `Source/Core/CMakeLists.txt`
- `Scripts/aerotrace.sh` (launcher), `Scripts/cli-e2e.sh` (end to end)
