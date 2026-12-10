# AEROTRACE — Prompt plan for the remaining work

_Written 2026-11-18 00:55 CET (session 14), at the user's request: every remaining step as one prompt, placed against
Claude Pro's 5-hour and weekly windows. Update it when a step is done or the plan changes; the session that does a
step ticks it here._

## 1. How to use it

- **One step = one prompt = one fresh session.** A session starts at about 175k tokens of context before any work;
  one slice fills most of the rest (sessions 13 and 14 ended at 75-80 % context). Start a new session for every step:
  the repository's documents carry the context, so nothing needs explaining again.
- **Paste the step's prompt, then the standing rules (section 2).** If you want Fable as the advisor, send
  `/advisor fable` as a message of its own first.
- **When to send:** at most two Claude steps per 5-hour window (one step costs 20-35 % of a window), and only when
  the window shows at least 40 % left. The weekly window resets **Monday 2026-11-23 20:00 CET**; it stood at 65 % after
  session 14 and a step costs 3-5 % of it, so about five more steps fit this week with a margin.
- **Your steps (marked YOU)** need no Claude prompt, or only a short message with what you found or decided. Steps that
  need something from you say so under "Needs".

Measured costs (5-hour window): M4 slice 1 31 %; M4 slice 2 about 20 %; results stage A 20 % plus 10 % for a review;
a two-agent review workflow about 40 % (too dear for routine work).

## 2. Standing rules (paste after every prompt)

> Rules: do CLAUDE.md's start steps first. DECISIONS.md is binding. F-Secure DeepGuard blocks programs it does not
> know; the app has a DeepGuard rule for its staged copy and the T7 workspace only, so start it only with
> Scripts/run-app.sh. Never change DeepGuard yourself. Show only what the core returns; no menu items or buttons for
> features that do not work yet. T7 first; never touch my other data on the T7 (3d models/, photo libraries; sample
> models may be read and copied before use). Never edit Source/Core/tests/data/results/wing-draft/. Do not act on open
> items of NEXT_SESSION.md section 4 unless this prompt decides them. Specification first in Documentation/reports/,
> advisor review, then code; logic in AeroTraceKit with tests; write the code yourself; no Workflow; at most one
> read-only review agent at the end if usage allows. Run graphify update . after code changes. Checkpoint
> continuously (PROJECT_STATE.md, SESSION_LOG.md, NEXT_SESSION.md, this plan) and commit on develop, every commit
> ending with "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>". Do not push. Check usage at the start and
> between steps; stop and hand over below about 15 % of the 5-hour window left. Finish with a short report I can read
> on my phone, including what to look at in the app.

## 3. The steps

| Step | Who | What | Cost (5-h / weekly) | When |
|---|---|---|---|---|
| P1 | YOU | Look at the app; answer the open decisions | none | before P2 |
| P2 ✅ | Claude | M4 close-out: rotation and translation, items 13 and 14; item 11 decided (D-025, code in P5). Done 2026-11-18 (session 15, about 14 % / 2 %) | 20-30 % / 3-4 % | Wed 18 Nov |
| P3 ✅ | Claude | M5 specification and the engine probe (can the app start Gmsh and SU2?). Done 2026-11-18 (session 16, about 25 % / 4 %): **yes**, `app-simulation.md`, D-026 | 25-35 % / 4 % | Wed 18-Thu 19 |
| P4 — | YOU | **Not needed** (P3: the app runs both engines without new rules) | none | — |
| P5 ✅ | Claude | M5 slice 1: domain editor with live preview in the 3D view. Done 2026-11-18 (session 17, about 25 % / 3 %; D-025's core code included; `app-domain.md`) | 25-35 % / 4 % | Thu 19 |
| P6 ✅ | Claude | M5 slice 2: mesh presets, estimate, Gmsh run from the app, report, preview. Done in sessions 18-20 (`app-meshing.md`, D-027; (a)-(c) session 18, (d1) session 19, (d2)-(f) session 20; self-test meshes the draft wing with real Gmsh); the user's look at the Mesh group is NEXT_SESSION item 17 | 30-40 % / 4-5 % (took about 85 % of a 5-hour window and 11 % weekly over sessions 18-20) | Thu 19-Fri 20 |
| P7 ✅ | Claude | M5 slice 3: flow, fluid and solver panels. Done 2026-12-02 (session 22, `app-flow-solver.md`, about 28 % / 5 % over two windows) | 20-30 % / 3-4 % | Fri 20-Sat 21 |
| — | — | **Weekly window near 85-90 %: stop until Mon 23 Nov 20:00 CET** | | |
| P8 ✅ | Claude | M5 slice 4: run, monitor (residuals, coefficients, log), cancel. Done 2026-12-02 (session 22, `app-solving.md`, about 53 % / 7 %; a real SU2 run in the self-test) | 30-40 % / 4-5 % | Mon 23 evening |
| P9 ✅ | Claude | M6 specification and slice 1: open results, surface colouring, colour maps, legend. Done 2026-12-02 (session 23, `app-results.md`, about 37 % / 5 %; headless, not drawn on screen yet) | 30-35 % / 4 % | Tue 24 |
| P10 ✅ | Claude | M6 slice 2: slices, streamlines, point probe. Done 2026-12-02 (session 23, in P9's conversation at the user's request, `app-results.md` section 12; about 20 % / 2 % over two windows; headless, not drawn on screen yet) | 25-35 % / 4 % | Wed 25 |
| P11 ✅ | Claude | M6 slice 3: forces with pressure/viscous split, convergence plots, reopen results. Done 2026-12-02 (session 23's fork, `app-results.md` section 13; headless, not drawn on screen; package tests blocked by DeepGuard after a crash, NEXT_SESSION item 20) | 25-30 % / 4 % | Wed 25-Thu 26 |
| P12 | YOU | The whole workflow on the wing: import, domain, mesh, run, results | none | after P11 |
| P13 ✅ | Claude | M7 validation 1: NACA 0012 2-D RANS-SA against NASA TMR. Done 2026-12-08 (session 23 and its side session): V-7 in `Documentation/VALIDATION.md`, specification `Documentation/reports/validation-naca0012.md`, decisions D-030 and D-031; the user's open decisions in NEXT_SESSION item 0 | 30-40 % + compute | Thu 26-Fri 27 |
| P14 | Claude | M7 validation 2: flat plate vs Blasius, wing mesh and far-field studies, VALIDATION.md | 30-40 % + compute | Fri 27-Sat 28 |
| P15 | Claude + YOU | M8 packaging: engines and core in the .app, licences, DMG, signing path | 25-35 % / 4 % | Sat 28-Sun 29 |
| P16 | Claude | Housekeeping, whenever a window has 25 % to spare. Written 2026-12-10 in a cloud session (`Documentation/reports/housekeeping-p16.md`): items 3, 4 and 6 changed and checked on Linux; their three checks on the Mac and the user's answers on items 7-9 are open | 15-25 % / 3 % | any time |

The dates are a proposal; the order matters more. P5-P8 depend on P3's engine answer; P9-P11 need a run from P8;
P13-P14 need P8 (they use the app or the CLI with the same engines). P16 can go anywhere.

## 4. Your steps

**P1 — look at the app (about 20 minutes at the Mac). Still open after P2 (session 15):** add the new Rotation and
Translation rows of the Geometry section to the list. Run `Scripts/run-app.sh`. Follow `NEXT_SESSION.md` section
4, item 17. First: does the model appear in the 3D view without touching anything, and after resizing the window?
Then Home, Projects, New Project, Settings (M3); File ▸ Import Geometry… with
`Validation/runs/gmsh-dev/wing.stl` and `wing_leaky.stl` (M4 slice 1); the 3D view: orbit, pan, zoom, Fit, the four
views, Wireframe, Defect edges, click to read a point (M4 slice 2). Note what is wrong or unclear. One question: the
Side view looks from starboard (+Y), so the flow runs right to left; most CFD pictures look from port, flow left to
right. Keep it or switch?
Also decide, if you can (each is explained in `NEXT_SESSION.md` section 4):
- item 11, reference values in "auto" mode: (a) the core compares and fails on a mismatch, (b) hosts switch to manual
  and the core refuses auto, or (c) document and leave it. P5 needs this answer.
- item 13 (a VTK message on stderr for junk files) and item 14 (Gmsh's log name): fix or leave. Both are small.
- optional: a DeepGuard rule for graphify's Python
  (`~/.local/share/uv/tools/graphifyy/bin/python3`) on the workspace, like the app's; then sessions can use the graph.

**P4 — not needed (P3, 2026-11-18: the app runs both engines without new rules; D-026).** Was: DeepGuard rules for the engines, only if P3's probe shows that the app cannot start Gmsh or SU2 the way the
CLI's launcher does (staged on the internal disk, D-018). P3's report will name the exact programs and folders.

**P12 — the whole workflow once**, after P11: import the wing, set its case, look at the domain, mesh with Draft, run,
open the results. Note what is slow, wrong or missing; that list starts M7 and the polish.

**P15's question for you:** a signed and notarised DMG needs the paid Apple Developer Program; without it the app
stays for this Mac (and keeps needing its DeepGuard rule). Decide before P15.

## 5. The prompts

**P2**
> AEROTRACE, PROMPT_PLAN step P2: M4 close-out. My findings from looking at the app: <list, or "none">. Decisions:
> item 11 <a / b / c / later>; item 13 <fix / leave>; item 14 <fix / leave>. Fix the findings, add editing of the
> case's rotation and translation in the Geometry section (core keys rotationDeg and translation, validated by the
> core; the view refits), apply the decided items, and mark M4 done in ROADMAP.md if nothing is left.

**P3**
> AEROTRACE, PROMPT_PLAN step P3: M5 specification and engine probe. Write Documentation/reports/app-simulation.md for
> M5 (domain editor with live preview, mesh presets, estimate and run, flow/fluid/solver panels, run, monitor and
> cancel; as slices P5-P8 of PROMPT_PLAN.md) and have the advisor review it. First probe from the staged app whether it
> can start Gmsh and SU2 the way Scripts/aerotrace.sh does and bring the results into a project on the T7. If it
> cannot, stop and tell me exactly which DeepGuard rules would be needed.

**P5**
> AEROTRACE, PROMPT_PLAN step P5: M5 slice 1, the domain editor with live preview (app-simulation.md). Item 11 is
> decided as (a), D-025: implement it in the core first (design in m4-closeout.md section 3).

**P6**
> AEROTRACE, PROMPT_PLAN step P6: M5 slice 2, meshing from the app (presets, estimate, Gmsh run with cancel, report,
> quality, kept meshes per D-022, mesh preview), per app-simulation.md.

**P6, continued** (after session 18; steps (a)-(c) are done)
> AEROTRACE, PROMPT_PLAN step P6 continued: steps (d)-(f) of Documentation/reports/app-meshing.md (section 7; the
> exact next task is in NEXT_SESSION.md section 7). No engine probe rerun. The P6 decisions stand (mesh-inputs.json
> beside every kept mesh.su2; D-027 done; no ⌘M; one engine job at a time; keep kit-test.log and the alert text if a
> package test fails at newProject; the self-test meshes the draft wing with real Gmsh: the user's yes, 2026-11-30).

**P7**
> AEROTRACE, PROMPT_PLAN step P7: M5 slice 3, the flow, fluid and solver panels (basic and advanced), per
> app-simulation.md.

**P8**
> AEROTRACE, PROMPT_PLAN step P8: M5 slice 4, run, monitor and cancel a simulation from the app (residual and
> coefficient plots, log, unconverged runs labelled), per app-simulation.md. End with a real run of the wing.

**P9**
> AEROTRACE, PROMPT_PLAN step P9: M6 specification (Documentation/reports/app-results.md, advisor review) and slice 1:
> open a run's results and colour the surface by any field, with colour maps, legend and range.

**P10**
> AEROTRACE, PROMPT_PLAN step P10: M6 slice 2, slices, streamlines and the point probe in the 3D view, per
> app-results.md.

**P11**
> AEROTRACE, PROMPT_PLAN step P11: M6 slice 3, forces and coefficients with the pressure/viscous split, convergence
> plots, and reopening saved results without rerunning, per app-results.md.

**P13**
> AEROTRACE, PROMPT_PLAN step P13: M7 validation 1, NACA 0012 2-D RANS-SA against the NASA Turbulence Modeling
> Resource (CL, CD, Cp) with honest error figures in VALIDATION.md. Run long solver jobs in the background.

**P14**
> AEROTRACE, PROMPT_PLAN step P14: M7 validation 2, laminar flat plate against Blasius, mesh-independence and
> far-field-distance studies for the 3-D wing; complete VALIDATION.md.

**P15**
> AEROTRACE, PROMPT_PLAN step P15: M8 packaging. Engines and core embedded in the .app, relocatable, licence texts
> shipped, a DMG; document the signing and notarisation path. Apple Developer Program: <yes / no>.

**P16**
> AEROTRACE, PROMPT_PLAN step P16: housekeeping from NEXT_SESSION.md section 4: items 3 (build-su2.sh), 4
> (Scripts/gmsh-run.py), 6 (duplicate-library linker warning); list what items 7-9 need from me.

## 6. Risks that can change the plan

- **Engines under DeepGuard (P3, resolved).** The probe showed the app can stage SU2 and run Gmsh as the launcher
  does (D-026); P4 is not needed. If an F-Secure update stops trusting Apple's Python, Gmsh falls back to the temp folder.
- **Compute time (P13-P14).** SU2 runs serially; RANS on the 2-D airfoil and the mesh studies may take tens of
  minutes each. Those sessions start the runs early, in the background, and may need a second session.
- **Internal disk (about 12 GB free).** Staged engines and runs live in the temp folder; results are moved to the
  project on the T7 at once.
- **Usage.** If a step runs over, the session hands over at 15 % left and the next prompt is "continue P<n>".
