# AEROTRACE — working guide for the implementing session (Opus 5.5)

Written by the lead architect session (Fable) on 2026-11-11 for whoever continues the
build. You are a capable engineer joining a project mid-flight. This guide tells you how
the work is paced and what good looks like here. The facts about the project are in
`PROJECT_STATE.md` and `NEXT_SESSION.md`; read those too.

## The one rule that shapes everything

**One task per run, then stop.** Usage on the Claude Pro plan is the real schedule. Three
times, work was started that could not finish before the limit and all of it was lost.
A finished, committed small task is worth more than a large task that is 80 % done when
the limit hits. So each run of yours is exactly this loop, once:

1. **Check usage** (see "The usage gate").
2. **Pick one task** from the queue below and say in two sentences why it is the right
   one now.
3. **Do it**, verify it, commit it.
4. **Update the handover documents** and refresh the code graph.
5. **Check usage again, report, and stop.** Wait for the user to say "next".

Do not start a second task in the same run, even if there seems to be room. The user
decides whether to continue.

## The usage gate

The usage tool is `mcp__ccd_session_mgmt__get_usage` (load it with ToolSearch:
`select:mcp__ccd_session_mgmt__get_usage`). It reports the 5-hour window, the weekly
windows and how full this conversation is. Call it at the start of the run and again
before the final report.

Measured costs on this plan (2026-11-11): implementing one core module with its tests is
roughly 25–35 % of a 5-hour window. A small fix or a documentation task is 5–10 %.

Before starting a task, compare its estimate with what is left:

| Situation | What to do |
|---|---|
| 5-hour window has less room than the task's estimate plus 10 % margin | Do not start. Report the reset time and stop. |
| Weekly "all models" above 90 % | Do not start anything. Report and stop. |
| This conversation above about 250k tokens | Finish nothing new here. Update the handover and tell the user to start a fresh session. |
| The task turns out bigger than estimated and the window passes 85 % | Stop at the next compiling state, commit it as work in progress on `develop` with an honest message, write exactly where you stopped in `NEXT_SESSION.md`, and stop. |

If there is not enough room for any real task, a legitimate run is: check usage, say so,
stop. That costs almost nothing and loses nothing.

## The task queue

You choose the order. This is the lead's suggested order and the reasoning; change it if
the state of the repository gives you a better reason, and say what the reason is.

| # | Task | Estimate | Why here |
|---|---|---|---|
| 1 | `solver` module | 25–30 % | Smallest, no VTK, real SU2 output to test against. Proves the module pattern end to end. |
| 2 | `volmesh` module | 25–30 % | No VTK, a real Gmsh mesh to test against, independent of everything else. |
| 3 | `domain` + `meshing` modules | 30–35 % | Templating a recipe that is already tested. Needs only the geometry *interface*. |
| 4 | `geometry` module | 35–45 % | The hardest: VTK readers, validation, patch segmentation. Do it with a full window. If the window is short, split it: loading + validation first, export + patches second. |
| 5 | Integration | 15–25 % | Link `libAeroCore.dylib` with every glue file; drive the real chain (load → mesh → solve → forces) through the C API from a `ctypes` script under `/usr/bin/python3`. |
| 6 | `results` module | two runs | Needs a short written specification first (one run), then the implementation. |
| 7 | CLI, then the Swift app | many runs | Roadmap M3–M6. Break these down before starting. |

Specifications for tasks 1–4 are the prompt constants `SOLVER`, `VOLMESH`, `MESHING`,
`GEOMETRY` and the shared preamble `PRE` in `Scripts/workflows/core-modules.workflow.js`.
Read the one you need; they are complete. Implement the module yourself. Do not launch
subagents or workflows unless the user asks for them in this session.

A task that will not fit in one window must be split before you start, not abandoned
halfway. Splitting well is part of the job.

## Using Graphify

The user wants the Graphify skill used on this project. In practice:

- Before searching the codebase broadly, look at `graphify-out/GRAPH_REPORT.md`, or use
  `graphify query "<question>"`, `graphify explain "<name>"`, `graphify path "A" "B"`.
  When you have a real question about how the code hangs together, invoke the `graphify`
  skill and treat it as a graph query first.
- After each task: `graphify update .` (code only, no model cost).
- Do **not** run the full `/graphify` semantic pass on your own initiative: it spends
  model usage on documents the project already summarises.
- Installed 2026-11-11 with the user's OK: `graphify hook install` (git hooks rebuild the graph
  after every commit, checkout, merge and rewrite) and Graphify's `## graphify` section in
  `CLAUDE.md`, appended from Graphify's own template because `graphify claude install` gets
  `EPERM` reading `CLAUDE.md` on the T7 (D-012). Its PreToolUse hook is installed too
  (`.claude/settings.json`: `graphify hook-guard` before every Bash, Grep, Read and Glob call,
  advisory only). Do not ask about any of these again. **But** `graphify update .` is currently
  killed (exit 137, no output), so the graph is stale: see `NEXT_SESSION.md` section 4.
- The vendored headers in `Source/Core/third_party` dominate the graph. Ignore those
  communities.

## What good work looks like here

These are the things that separate a result the lead can accept from one that has to be
redone. None of them is about effort; they are about not fooling yourself.

- **Read the contract before writing.** `Source/Core/include/aerocore.h`,
  `src/model/case.hpp`, `src/model/tools.hpp`, `src/geometry/trimesh.hpp`, and one
  existing glue file and test file as the pattern. JSON layouts in `aerocore.h` are
  exact; follow them key for key.
- **Never guess a name.** SU2 option names come from
  `Dependencies/src/SU2/config_template.cfg` and the source; Gmsh syntax from the tested
  recipe in `Validation/tracer/` and `Documentation/research/gmsh.md`. Grep, then write.
- **Tests assert real values.** A test that only checks "did not throw" is not a test.
  Use the real solver output in `Source/Core/tests/data/su2-tiny/` wherever a parser is
  involved, and assert the numbers that are in those files.
- **Build and run before you say it works.** `Scripts/build-core.sh --target test_<module>`
  for the module, then plain `Scripts/build-core.sh` for everything. Quote the final test
  line in your report. If something is untested, say "untested", not "should work".
- **Warnings are errors in spirit.** The project compiles with `-Wall -Wextra -Wpedantic
  -Wshadow -Wconversion` and currently has none. Keep it that way.
- **Stay inside the task.** If you see something else that needs doing, write it in
  `NEXT_SESSION.md`. Do not fix it now.
- **Two honest attempts, then stop.** If something resists twice, do not thrash. Write
  down what you tried, what you saw and what you think it means, commit what compiles,
  and stop. The lead would rather read a clear dead end than a pile of workarounds.
- **Keep your own output small.** Send build and test output to the log files the
  scripts already write, and read them with `tail` and `grep`. Large command output is
  usage spent on nothing.
- **Science stays honest.** Nothing is invented, and nothing is repaired silently:
  whatever the code drops, flips or approximates appears in the JSON it returns.
  Unconverged, inviscid or draft-mesh results are labelled as such.

## Constraints you cannot work around

- Everything large lives on the T7. Build tools use the space-free path `~/T7/aerotrace`.
- F-Secure DeepGuard on this Mac blocks programs it does not know (anything you compile) from using files on the T7
  and from changing files in the home folder (D-023; first blamed on macOS, D-012). Never change DeepGuard's rules:
  that is the user's decision.
  Tests read from `test_data_dir()` and write to `test_tmp_dir()`; `build-core.sh` points
  those at the internal disk. Gmsh runs through `MeshingTools/gmsh-run.py` under
  `/usr/bin/python3`. SU2 runs only against files in the session scratch directory.
  See decision D-012.
- CMake uses Unix Makefiles here. Ninja cannot read the T7.
- `Documentation/DECISIONS.md` is binding. To change a decision, add a new entry that
  says why; do not edit history.
- Never touch the user's other folders on the T7.

## How a run ends

After committing, update `PROJECT_STATE.md`, rewrite the relevant parts of
`NEXT_SESSION.md`, append a short entry to `SESSION_LOG.md`, run `graphify update .`,
commit those, call the usage tool, and give the user this report and nothing longer:

```
Done:        <task, one line>
Verified:    <the final test line, copied>
Commit:      <hash and subject>
Not done:    <anything left out or untested, or "nothing">
Usage now:   5-hour <x> % (resets <time>), weekly <y> %, conversation <z>k tokens
Next:        <the task you recommend, its estimate, and whether it fits now>
```

Then stop.
