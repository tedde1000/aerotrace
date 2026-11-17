# The `aerotrace` command-line tool — report (stage A; stage B item 7)

_Session 11, third part, 2026-11-17. Specification: `CLI` + `PRE` in `Scripts/workflows/core-modules.workflow.js`
(reviewed by the advisor before coding). Implemented directly by the lead session; no workflow. Stage B item 7: session 11, fourth part._

## Status

Stage A is done: items 1–6 and the [A] tests, plus the launcher (item 10). Stage B: item 7 (the job runner `cli/process.cpp`)
is done and tested; item 8 (`mesh run`, `solve run`, `run`, the end-to-end test on the tracer wing) is not started. Item 9: the help text is done;
the usage section lives in this report (no `DEVELOPMENT.md` exists).

```
Scripts/build-core.sh --target test_cli  ->  100% tests passed out of 1 (6 cases)
Scripts/build-core.sh                    ->  100% tests passed out of 11
AERO_TEST_TMP_DIR=<internal disk> Build/core/Release/test_cli --test-case='*run_job*'
                                         ->  4 cases, 24 assertions passed
```

Through the launcher on the tiny run copied to the internal disk: `results forces` CL 0.389545 (SU2's own value),
`results streamlines --out` 1676 vertices and a VTK file, `results probe` Cp −0.089283; a T7 path is refused by the
launcher (exit 2) and, given to the staged CLI directly, gives "Operation not permitted" plus the D-012 line (exit 1).

| Item | State |
|---|---|
| 1 shape (`cli/`, namespace `aerotrace`, C API only, `run_cli`) | tested |
| 2 conventions (JSON on stdout, exit codes, usage errors, path check) | tested; the D-012 hint checked by hand only |
| 3 commands without files | tested |
| 4 case files | tested |
| 5 geometry and domain | tested |
| 6 prepared and finished runs (incl. the auto-mode reference copy) | tested |
| 7 running an engine (`cli/process.cpp`, `run_job`) | tested (4 cases, `/bin/sh` scripts); no command uses it yet |
| 8 pipelines | not started |
| 9 help text | tested; usage notes below (no `DEVELOPMENT.md` exists) |
| 10 launcher `Scripts/aerotrace.sh` | checked by hand (staging, tools, T7 refusal) |
| 11 tests [A] / [B] | [A] passing / [B]: the runner's 4 cases passing; end to end not started |

## Facts (checked 2026-11-17)

- An ad-hoc-signed program cannot load `libAeroCore.dylib` from the T7 (dyld `open()` errno 1); a staged copy of
  `bin/aerotrace` with `lib/libAeroCore.0.dylib` runs from the internal disk (41 MB with `SU2_CFD`). D-018.
- The core's messages for a T7 file carry no errno ("exists but cannot be opened for reading"), so the CLI opens every
  path argument itself first.
- `aero_solver_history_json` on a prepared run that never ran returns `"rows": 0`, not an error.
- On macOS a command word such as `results` can match a file in the working directory (paths ignore case): the
  launcher only treats words containing "/" as paths.
- A test binary started by hand puts its files in `Build/core/Release/test-tmp` on the T7 and fails with EPERM
  (D-012). `Scripts/build-core.sh` points `AERO_TEST_TMP_DIR` at the internal disk; do the same for single cases.

## Deviations

1. `results forces`, `solve status` and `solve forces` read `RUN/case.snapshot.json` when `--case` is missing (the
   specification after the advisor's review; the case the run was prepared with).
2. `geometry export` prints `{"path","bytes"}`; `bytes` is `null` if the size cannot be read.
3. A failed start (working directory, log, `execve`) is reported by the child through a close-on-exec pipe (step and
   errno), not as text the child writes: `strerror` is not async-signal-safe. The CLI appends the text to the log
   and fails with exit 3, so an engine's own exit code 127 stays an ordinary result.
4. `run_job` sends SIGKILL to the group after a second stop signal or 10 s after SIGTERM, and the engine's stdin
   is `/dev/null`. Neither is in the specification.

## Not checked

- The D-012 hint inside a test (EPERM cannot be produced on the internal disk); checked by hand.
- `--out` for `surface` and `isosurface` (only `slice` and `streamlines` were written and read back).
- `run_job` with a real engine (only `/bin/sh` scripts so far) and Ctrl-C typed in a terminal (the test raises
  SIGINT inside the process). `cli/process.cpp` has had no advisor or agent review yet.

## Usage

`aerotrace` (`Source/Core/cli`) prints one JSON document per command; `Scripts/aerotrace.sh help` lists the commands.
On this Mac it runs only through `Scripts/aerotrace.sh`, which copies the CLI, `libAeroCore.0.dylib` and `SU2_CFD`
to the internal disk and sets `AEROTRACE_TOOLS` (D-018). Its inputs and outputs must be on the internal disk too:

```bash
W="$TMPDIR/aerotrace-run" && mkdir -p "$W" && cp Validation/runs/gmsh-dev/wing.stl "$W/"
Scripts/aerotrace.sh case default > "$W/case.json"
Scripts/aerotrace.sh geometry validate "$W/wing.stl"
Scripts/aerotrace.sh mesh prepare "$W/wing.stl" --case "$W/case.json" --dir "$W/mesh"
```

Exit codes: 0 success, 1 failed, 2 usage error, 3 unusable, 4 not converged; 130 will mean stopped. Running Gmsh and
SU2 (`mesh run`, `solve run`, `run`) is CLI stage B item 8.

## Files

- `Source/Core/cli/`: `cli.hpp`, `internal.hpp`, `main.cpp`, `args.cpp`, `core.cpp`, `commands.cpp`, `process.cpp`
- `Source/Core/tests/cli/test_cli.cpp`, `test_process.cpp`; the `test_cli` block in `Source/Core/CMakeLists.txt`
- `Scripts/aerotrace.sh`

## For stage B

Item 7 is done (`83d97ef`): `run_job(job_from_json(spec), onTick)` in `cli/internal.hpp` returns
`JobResult{exitCode, signal, stopped, seconds}`; `onTick` runs about every 200 ms while the engine runs and once after
it ends; `kExitStopped` is 130; a start failure is `CliError` exit 3.

Next, item 8 (the specification's text is authoritative), built on `run_job`:
- `mesh run` (options as `mesh prepare`): `aero_meshing_prepare`, then `run_job` with an `onTick` that reads new
  complete lines of the log, feeds them to `aero_meshing_parse_output` and writes "mesh: <message> (<percent> %)" to
  stderr when the fraction changes; then `aero_meshing_report_json`; prints
  `{"job","exit","seconds","events":{"warnings","errors"},"report"}`; exit 3 on a non-zero exit, a signal, an
  "error" event or the verdict "unusable".
- `solve run` (options as `solve prepare`, including the auto-mode reference copy): `aero_solver_prepare`, then
  `run_job`; at most once a second the history from the last row seen and the status, written as
  "solve: iteration <n>, <state>, cl <x>, cd <y>"; prints `{"job","exit","seconds","status","forces","labels"}`;
  exit 3 or 4.
- `run FILE --case CASE --dir WORK`: validate, domain, mesh run in `WORK/mesh`, solve run in `WORK/run`, cross-check
  with `aero_results_integrate_forces_json`, D-014 labels; a failed or stopped step prints what there is with
  `stoppedAt` and exits with that step's code. A stopped job prints "aerotrace: stopped" and exits 130.
- Test end to end through the launcher on `Validation/runs/gmsh-dev/wing.stl` copied to the internal disk: exit 0
  or 4, mesh verdict acceptable or good, CL within 5 % of 0.2975 (V-2), cross-check within 1e-5.
