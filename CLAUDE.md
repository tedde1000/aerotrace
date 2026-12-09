# AEROTRACE — standing instructions for every Claude Code session

AEROTRACE is a local-first native macOS CFD application: import 3D geometry,
build an air domain, mesh it, run a real solver, visualise the real results.
This file is loaded automatically. It is the entry point for session recovery.

## Start of every session — do this before anything else

1. Read `PROJECT_STATE.md`, `NEXT_SESSION.md` and the newest entry in `SESSION_LOG.md`.
2. `git status` and `git log --oneline -15`. Work happens on `develop`;
   `main` is only fast-forwarded to verified milestones.
3. Run `Scripts/doctor.sh` (drive, free space, toolchain) and the tests named in
   `NEXT_SESSION.md`.
4. Check that the documents match the code. If they disagree, the code wins:
   fix the documents first.
5. Continue with the "Exact next task" in `NEXT_SESSION.md`. Do not ask the user
   to explain the project again.

## Effort level and advisor (the user's rule, 2026-12-01)

Before the task's first real work, set the session's effort by the **hardest** task in it. If the session's effort is
not that level, change it (in the desktop app with `mcp__ccd_session_mgmt__set_session_effort`; otherwise ask the user
to switch). Bugs found later cost more than usage now: when unsure, go one level up.

| Task type | Effort |
|---|---|
| Specifications, design decisions, DECISIONS.md entries | max |
| Physics and solver integration (SU2 config, forces, results conversion, runs) | max |
| Validation against references (P13, P14) | max |
| Debugging something unexplained | max |
| Code that runs processes or moves files (engine runner, cancel, job.json, runs into projects) | max |
| Reviews (advisor, review agent) | max |
| App model logic with tests; core C++ modules and C API glue | xhigh |
| SwiftUI views from a written spec; self-test checks; looking at the app; packaging | high |
| Scripts, housekeeping, docs checkpoints | medium |

Use max whenever a mistake would show wrong numbers as results or leave processes or files broken; lower effort only
where a mistake shows at once (build, test, screen).

**Advisor:** consult the advisor (the user's choice: Fable 5.2) before writing a specification or committing to an
approach, when stuck, and before calling a step done. If no advisor tool is available, ask the user to send
`/advisor fable` as a message of its own; a session cannot switch it on itself.

**Ultracode / review workflows (measured on Claude Pro, NEXT_SESSION section 0):** off by default; build steps are
written directly. Run a review workflow only for:
- a new specification (session 10: two reviewers found 21 real problems, about 40 % of a 5-hour window);
- code that runs processes, moves files or computes physics, at the end of its step (session 19: two Sonnet reviewers,
  about 13 %, found two test gaps and six defects);
- validation results (P13, P14) and the end of a milestone.
Conditions: commit first; at least 50 % of the 5-hour window left; at most two reviewers, read-only, time-boxed (about
25 tool calls, 6 findings each); check usage between phases. Four max-effort agents once took the window from 25 % to
100 % in 18 minutes and lost three reports.

## Hard rules

- **The workspace is the T7 copy (D-034, 2026-12-08; reverses D-029).** The user deleted the internal-disk copy.
  - **Where to work.** `/Volumes/Samsung T7 SSD/aerotrace` on `develop`: edit, build, test, mesh and simulate there.
  - **A session that runs in a git worktree** (`.claude/worktrees/NAME`) edits and commits there, then fast-forwards
    `develop` (`git -C "/Volumes/Samsung T7 SSD/aerotrace" merge --ff-only BRANCH`). A guard refuses edits in the main
    checkout from such a session. To build there (tested 2026-12-08):
    - link the main checkout's git-ignored `Libraries`, `Solvers`, `MeshingTools`, `Dependencies` and
      `Validation/runs` into the worktree with `ln -s` (`.git/info/exclude` already lists the links);
    - `export AEROTRACE_NOSPACE_ROOT="$HOME/T7/aerotrace/.claude/worktrees/NAME"` (the space-free path) before the
      scripts;
    - `Scripts/build-core.sh --tree NAME [--target test_MODULE]` builds and tests without installing.

    An install, or `Scripts/aerotrace.sh` run from the worktree, restages the shared CLI in the temp folder.
  - **After each commit on `develop`,** push it: `git push origin develop` (GitHub `tedde1000/aerotrace`, private; `main`
    when it moves). GitHub holds only what git tracks; `Validation/runs` and the other ignored data exist only on the
    T7. `Scripts/sync-t7.sh` is retired.
  - **The CLI, SU2 and test binaries run from the internal disk's temp folder** (DeepGuard, D-018, D-023):
    `Scripts/aerotrace.sh` and the build scripts stage them there, and the CLI's inputs and outputs must be there too.
    The user's rule (2026-12-09): build and keep everything on the T7; copy to the internal disk only what cannot run
    from the T7, and only while there is room ("internal disk free" in `Scripts/doctor.sh`). Clean it up afterwards.
  - **Nothing large outside the workspace.** Everything stays inside it: no `brew install` of big formulae, no default
    DerivedData, no default pip cache. Source `Scripts/env.sh` before build commands; it redirects caches.
  - **Free space.** The internal disk had 5.4 GB free on 2026-12-08; `Scripts/doctor.sh` shows it ("internal disk free").
  - **What waits for the user's DeepGuard rule** (NEXT_SESSION item 20): `xctest` is blocked on the T7, so the app's
    package tests cannot run here; `Scripts/build-app.sh --no-test` (app build and staged self-test) works.
- **Quote paths.** The T7 copy's path contains spaces.
- **No fabricated physics.** Every number and colour shown as a result must come
  from the solver output or from a documented calculation on it. Unconverged,
  under-resolved or inviscid results are labelled as such. Unsupported options
  are not shown in the UI.
- **Checkpoint continuously.** After every meaningful step: update
  `PROJECT_STATE.md`, append to `SESSION_LOG.md`, rewrite `NEXT_SESSION.md`,
  commit on `develop`, then `git push origin develop`. Never discard unfinished work to get a clean tree.
- **Decisions are recorded.** Do not reverse anything in
  `Documentation/DECISIONS.md` without adding a new entry explaining why.
- **Never touch the user's other data on the T7** (`3d models/`, photo libraries,
  etc.). Read-only access to sample geometry is fine; copy before modifying.
- Do not reinstall Xcode or the Command Line Tools. No administrator rights.

## Where things are

| What | Where |
|---|---|
| Current state, handover, log | `PROJECT_STATE.md`, `NEXT_SESSION.md`, `SESSION_LOG.md` |
| Architecture, decisions, roadmap | `Documentation/ARCHITECTURE.md`, `DECISIONS.md`, `ROADMAP.md` |
| Build and run instructions | `Documentation/DEVELOPMENT.md` |
| Physics, validation | `Documentation/CFD_METHODS.md`, `Documentation/VALIDATION.md` |
| Storage, portability, licences | `Documentation/STORAGE.md`, `PORTABILITY.md`, `THIRD_PARTY_LICENSES.md` |
| C++ core, CLI | `Source/Core` |
| macOS app (Xcode project) | `Source/App` |
| Scripts (env, bootstrap, build, doctor) | `Scripts/` |

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.
