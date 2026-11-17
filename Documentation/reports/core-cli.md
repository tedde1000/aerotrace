# The `aerotrace` command-line tool — report (stage A)

_Session 11, third part, 2026-11-17. Specification: `CLI` + `PRE` in `Scripts/workflows/core-modules.workflow.js`
(reviewed by the advisor before coding). Implemented directly by the lead session; no workflow._

## Status

Stage A is done: items 1–6 and the [A] tests, plus the launcher (item 10). Stage B (items 7 and 8: running Gmsh and
SU2, `mesh run`, `solve run`, `run`, the end-to-end test on the tracer wing) is not started. Item 9 (help text) is
done; its `DEVELOPMENT.md` section is written.

```
Scripts/build-core.sh --target test_cli  ->  100% tests passed out of 1 (6 cases)
Scripts/build-core.sh                    ->  100% tests passed out of 11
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
| 7 running an engine | not started |
| 8 pipelines | not started |
| 9 help text, `DEVELOPMENT.md` | written |
| 10 launcher `Scripts/aerotrace.sh` | checked by hand (staging, tools, T7 refusal) |
| 11 tests [A] / [B] | [A] passing / [B] not started |

## Facts (checked 2026-11-17)

- An ad-hoc-signed program cannot load `libAeroCore.dylib` from the T7 (dyld `open()` errno 1); a staged copy of
  `bin/aerotrace` with `lib/libAeroCore.0.dylib` runs from the internal disk (41 MB with `SU2_CFD`). D-018.
- The core's messages for a T7 file carry no errno ("exists but cannot be opened for reading"), so the CLI opens every
  path argument itself first.
- `aero_solver_history_json` on a prepared run that never ran returns `"rows": 0`, not an error.
- On macOS a command word such as `results` can match a file in the working directory (paths ignore case): the
  launcher only treats words containing "/" as paths.

## Deviations

1. `results forces`, `solve status` and `solve forces` read `RUN/case.snapshot.json` when `--case` is missing (the
   specification after the advisor's review; the case the run was prepared with).
2. `geometry export` prints `{"path","bytes"}`; `bytes` is `null` if the size cannot be read.

## Not checked

- The D-012 hint inside a test (EPERM cannot be produced on the internal disk); checked by hand.
- `--out` for `surface` and `isosurface` (only `slice` and `streamlines` were written and read back).

## Files

- `Source/Core/cli/`: `cli.hpp`, `internal.hpp`, `main.cpp`, `args.cpp`, `core.cpp`, `commands.cpp`
- `Source/Core/tests/cli/test_cli.cpp`; the `test_cli` block in `Source/Core/CMakeLists.txt`
- `Scripts/aerotrace.sh`

## For stage B

Items 7 and 8 of the specification: `cli/process.cpp` (POSIX fork/exec with async-signal-safe child code, log
capture, 200 ms polling, SIGINT/SIGTERM forwarding), then `mesh run`, `solve run` and `run` with D-014 labels and
`stoppedAt`. Test the runner with `/bin/sh` scripts, then end to end through the launcher on the tracer wing copied to
the internal disk (CL within 5 % of 0.2975, cross-check within 1e-5).
