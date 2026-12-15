#!/usr/bin/python3 -I
"""Tests p14_wing.py's meshing and solving commands end to end against a fake CLI (no Gmsh, no SU2): the plan run
with three workers, the evidence layout and its SHA-256 records, the working folders' cleanup, a mesh Gmsh fails to
make, 4.1's rerun with the cap doubled, a run SU2 stops early, a `none` run that misses its target, section 10's
one-row lag (the core agrees since D-036) and a last row that rose too far after SU2's test (the core still differs),
resuming,
the STOP file, the free-space guard, the lock, and evidence that is never overwritten. The fake CLI answers `case
default`, `mesh run`, `solve run` and `solve status` as the core does (the JSON the real CLI prints, its exit codes
0/3/4/130, the mesher's own mesh-inputs.json, the core's residual rule of D-015 and D-036 but not its CL/CD test), with
the core's own SU2 test files (Source/Core/tests/data/su2-tiny) as the flow files.

Added after the advisor's review of PR 2 (2026-12-14):
- Gmsh's thread count through the repo's own Scripts/env.sh and Scripts/aerotrace.sh (a stub binary prints what
  aerotrace.sh would hand the CLI; `sysctl` says 10 cores): 8 as the tool called them before, 4 now;
- a mesh whose own record says 8 threads is not a result;
- every CLI exit outside the engine's verdicts (130 stopped, 1, 2, 126, 127, no JSON, an engine killed from outside)
  writes no mesh.json and no run.json, sets the working folder aside and halts; an engine's own crash is a result;
- a default-limiter run that reaches its cap pauses the batch before its rerun;
- Ctrl-C on a foreground `all` (the CLIs get the terminal's SIGINT too, or only the tool does, twice): nothing new
  starts, nothing in flight is recorded or killed, no worker is left, and a later `all` finishes the work.

Added after the audit of section 10 items 14-16 (2026-12-15):
- a SIGTERM that reaches SU2 from outside the CLI, which SU2 catches, saving its files and exiting 0 (SU2 8.6.0's
  lines, and 8.1-8.5's, which print "All convergence criteria satisfied." after any SIGTERM): not a result;
- `solve status` that exits 1, or exits 0 without the core's JSON or without its "state": not a result;
- one staged core: the first step records it in binaries.json; a mesh or run finds another staged core: not started
  (no working folder, no mesh copy); the core restaged while a mesh or run ran: not a result; evidence made before
  binaries.json on another core: refused; every record's binaries in the report;
- a history row that does not parse: after SU2's own crash, recorded with the history's error; after SU2's normal
  end, not a result;
- `run H2-inv` on fresh evidence stops at its cap before the rerun, and `run H2-inv` again makes it;
- the first attempt's residual floor in run.json; the report names why the literal test differs (D3: the rise);
- an AEROTRACE_CLI_STAGE in the shell is refused;
- the core's mesh verdict: a wall volume 2-10 % off (D-037's "poor", CLI exit 0) counts as a failed mesh, a mesh poor
  for its cells is used, and the report names both.

  /usr/bin/python3 -I Validation/tools/test_p14_wing.py SCRATCH_DIR

SCRATCH_DIR must be empty; on the Mac, one on the internal disk ("$(mktemp -d)"). Exit 0 when every check passes.
"""
import importlib.util, json, os, re, shutil, signal, stat, subprocess, sys, threading, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

FAKE_CLI = r'''#!@@PYTHON@@ -I
import json, math, os, shutil, signal, sys, time
from pathlib import Path
TINY = Path("@@TINY@@")
args = sys.argv[1:]

def opt(k):
    return args[args.index(k) + 1]

DEFAULT = {"schema": 1, "name": "Untitled",
           "flow": {"speed": 30.0, "alphaDeg": 0.0, "betaDeg": 0.0},
           "fluid": {"mode": "standardAtmosphere"}, "reference": {"mode": "auto"},
           "domain": {"kind": "freeAir", "upstream": 5.0, "downstream": 10.0, "lateral": 5.0, "vertical": 5.0},
           "mesh": {"preset": "draft", "surfaceSize": 0.04, "minSize": 0.01, "farSize": 3.0, "growthRate": 1.3,
                    "curvatureElements": 12, "wake": {"enabled": True, "length": 8.0, "size": 0.2}},
           "solver": {"physics": "inviscid", "iterations": 1000,
                      "convergence": {"residualReduction": 4.0, "coefficientTolerance": 1e-5, "coefficientWindow": 100},
                      "numerics": {"limiter": "venkatakrishnan"}}}
PRESETS = {"draft": (0.04, 0.01, 3.0, 1.30, 12, 0.2), "balanced": (0.02, 0.005, 2.5, 1.22, 20, 0.10),
           "high": (0.01, 0.0025, 2.0, 1.15, 32, 0.06)}

if args[:2] == ["case", "default"]:
    print(json.dumps(DEFAULT))
    sys.exit(0)

def resolved(case):
    m = case["mesh"]
    if m["preset"] != "custom":   # resolve_presets: a preset fixes the sizes
        s = PRESETS[m["preset"]]
        m.update({"surfaceSize": s[0], "minSize": s[1], "farSize": s[2], "growthRate": s[3], "curvatureElements": s[4]})
        m["wake"]["size"] = s[5]
    return case

# What the test asks of this call (environment): FAKE_LOG (one line per engine step started), FAKE_PIDS (a file named by
# this process's pid while it runs), FAKE_SLOW (seconds a step takes; SIGINT ends it as the real CLI does: the JSON with
# "stopped", exit 130), FAKE_FAULT ("mesh:D1:what", "solve:D1-inv:what" or "status:D1-inv:what"), FAKE_THREADS (Gmsh's
# thread count; aerotrace.sh hands the CLI AEROTRACE_JOBS, else 4), FAKE_STAGE (the staged binaries' folder, which the
# "restage" fault changes while the step runs, as aerotrace.sh does when another build was installed meanwhile).
THREADS = int(os.environ.get("FAKE_THREADS") or os.environ.get("AEROTRACE_JOBS") or 4)
PIDFILE = None

def job_json(tool, argv, exit_code, sig=None, stopped=False, **extra):
    doc = {"job": {"tool": tool, "args": argv}, "exit": None if sig else exit_code, "signal": sig, "seconds": 0.1}
    if stopped:
        doc["stopped"] = True
    doc.update(extra)
    return json.dumps(doc)

def end(code):
    if PIDFILE is not None and PIDFILE.exists():
        PIDFILE.unlink()
    sys.stdout.flush()
    os._exit(code)

def begin(kind, step, tool):
    global PIDFILE
    if os.environ.get("FAKE_LOG"):
        with open(os.environ["FAKE_LOG"], "a") as f:
            f.write(f"{kind} {step}\n")
    if os.environ.get("FAKE_PIDS"):
        Path(os.environ["FAKE_PIDS"]).mkdir(parents=True, exist_ok=True)
        PIDFILE = Path(os.environ["FAKE_PIDS"]) / str(os.getpid())
        PIDFILE.write_text(kind + " " + step)
    slow = float(os.environ.get("FAKE_SLOW") or 0)
    if slow:
        def stop(signum, frame):
            extra = ({"events": {"warnings": [], "errors": []}, "report": None} if kind == "mesh"
                     else {"status": None, "forces": None, "labels": {}})
            print(job_json(tool, [], None, sig=15, stopped=True, **extra))
            sys.stderr.write("aerotrace: stopped\n")
            end(130)
        signal.signal(signal.SIGINT, stop)
        stop_at = time.time() + slow
        while time.time() < stop_at:
            time.sleep(0.02)

def fault(kind, step):
    f = os.environ.get("FAKE_FAULT", "").split(":")
    return f[2] if len(f) == 3 and f[0] == kind and f[1] == step else None

def common_faults(what, tool):
    """What the real CLI does when it is stopped, fails, or its engine is killed from outside."""
    if what == "exit130":
        print(job_json(tool, [], None, sig=15, stopped=True))
        end(130)
    if what == "exit1":
        sys.stderr.write("aerotrace: fake CLI failure\n")
        end(1)
    if what == "exit127":
        end(127)
    if what == "nojson3":
        end(3)
    if what == "kill9":
        print(job_json(tool, [], None, sig=9))
        end(3)

def restage(what):
    if what == "restage":
        (Path(os.environ["FAKE_STAGE"]) / "su2" / "SU2_CFD").write_text("another SU2_CFD, staged while this step ran\n")

def mesh_inputs(case):
    """mesh-inputs.json as aero_meshing_prepare writes it (mesh_job.cpp, mesh_plan.cpp, domain.cpp), for the wing."""
    m, dom = case["mesh"], case["domain"]
    L, D = 1.0, 4.0
    lo, hi = [0.0, -2.0, -0.06], [1.0, 2.0, 0.06]
    box_lo = [lo[0] - dom["upstream"] * D, lo[1] - dom["lateral"] * D, lo[2] - dom["vertical"] * D]
    box_hi = [hi[0] + dom["downstream"] * D, hi[1] + dom["lateral"] * D, hi[2] + dom["vertical"] * D]
    wall, far = m["surfaceSize"] * L, m["farSize"] * L
    dmin = wall * 2.0 / 3.0
    dmax = dmin + (far - wall) / (m["growthRate"] - 1.0)
    return {"meshFrame": "model", "case": case, "surface": {"enclosedVolume": 0.1},
            "domain": {"body": {"min": lo, "max": hi, "size": [1.0, 4.0, 0.12], "largestExtent": D},
                       "box": {"min": box_lo, "max": box_hi}, "reference": {"length": L, "area": 4.0}},
            "plan": {"referenceLength": L, "wallSize": wall, "farSize": far, "growthRate": m["growthRate"],
                     "distMin": dmin, "distMax": dmax, "box": {"min": box_lo, "max": box_hi},
                     "wake": {"enabled": True, "min": [0, 0, 0], "max": [1, 1, 1], "size": m["wake"]["size"] * L,
                              "thickness": 1.5 * L},
                     "threads": THREADS, "optimize": True, "remeshSurface": False, "featureAngleDeg": 40.0},
            "previousOutputsRemoved": []}

if args[:2] == ["mesh", "run"]:
    case = resolved(json.loads(Path(opt("--case")).read_text()))
    d = Path(opt("--dir"))
    if not Path(args[2]).exists():
        sys.stderr.write("aerotrace: mesh run: no geometry\n")
        sys.exit(1)
    name = case["name"].split(":")[0].replace("P14 wing ", "")
    begin("mesh", name, "gmsh")
    what = fault("mesh", name)
    common_faults(what, "gmsh")
    restage(what)
    d.mkdir(parents=True)
    (d / "mesh-inputs.json").write_text(json.dumps(mesh_inputs(case)) + "\n")
    (d / "domain.geo").write_text(f"General.AbortOnError = 3;\nGeneral.NumThreads = {THREADS};\n")
    for n in ("gmsh.log", "gmsh-output.log"):
        (d / n).write_text("fake\n")
    argv = ["domain.geo", "-nt", str(THREADS), "-log", "gmsh.log", "-"]
    if name == "f0125-3" or what == "segv":
        sys.stderr.write("mesh: error: Gmsh failed (fake)\n")
        if what == "segv":     # Gmsh's own crash: the engine's verdict
            print(job_json("gmsh", argv, None, sig=11, events={"warnings": [], "errors": []}, report=None))
        else:
            print(job_json("gmsh", argv, 1, events={"warnings": [], "errors": ["Gmsh failed (fake)"]}, report=None))
        end(3)
    cells = int(round(3000 / case["mesh"]["surfaceSize"] ** 2))
    (d / "mesh.su2").write_text(f"NDIME= 3\nNELEM= {cells}\nNPOIN= {cells // 5}\nNMARK= 2\nMARKER_TAG= wall\n"
                                "MARKER_TAG= farfield\n")
    # the core's mesh report (mesh_report.cpp): D-037's wall-volume band (wall5: 2-10 % off, "poor", exit 0) and a
    # cell-quality "poor" (poorcells), both usable to the CLI
    rel = -0.05 if what == "wall5" else -0.003
    issues = ([{"severity": "warning", "code": "wall_volume_differs", "path": "mesh.su2", "message": "fake"}]
              if what == "wall5" else
              [{"severity": "warning", "code": "many_poor_cells", "path": "mesh.su2", "message": "fake"}]
              if what == "poorcells" else [])
    verdict = "poor" if issues else "acceptable"
    report = {"ok": True, "verdict": verdict, "cells": cells, "issues": issues,
              "wall": {"enclosedVolume": 0.1 * (1 + rel), "expectedVolume": 0.1, "relativeDifference": rel}}
    sys.stderr.write(f"mesh: done in 0.1 s: {cells} cells, verdict {verdict}\n")
    print(job_json("gmsh", argv, 0, events={"warnings": [], "errors": []}, report=report))
    end(0)

if args[:2] == ["solve", "run"]:
    case = resolved(json.loads(Path(opt("--case")).read_text()))
    mesh, d = Path(opt("--mesh")), Path(opt("--dir"))
    if not (mesh.parent / "mesh-inputs.json").exists():   # read_mesh_record in auto mode
        sys.stderr.write("aerotrace: solve run: the mesh has no mesh-inputs.json beside it\n")
        sys.exit(1)
    Path(opt("--geometry")).read_bytes()
    name = case["name"].split(":")[0].replace("P14 wing ", "")
    physics, limiter = case["solver"]["physics"], case["solver"]["numerics"]["limiter"]
    step = name + ("-sa" if physics == "ransSA" else "-none" if limiter == "none" else "-inv")
    begin("solve", step, "su2")
    what = fault("solve", step)
    common_faults(what, "su2")
    restage(what)
    d.mkdir(parents=True, exist_ok=True)
    (d / "case.snapshot.json").write_text(json.dumps(case, indent=1) + "\n")
    (d / "config.cfg").write_text("ITER= %d\n" % case["solver"]["iterations"])
    (d / "run-inputs.json").write_text(json.dumps({"engine": "su2", "mesh": str(mesh)}) + "\n")
    cap, target = case["solver"]["iterations"], case["solver"]["convergence"]["residualReduction"]
    if what in ("segv", "badhistory"):
        mode, rows = "crash", 10                       # SU2's own crash (badhistory: a last row that does not parse)
    elif what in ("sigterm", "sigterm81"):
        mode, rows = what, 75                          # a SIGTERM from outside the CLI, which SU2 catches (COutput.cpp)
    elif name == "B3" and physics == "inviscid" and limiter != "none":
        mode, rows = "stop", 500                       # SU2 stops early (its divergence stop)
    elif (name == "H2" and physics == "inviscid") or (name == "B5" and limiter == "none") or physics == "ransSA" and name == "D1":
        mode, rows = ("target", 4000) if (name == "H2" and cap > 4000) else ("cap", cap)
    elif name in ("D2", "D3") and physics == "inviscid":
        mode, rows = "artifact", 400                   # section 10: the target's row, then one more row above it
    else:
        mode, rows = "target", 400 + (17 if physics == "ransSA" else 0)
    cl = 0.30 + 0.001 * (sum(map(ord, name)) % 7) - (0.0015 if limiter == "none" else 0.0)
    lines = ['"Inner_Iter","relrms[P]","CL","CD","CMy"']
    for k in range(rows):
        if mode in ("cap", "crash"):
            rel = -8.0 * (k + 1) / rows
        elif mode in ("sigterm", "sigterm81"):
            rel = -2.0 * (k + 1) / rows
        elif mode == "artifact" and k == rows - 1:
            rel = -9.97 if name == "D2" else -9.5      # D-036: a rise of 0.032 (D2) or 0.502 (D3) from -10.002
        else:
            rel = -(target + 0.002) * (k + 1) / (rows - (1 if mode == "artifact" else 0))
        lines.append(f"{k},{rel:.6f},{cl:.8f},{0.008:.8f},{-0.01:.8f}")
    if what in ("badhistory", "badrow"):              # badrow: the same row after SU2's normal end
        lines.append(f"{rows},-0.9,{cl:.8f},0.008,")
    (d / "history.csv").write_text("\n".join(lines) + "\n")
    log = "fake SU2\n"
    if mode in ("target", "artifact"):
        log += "All convergence criteria satisfied.\n"
    if mode in ("sigterm", "sigterm81"):     # SU2 8.6.0's lines; 8.1 to 8.5 print "satisfied" after any SIGTERM
        log += "Interrupt signal (15) received, saving files and exiting.\n"
        log += ("Interrupt signal received, exiting before the convergence criteria were satisfied.\n"
                if mode == "sigterm" else "All convergence criteria satisfied.\n")
    if mode == "stop":
        log += "Error: SU2 has diverged (NaN detected).\n"
    elif mode != "crash":
        log += "Exit Success (SU2_CFD)\n"
    (d / "solver.log").write_text(log)
    for n in ("flow.vtu", "surface_flow.vtu", "forces_breakdown.dat"):
        shutil.copy2(TINY / n, d / n)
    argv = ["config.cfg"]
    sys.stderr.write(f"solve: done, {rows} rows\n")
    if mode == "crash":
        print(job_json("su2", argv, None, sig=11, status=None, forces=None, labels={}))
        end(3)
    if mode == "stop":
        print(job_json("su2", argv, 1, status={"state": "diverged"}, forces=None, labels={}))
        end(3)
    # the CLI's codes: 0 converged, 3 unusable (SU2 did not finish), 4 not converged; D2's last row rose 0.032 orders,
    # within D-036's 0.1, so the core calls it converged
    ok = mode == "target" or (mode, name) == ("artifact", "D2")
    print(job_json("su2", argv, 0, status={"state": "converged" if ok else "maxIterations"},
                   forces={"coefficients": {}}, labels={}))
    end(0 if ok else 4)

if args[:2] == ["solve", "status"]:
    d, case = Path(args[2]), json.loads(Path(opt("--case")).read_text())
    name = case["name"].split(":")[0].replace("P14 wing ", "")
    physics, limiter = case["solver"]["physics"], case["solver"]["numerics"]["limiter"]
    what = fault("status", name + ("-sa" if physics == "ransSA" else "-none" if limiter == "none" else "-inv"))
    if what == "fail":
        sys.stderr.write("aerotrace: solve status: fake core failure\n")
        sys.exit(1)
    if what == "garbage":
        print("not the core's JSON")
        sys.exit(0)
    if what == "nostate":
        print(json.dumps({"iterations": 1}))
        sys.exit(0)
    rows = [l.split(",") for l in (d / "history.csv").read_text().splitlines()[1:]]
    log = (d / "solver.log").read_text()
    target, rel = case["solver"]["convergence"]["residualReduction"], [float(r[1]) for r in rows]
    # the core's residual rule: the last row (D-015), or the row before it when SU2 says it stopped at its target (no
    # signal) and relrms[P] rose at most 0.1 orders in the last iteration (D-036, with status.cpp's 1e-12 slack); its
    # CL/CD test is not modelled here
    stopped = "All convergence criteria satisfied" in log and "Interrupt signal" not in log
    met = rel[-1] <= -target or (stopped and len(rel) >= 2 and rel[-2] <= -target and rel[-1] - rel[-2] <= 0.1 + 1e-12)
    if "Exit Success" not in log:
        state = "diverged"
    elif met:
        state = "converged"
    else:
        state = "maxIterations"
    # the CL/CD window as status.cpp reports it (the fake's coefficients are constant, so it never fails)
    print(json.dumps({"state": state, "iterations": len(rows), "residualDrop": -rel[-1],
                      "coefficientChange": {"cl": 0.0, "cd": 0.0, "window": min(100, len(rows)),
                                            "judged": len(rows) >= 100},
                      "message": "fake core: " + state}))
    sys.exit(0)

sys.exit("fake cli: unknown command %s" % args)
'''


def stl(path):
    """A closed box of the wing's extents: x 0..1 (L), y -2..2 (D), z -0.06..0.06, as ASCII STL."""
    xs, ys, zs = (0.0, 1.0), (-2.0, 2.0), (-0.06, 0.06)
    v = [(x, y, z) for x in xs for y in ys for z in zs]
    faces = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1), (2, 3, 7), (2, 7, 6), (0, 2, 6),
             (0, 6, 4), (1, 5, 7), (1, 7, 3)]
    out = ["solid box"]
    for a, b, c in faces:
        out += ["facet normal 0 0 0", "outer loop"] + [f"vertex {v[i][0]} {v[i][1]} {v[i][2]}" for i in (a, b, c)]
        out += ["endloop", "endfacet"]
    Path(path).write_text("\n".join(out + ["endsolid box"]) + "\n")


def main(scratch):
    scratch = Path(scratch).resolve()
    if not scratch.is_dir() or any(scratch.iterdir()):
        sys.exit(f"{scratch} must be an empty folder")
    for k in list(os.environ):          # a clean environment: nothing of the caller's shell reaches the CLI
        if k.startswith("AEROTRACE") or k.startswith("FAKE_"):
            del os.environ[k]
    spec = importlib.util.spec_from_file_location("p14_wing", HERE / "p14_wing.py")
    W = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(W)
    fails, checks = [], [0]

    def check(cond, what):
        checks[0] += 1
        print(("ok   " if cond else "FAIL ") + what, flush=True)
        if not cond:
            fails.append(what)

    cli = scratch / "fake-aerotrace"
    cli.write_text(FAKE_CLI.replace("@@PYTHON@@", sys.executable).replace("@@TINY@@", str(ROOT / "Source/Core/tests/data/su2-tiny")))
    cli.chmod(cli.stat().st_mode | stat.S_IXUSR)
    wing = scratch / "wing.stl"
    stl(wing)
    W.CLI, W.WING, W.STAGE = cli, wing, scratch / "stage"
    builds = {"bin/aerotrace": "fake CLI, build 1\n", "lib/libAeroCore.0.dylib": "fake core, build 1\n",
              "su2/SU2_CFD": "fake SU2_CFD, build 1\n"}

    def stage_builds():
        for rel, text in builds.items():
            (W.STAGE / rel).parent.mkdir(parents=True, exist_ok=True)
            (W.STAGE / rel).write_text(text)
        return W.staged_hashes()

    staged0 = stage_builds()
    os.environ["FAKE_STAGE"] = str(W.STAGE)
    plan0 = W.plan

    def fresh(tag):
        W.EVIDENCE, W.PUB, W.TEMP = scratch / f"evidence-{tag}", scratch / f"pub-{tag}", scratch / f"temp-{tag}"
        W.reset_halt()
        return W.EVIDENCE, W.TEMP

    def only(*names):
        """The plan cut to the meshes called `names` and their runs."""
        W.plan = lambda: ([m for m in plan0()[0] if m["name"] in names], [r for r in plan0()[1] if r["mesh"] in names])

    def full():
        W.plan = plan0

    def stops(fn, *a):
        """The text of the Stop `fn` raises, or None when it does not."""
        try:
            fn(*a)
        except W.Stop as e:
            return str(e)
        return None

    # ---------------------------------------------------------------------------------------------- the whole plan
    E, T = fresh("main")
    t0 = time.time()
    with W.locked():
        code = W.run_all(3, 0.0, pause_at_cap=False)
    print(f"     (the plan with the fake CLI took {time.time() - t0:.1f} s)")
    meshes, runs = W.plan()
    check(code == 0, f"`all` finishes with exit 0 (a failed mesh is a result, not a problem): {code}")
    wing_rec = json.loads((E / "wing.json").read_text())
    check(wing_rec["D"] == 4.0 and wing_rec["L"] == 1.0 and wing_rec["sha256"] == W.sha256(wing),
          "the wing's SHA-256 and extents recorded (D 4, L 1)")

    # meshes
    mrecs = {m["name"]: W.mesh_record(m["name"]) for m in meshes}
    check(all(mrecs.values()), "every planned mesh has a record")
    check(mrecs["f0125-3"]["failed"] and not (E / "meshes/f0125-3/mesh.su2").exists()
          and (E / "meshes/f0125-3/mesh-run.log").read_text().strip().endswith("(fake)")
          and mrecs["f0125-3"]["exit"] == 3 and mrecs["f0125-3"]["engine_exit"] == 1,
          "the mesh Gmsh failed to make (CLI exit 3, Gmsh exit 1) is recorded as failed, with its log")
    good = [n for n, r in mrecs.items() if not r["failed"]]
    check(len(good) == 30, f"30 meshes made: {len(good)}")
    ok_files = all(W.sha256(E / "meshes" / n / f) == h for n in good for f, h in mrecs[n]["files"].items())
    check(ok_files and all(mrecs[n]["sha256"] == W.sha256(E / "meshes" / n / "mesh.su2") for n in good),
          "every mesh file in the evidence matches its recorded SHA-256")
    check(all(r["threads"] == 4 and all(r["mesh_inputs_checks"].values()) for r in mrecs.values()),
          "every mesh's own record (mesh-inputs.json, domain.geo) says 4 threads and agrees with the plan, the failed one too")
    check(all(mrecs[n]["report_cells"] == mrecs[n]["cells"] for n in good),
          "the cell count nested under `report` in the CLI's JSON is read (it was always null)")
    check(all(mrecs[n]["report_verdict"] == "acceptable" and mrecs[n]["wall_relative_difference"] == -0.003
              and mrecs[n]["report_issues"] == [] and mrecs[n]["failed_because"] is None for n in good)
          and mrecs["f0125-3"]["failed_because"].startswith("the CLI's exit 3"),
          "every mesh records the core's verdict, issues and wall-volume difference; the failed one says why")
    check(mrecs["F1"]["preset"] == "custom" and abs(mrecs["F1"]["sizes"]["surfaceSize"] - 0.01 / 2 ** 0.5) < 1e-15
          and mrecs["F1"]["cells"] == int(round(3000 / (0.01 / 2 ** 0.5) ** 2)),
          f"Fine is made as custom at High over sqrt 2 ({mrecs['F1']['cells']} cells)")
    case_f025 = json.loads((E / "meshes/f025-1/case.json").read_text())
    check(case_f025["domain"]["upstream"] == 1.25 and case_f025["mesh"]["farSize"] == 1.25
          and case_f025["mesh"]["preset"] == "custom", "a far-field mesh: distances times f, far size 1.25 (4.3)")

    # runs
    rrecs = {d.name: json.loads((d / "run.json").read_text()) for d in (E / "runs").iterdir()}
    want = {r["name"] for r in runs if r["mesh"] != "f0125-3"} | {"H2-inv-r2", "D1-sa-r2"}
    check(set(rrecs) == want, f"the runs made are the plan's, without the failed mesh's, with two reruns "
                              f"(extra {sorted(set(rrecs) - want)}, missing {sorted(want - set(rrecs))})")
    check(all(W.sha256(E / "runs" / n / f) == h for n, r in rrecs.items() for f, h in r["files"].items())
          and all(len(r["files"]) == 12 for r in rrecs.values()),
          "every run's 12 evidence files match their recorded SHA-256")
    check(all(all(r["snapshot_checks"].values()) for r in rrecs.values()),
          "the core's snapshot matches the plan for every run (alpha, physics, cap, target, limiter, domain, sizes)")
    check({r["exit"] for r in rrecs.values()} == {0, 3, 4}
          and rrecs["B3-inv"]["exit"] == 3 and rrecs["B3-inv"]["engine_exit"] == 1
          and rrecs["H2-inv"]["exit"] == 4 and rrecs["H1-inv"]["exit"] == 0,
          "the CLI's exits are the real ones: 0 converged, 4 not converged, 3 SU2 ended abnormally")
    check(rrecs["H2-inv"]["rows"] == 3000 and not rrecs["H2-inv"]["su2_target_reached"]
          and rrecs["H2-inv-r2"]["cap"] == 6000 and rrecs["H2-inv-r2"]["su2_target_reached"],
          "a run at its cap without its target is rerun once with the cap doubled (4.1)")
    check(rrecs["D1-sa-r2"]["cap"] == 8000 and "D1-sa-r3" not in rrecs, "a RANS rerun at 8,000, and no third attempt")
    check("B5-none-r2" not in rrecs and rrecs["B5-none"]["rows"] == 3000, "a `none` run at its cap is not rerun (4.4)")
    check("B3-inv-r2" not in rrecs and rrecs["B3-inv"]["core_state"] == "diverged" and not rrecs["B3-inv"]["su2_exit_success"],
          "a run SU2 stopped early is recorded, not rerun")
    check(rrecs["D2-inv"]["su2_target_reached"] and rrecs["D2-inv"]["core_state"] == "converged",
          "section 10's one-row lag: SU2's target, and the core agrees (D-036)")
    check(rrecs["D3-inv"]["su2_target_reached"] and rrecs["D3-inv"]["core_state"] == "maxIterations",
          "a last row that rose 0.5 orders after SU2's test: SU2's target, the core's maxIterations (D-036's 0.1 limit)")
    check(json.loads((E / "runs/B1-none/case.snapshot.json").read_text())["solver"]["numerics"]["limiter"] == "none"
          and json.loads((E / "runs/B1-sa/case.snapshot.json").read_text())["solver"]["physics"] == "ransSA",
          "the limiter and RANS runs ran with their settings")
    check(json.loads((E / "binaries.json").read_text())["sha256"] == staged0
          and all(r["binaries_before"] == r["binaries_after"] == staged0
                  for r in list(mrecs.values()) + list(rrecs.values())),
          "binaries.json holds the staged core, and every mesh and run found it before and after (item 16 (e))")
    check(rrecs["H2-inv"]["relrms_p"] == {"last": -8.0, "lowest": -8.0, "lowest_row": 2999, "first_row_at_target": None}
          and rrecs["H1-inv"]["relrms_p"] == {"last": -10.002, "lowest": -10.002, "lowest_row": 399,
                                              "first_row_at_target": 399},
          f"the residual's floor in run.json (item 15): H2-inv {rrecs['H2-inv']['relrms_p']}")

    # the temp folder after the plan
    left = sorted(str(p.relative_to(T)) for p in T.rglob("*") if p.is_file())
    check(left == ["wing.stl"], f"every working folder was deleted after its evidence verified: {left[:5]}")
    check(not (T / "p14-wing.lock").exists() and not (T / "abandoned").exists(),
          "the lock is released and nothing was abandoned in a clean run")

    # the report from this evidence
    doc = W.report()
    lv = doc["studies"]["mesh"]["levels"]
    check(doc["classification_differs"] == ["D3-inv"], f"D3 is classified differently: {doc['classification_differs']}")
    d3 = next(r for r in doc["runs"] if r["name"] == "D3-inv")
    check(doc["classification_differs_by_cause"] == {"rise": ["D3-inv"]} and "rose 0.502 orders" in d3["differs_because"]
          ["detail"] and "- D3-inv: relrms[P] rose 0.502 orders" in (W.PUB / "wing-report.md").read_text(),
          f"the report names why: {d3['differs_because']['detail']}")
    bn = doc["binaries"]
    check(bn["reference"] == staged0 and bn["source"] == "binaries.json" and bn["differ"] == []
          and bn["records"] == len(mrecs) + len(rrecs) and "every one of the" in (W.PUB / "wing-report.md").read_text(),
          f"the report's staged core: {bn['records']} records, none on another core")
    check((lv["Draft"]["CL"]["n"], lv["Balanced"]["CL"]["n"], lv["High"]["CL"]["n"], lv["Fine"]["CL"]["n"]) == (5, 4, 3, 3),
          "the mesh study's N: Draft 5 (D3 by section 10), Balanced 4 (B3 stopped), High 3 (H2's rerun), Fine 3")
    check(doc["studies_literal"]["mesh"]["levels"]["Draft"]["CL"]["n"] == 4, "the literal test leaves Draft 4")
    check(doc["studies"]["farfield"]["f"]["0.125"]["CL"]["n"] == 4, "f 0.125 has 4 (the failed mesh counts as a failure)")
    check("fit_pooled_s" in doc["studies"]["farfield"] and doc["converged_but_unsettled"] == [],
          "the far-field fit with the pooled s is reported beside the per-level one; no run is flagged unsettled")
    lim = doc["studies"]["limiter"]
    why = {e["mesh"]: e["why"] for e in lim["excluded"]}
    check(len(lim["pairs"]) == 3 and "limiter needed" in why.get("B5", "") and "default run" in why.get("B3", ""),
          f"the limiter pairs: 3, B5 'limiter needed', B3 without its default run ({why})")
    check(abs(lim["dCL"]["mean"] - 0.0015) < 1e-9, f"ΔCL 0.0015 as the fake made it: {lim['dCL']['mean']}")
    v5 = {r["name"]: r for r in doc["v5"]}
    check(set(v5) == {"D1-sa-r2", "B1-sa"} and not v5["D1-sa-r2"]["converged"] and v5["B1-sa"]["converged"],
          "V-5 shows D1's rerun (not converged) and B1 (converged)")
    check(all(r.get("bernoulli", {}).get("volume_nodes") == 1242 for r in doc["runs"]),
          "Bernoulli measured on every run from SU2's own files")
    check((W.PUB / "wing-report.md").exists() and (E / "wing-report.md").exists(), "the report in both folders")

    # resuming makes nothing new (the paused rerun H2-inv-r2 has its evidence, so even the default pause lets it pass)
    before = {p: p.stat().st_mtime_ns for p in E.rglob("*") if p.is_file() and "wing-report" not in p.name}
    with W.locked():
        code2 = W.run_all(3, 0.0)
    after = {p: p.stat().st_mtime_ns for p in E.rglob("*") if p.is_file() and "wing-report" not in p.name}
    check(code2 == 0 and before == after, "a second `all` changes no evidence and makes nothing, and does not pause")

    # a partial evidence folder is never overwritten; the other chains go on
    bad = E / "runs" / "X"
    W.plan = lambda: ([dict(m) for m in plan0()[0] if m["name"] == "D1"],
                      [dict(r, name="X") for r in plan0()[1] if r["name"] == "D1-inv"])
    bad.mkdir()
    with W.locked():
        code3 = W.run_all(1, 0.0)
    check(code3 == 1 and bad.exists() and not any(bad.iterdir()), "a partial evidence folder stops its chain, untouched")
    full()
    bad.rmdir()

    # STOP and the free-space guard, on fresh evidence
    W.EVIDENCE = scratch / "evidence-2"
    (T / "STOP").write_text("")
    with W.locked():
        code4 = W.run_all(3, 0.0)
    check(code4 == 1 and not (W.EVIDENCE / "meshes").exists(), "the STOP file stops `all` before any step")
    (T / "STOP").unlink()
    with W.locked():
        code5 = W.run_all(2, 1e9)
    check(code5 == 1 and not (W.EVIDENCE / "meshes").exists(), "the free-space guard stops `all` before any step")

    # one run by name, its mesh first
    rc = W.one("run", "B2-none", 0.0)
    check(rc == 0 and W.run_record("B2-none") and W.mesh_record("B2") and not W.run_record("B2-inv"),
          "`run B2-none` makes its mesh and that one run")

    # ------------------------------------------------- Gmsh's thread count through the repo's own scripts (the blocker)
    root = scratch / "fakeroot"
    (root / "Scripts").mkdir(parents=True)
    shutil.copy2(ROOT / "Scripts/env.sh", root / "Scripts/env.sh")
    text = (ROOT / "Scripts/aerotrace.sh").read_text()
    patched = re.sub(r"(?m)^STAGE=.*$", f'STAGE="{scratch}/real-stage"', text)   # never the Mac's own staged CLI
    (root / "Scripts/aerotrace.sh").write_text(patched)
    for p in ("Build/core/install/bin/aerotrace", "Build/core/install/lib/libAeroCore.0.dylib", "Solvers/su2/bin/SU2_CFD"):
        (root / p).parent.mkdir(parents=True, exist_ok=True)
        (root / p).write_text('#!/bin/bash\nprintf "%s\\n" "$AEROTRACE_TOOLS"\n')
    for p in ("Scripts/aerotrace.sh", "Build/core/install/bin/aerotrace", "Solvers/su2/bin/SU2_CFD"):
        (root / p).chmod(0o755)
    (scratch / "sysctl-bin").mkdir()
    (scratch / "sysctl-bin/sysctl").write_text("#!/bin/bash\necho 10\n")
    (scratch / "sysctl-bin/sysctl").chmod(0o755)
    env10 = {k: v for k, v in os.environ.items() if not k.startswith("AEROTRACE")}
    env10["PATH"] = f"{scratch / 'sysctl-bin'}{os.pathsep}{env10.get('PATH', '')}"     # a 10-core Mac

    def tools_threads(cmd):
        r = subprocess.run(cmd, capture_output=True, text=True, env=env10)
        try:
            return json.loads(r.stdout)["threads"]
        except (ValueError, KeyError):
            return f"no tools JSON: {r.stdout!r} {r.stderr!r}"

    script = str(root / "Scripts/aerotrace.sh")
    check(patched != text and 'STAGE="' + str(scratch) in patched, "(control) the real aerotrace.sh, its staging folder moved to the scratch folder")
    old_wrapper = ["/bin/bash", "-c", 'source "$0/Scripts/env.sh" >/dev/null 2>&1; exec "$@"', str(root), script]
    check(tools_threads(old_wrapper) == 8,
          f"(control) env.sh + aerotrace.sh as the tool called them before: {tools_threads(old_wrapper)} threads on 10 cores")
    check(tools_threads(["/bin/bash", script]) == 4,
          "(control) aerotrace.sh without env.sh, as cli-e2e.sh and the app have it: 4 threads")
    check(tools_threads(W.cli_cmd([script], root=root)) == 4,
          f"the tool's wrapper (env.sh, then AEROTRACE_JOBS=4): {tools_threads(W.cli_cmd([script], root=root))} threads on 10 cores")

    # a mesh whose own record says 8 threads is not a result; made again at 4 it is
    E, T = fresh("threads")
    only("D1")
    m_d1 = W.plan()[0][0]
    os.environ["FAKE_THREADS"] = "8"
    got = stops(W.make_mesh, m_d1, 0.0)
    check(got and "threads" in got and "not a result" in got and W.HALT.is_set(),
          f"a mesh made with 8 threads is refused and halts the batch: {(got or '')[:150]}")
    ab = sorted((T / "abandoned").iterdir()) if (T / "abandoned").exists() else []
    check(W.mesh_record("D1") is None and not (E / "meshes/D1").exists() and len(ab) == 1
          and "threads" in (ab[0] / "why.txt").read_text() and (ab[0] / "mesh/mesh.su2").exists(),
          "nothing is recorded; its working folder is set aside with the reason")
    del os.environ["FAKE_THREADS"]
    W.reset_halt()
    rec = W.make_mesh(m_d1, 0.0)
    check(not rec["failed"] and rec["threads"] == 4 and rec["abandoned_attempts"] == [ab[0].name],
          "made again at 4 threads: recorded, with the refused attempt listed")

    # ------------------------------------------------------- the CLI's exit is the engine's verdict only on the allowlist
    E, T = fresh("faults")
    only("D1", "D2", "D3")
    ms = {m["name"]: m for m in W.plan()[0]}
    rs = {r["name"]: r for r in W.plan()[1]}
    faults = ("exit130", "exit1", "exit127", "nojson3", "kill9")
    for what in faults:
        os.environ["FAKE_FAULT"] = f"mesh:D1:{what}"
        W.reset_halt()
        got = stops(W.make_mesh, ms["D1"], 0.0)
        check(got and "not a result" in got and W.HALT.is_set() and W.mesh_record("D1") is None
              and not (E / "meshes/D1").exists(), f"mesh, CLI fault {what}: nothing recorded, halt, work folder set aside")
    check(len(list((T / "abandoned").iterdir())) == len(faults) and not (T / "meshes/D1").exists(),
          "the five attempts' folders are all set aside")
    os.environ.pop("FAKE_FAULT")
    W.reset_halt()
    mrec = W.make_mesh(ms["D1"], 0.0)
    check(not mrec["failed"] and len(mrec["abandoned_attempts"]) == 5,
          f"the mesh is made at the next attempt and lists the five abandoned ones ({len(mrec['abandoned_attempts'])})")
    os.environ["FAKE_FAULT"] = "mesh:D2:segv"
    mrec2 = W.make_mesh(ms["D2"], 0.0)
    check(mrec2["failed"] and mrec2["engine_signal"] == 11 and mrec2["exit"] == 3 and W.mesh_record("D2")
          and not W.HALT.is_set(), "Gmsh's own crash (SIGSEGV) is a result: a failed mesh, recorded, no halt")
    os.environ.pop("FAKE_FAULT")
    for what in faults:
        os.environ["FAKE_FAULT"] = f"solve:D1-inv:{what}"
        W.reset_halt()
        got = stops(W.solve, rs["D1-inv"], ms["D1"], mrec, 1, 0.0)
        check(got and "not a result" in got and W.HALT.is_set() and W.run_record("D1-inv") is None
              and not (E / "runs/D1-inv").exists(), f"run, CLI fault {what}: nothing recorded, halt, work folder set aside")
    os.environ.pop("FAKE_FAULT")
    W.reset_halt()
    rrec = W.solve(rs["D1-inv"], ms["D1"], mrec, 1, 0.0)
    check(rrec["su2_target_reached"] and len(rrec["abandoned_attempts"]) == 5 and rrec["engine_exit"] == 0,
          "the run is made at the next attempt and lists the five abandoned ones")
    mrec3 = W.make_mesh(ms["D3"], 0.0)
    os.environ["FAKE_FAULT"] = "solve:D3-inv:segv"
    rrec3 = W.solve(rs["D3-inv"], ms["D3"], mrec3, 1, 0.0)
    check(rrec3["engine_signal"] == 11 and not rrec3["su2_exit_success"] and W.run_record("D3-inv")
          and not W.HALT.is_set(), "SU2's own crash (SIGSEGV) is a result: recorded, excluded by the studies, no halt")
    os.environ.pop("FAKE_FAULT")
    full()

    # ------------------------ the audit of section 10 items 14 and 16 (e) (2026-12-15): SU2's SIGTERM, `solve status`,
    # one staged core, a history SU2 left unfinished
    E, T = fresh("audit")
    only("D1", "D2", "D3")
    ms = {m["name"]: m for m in W.plan()[0]}
    rs = {r["name"]: r for r in W.plan()[1]}
    mrec = W.make_mesh(ms["D1"], 0.0)
    check(json.loads((E / "binaries.json").read_text())["sha256"] == staged0, "the first step records the staged core")
    refused = (("solve:D1-inv:sigterm", 'solver.log has "Interrupt signal"'),
               ("solve:D1-inv:sigterm81", 'solver.log has "Interrupt signal"'),
               ("status:D1-inv:fail", "`solve status` exited 1 without the core's verdict"),
               ("status:D1-inv:garbage", "`solve status` exited 0 without the core's verdict"),
               ("status:D1-inv:nostate", "`solve status` exited 0 without the core's verdict"),
               ("solve:D1-inv:restage", "the staged SU2_CFD changed while it ran"),
               ("solve:D1-inv:badrow", "SU2 ended normally, but a row of its history.csv does not parse"))
    for what, reason in refused:
        os.environ["FAKE_FAULT"] = what
        W.reset_halt()
        seen = set((T / "abandoned").iterdir()) if (T / "abandoned").exists() else set()
        got = stops(W.solve, rs["D1-inv"], ms["D1"], mrec, 1, 0.0)
        new = sorted(set((T / "abandoned").iterdir()) - seen) if (T / "abandoned").exists() else []
        check(got and "not a result" in got and reason in got and W.HALT.is_set() and W.run_record("D1-inv") is None
              and not (E / "runs/D1-inv").exists() and len(new) == 1 and reason in (new[0] / "why.txt").read_text(),
              f"{what}: nothing recorded, halt, the folder set aside with why ({(got or '')[:100]}...)")
        if what.endswith("restage"):
            stage_builds()
    os.environ.pop("FAKE_FAULT")
    W.reset_halt()
    rrec = W.solve(rs["D1-inv"], ms["D1"], mrec, 1, 0.0)
    check(rrec["su2_target_reached"] and len(rrec["abandoned_attempts"]) == len(refused),
          "the run is made at the next attempt, the refused ones listed")
    mrec2 = W.make_mesh(ms["D2"], 0.0)
    os.environ["FAKE_FAULT"] = "solve:D2-inv:badhistory"
    rrec2 = W.solve(rs["D2-inv"], ms["D2"], mrec2, 1, 0.0)
    os.environ.pop("FAKE_FAULT")
    check(rrec2["engine_signal"] == 11 and rrec2["rows"] == 0 and (rrec2["history_error"] or "").startswith("ValueError")
          and rrec2["relrms_p"]["lowest"] is None and not W.HALT.is_set(),
          f"SU2's crash with a history row that does not parse: recorded, with the error ({rrec2['history_error']})")
    os.environ["FAKE_FAULT"] = "mesh:D3:restage"
    got = stops(W.make_mesh, ms["D3"], 0.0)
    os.environ.pop("FAKE_FAULT")
    ab = [p for p in (T / "abandoned").iterdir() if p.name.startswith("mesh-D3__")]
    check(got and "not a result" in got and "the staged SU2_CFD changed while it ran" in got and W.HALT.is_set()
          and W.mesh_record("D3") is None and len(ab) == 1 and "changed while it ran" in (ab[0] / "why.txt").read_text(),
          "a mesh during which the core was restaged: nothing recorded, halt, the folder set aside with why")
    stage_builds()
    W.reset_halt()
    (W.STAGE / "lib" / "libAeroCore.0.dylib").write_text("fake core, build 2\n")
    got = stops(W.make_mesh, ms["D3"], 0.0)
    check(got and "was not started" in got and "libAeroCore differs from the batch's core" in got and W.HALT.is_set()
          and not (T / "meshes" / "D3").exists() and W.mesh_record("D3") is None,
          f"a step on another staged core is not started, and nothing is made ({(got or '')[:90]}...)")
    stage_builds()
    W.reset_halt()
    mrec3 = W.make_mesh(ms["D3"], 0.0)
    check(not mrec3["failed"], "with the batch's core staged again, the step is made")
    shutil.rmtree(T / "meshes" / "D3")     # as `chain` leaves it after a mesh's last run: the mesh only on the T7
    (W.STAGE / "su2" / "SU2_CFD").write_text("fake SU2_CFD, build 2\n")
    got = stops(W.solve, rs["D3-inv"], ms["D3"], mrec3, 1, 0.0)
    check(got and "was not started" in got and "SU2_CFD differs from the batch's core" in got and W.HALT.is_set()
          and not (T / "runs" / "D3-inv").exists() and not (T / "meshes" / "D3").exists()
          and W.run_record("D3-inv") is None,
          "a run on another staged core is not started: no working folder, no mesh copy, nothing recorded")
    stage_builds()
    W.reset_halt()
    E, T = fresh("legacy")
    (E / "runs" / "Z1-inv").mkdir(parents=True)
    other = dict(staged0, SU2_CFD="0" * 64)
    (E / "runs" / "Z1-inv" / "run.json").write_text(json.dumps({"binaries_before": other, "binaries_after": other}))
    got = stops(W.make_mesh, ms["D1"], 0.0)
    check(got and "evidence made before binaries.json existed" in got and not (E / "binaries.json").exists()
          and not (T / "meshes" / "D1").exists(), "evidence made before binaries.json on another core: not started")
    W.reset_halt()
    E, T = fresh("wall")      # item 16 (f): D-037's band, 2-10 % of wall volume ("poor", exit 0), is a failed mesh here
    only("D1", "D2")
    os.environ["FAKE_FAULT"] = "mesh:D1:wall5"
    with W.locked():
        code = W.run_one("mesh", "D1", 0.0)
    os.environ["FAKE_FAULT"] = "mesh:D2:poorcells"
    with W.locked():
        code2 = W.run_all(1, 0.0)
    os.environ.pop("FAKE_FAULT")
    d1, d2 = W.mesh_record("D1"), W.mesh_record("D2")
    check(code == 0 and code2 == 0 and d1["failed"] and d1["exit"] == 0 and "5.00 % less volume" in d1["failed_because"]
          and d1["report_issues"] == ["wall_volume_differs"] and d1["cells"] and not W.run_record("D1-inv")
          and not W.run_record("D1-sa") and not W.HALT.is_set(),
          f"a mesh 5 % off the wing's volume (CLI exit 0, 'poor') counts as failed; no run on it ({d1['failed_because']})")
    check(not d2["failed"] and d2["report_verdict"] == "poor" and d2["report_issues"] == ["many_poor_cells"]
          and W.run_record("D2-inv"), "a mesh judged poor for its cells is used, as before")
    doc = W.report()
    md = (W.PUB / "wing-report.md").read_text()
    check(doc["failed_meshes"] == ["D1"] and "5.00 % less volume" in doc["failed_meshes_why"]["D1"]
          and doc["poor_meshes_used"] == {"D2": ["many_poor_cells"]} and "D1: its wall encloses 5.00 % less volume" in md
          and "D2 (many_poor_cells)" in md, "the report names the failed mesh's reason and the poor mesh used")
    full()

    # ------------------------------------------------------------------ the pause at a default-limiter run's cap
    E, T = fresh("pause")
    only("D1", "H2")
    with W.locked():
        code = W.run_all(1, 0.0)
    why = W.stop_reason()
    check(code == 1 and W.run_record("H2-inv") and not W.run_record("H2-inv-r2") and "waits for a person" in why
          and "run H2-inv" in why, f"`all` pauses at H2-inv's cap before its rerun: {why[:110]}...")
    check(W.run_record("D1-sa-r2") is not None, "a RANS run at its cap is rerun at once, without a pause (V-5)")
    check("H2-inv-r2" in W.missing_runs(W.plan()[1]), "the rerun is listed as missing")
    with W.locked():     # a new `run H2-inv` command, as main() runs it: its own lock, no halt carried over
        code = W.run_one("run", "H2-inv", 0.0)
    check(code == 0 and W.run_record("H2-inv-r2"), "`run H2-inv` makes the rerun by hand")
    with W.locked():
        code = W.run_all(1, 0.0)
    check(code == 0, "`all` then finishes")
    E, T = fresh("runpause")     # section 10 item 15: `run H1-inv` is a look at the floor before its rerun
    only("H2")
    with W.locked():
        code = W.run_one("run", "H2-inv", 0.0)
    why = W.stop_reason()
    check(code == 1 and W.run_record("H2-inv") and not W.run_record("H2-inv-r2") and "waits for a person" in why
          and "lowest -8.000 at row 2999, last -8.000" in why,
          f"`run H2-inv` on fresh evidence stops at its cap before the rerun: {why[:120]}...")
    with W.locked():
        code = W.run_one("run", "H2-inv", 0.0)
    check(code == 0 and (W.run_record("H2-inv-r2") or {}).get("cap") == 6000, "`run H2-inv` again makes the rerun")
    full()

    # --------------------------------------------------------------------------------- Ctrl-C on a foreground `all`
    log, pids = scratch / "fake-steps.log", scratch / "pids"

    def interrupt(delay, children, twice):
        """What the terminal does on Ctrl-C: SIGINT to this process and to the CLIs in flight (children), which are in
        its process group. The tool's main thread sees it first (a Python signal handler runs at once; a CLI first
        stops its engine and writes its JSON), so this sends it first. twice = a second Ctrl-C 0.4 s later."""
        def go():
            time.sleep(delay)
            os.kill(os.getpid(), signal.SIGINT)
            if children:
                time.sleep(0.05)
                for p in list(pids.glob("*")):
                    try:
                        os.kill(int(p.name), signal.SIGINT)
                    except (ProcessLookupError, ValueError, PermissionError):
                        pass
            if twice:
                time.sleep(0.4)
                os.kill(os.getpid(), signal.SIGINT)
        th = threading.Thread(target=go, daemon=True)
        th.start()
        return th

    cut = ("D1", "D2", "D3", "D4", "D5", "B1")
    E, T = fresh("ctrlc1")
    only(*cut)
    log.write_text("")
    os.environ.update(FAKE_SLOW="3", FAKE_LOG=str(log), FAKE_PIDS=str(pids))
    th = interrupt(1.5, True, False)
    with W.locked():
        code = W.run_all(2, 0.0)
    th.join()
    started = sorted(log.read_text().split())
    check(code == 130, f"Ctrl-C (the CLIs get SIGINT too): `all` exits 130: {code}")
    check(started == ["D1", "D2", "mesh", "mesh"], f"only the two steps in flight had started, nothing after: {started}")
    check(not (E / "meshes").exists() or not any((E / "meshes").iterdir()),
          "no mesh evidence from the interrupted steps (they were not results)")
    ab = sorted((T / "abandoned").iterdir())
    check(len(ab) == 2 and all("130" in (p / "why.txt").read_text() for p in ab),
          "their working folders are set aside, the reason 'exit 130' written in each")
    check(threading.active_count() == 1 and not (T / "p14-wing.lock").exists(),
          f"no worker thread is left, and the lock is released only after them ({threading.active_count()} threads)")
    for k in ("FAKE_SLOW", "FAKE_LOG", "FAKE_PIDS"):
        os.environ.pop(k)
    with W.locked():
        code = W.run_all(2, 0.0, pause_at_cap=False)
    check(code == 0 and all(W.mesh_record(n) for n in cut)
          and len(W.mesh_record("D1")["abandoned_attempts"]) == 1 and len(W.mesh_record("D2")["abandoned_attempts"]) == 1,
          "a later `all` finishes the work and lists the abandoned attempts in D1's and D2's records")

    E, T = fresh("ctrlc2")
    log.write_text("")
    for p in list(pids.glob("*")):
        p.unlink()
    os.environ.update(FAKE_SLOW="2", FAKE_LOG=str(log), FAKE_PIDS=str(pids))
    th = interrupt(0.8, False, True)       # only the tool is signalled, twice (kill -INT PID, PID)
    with W.locked():
        code = W.run_all(2, 0.0)
    th.join()
    started = sorted(log.read_text().split())
    check(code == 130 and started == ["D1", "D2", "mesh", "mesh"],
          f"Ctrl-C twice on the tool alone: exit 130, no step started after the first: {code} {started}")
    check(W.mesh_record("D1") and W.mesh_record("D2") and not W.run_record("D1-inv") and not W.run_record("D2-inv"),
          "the steps in flight were waited for and recorded (nothing killed); no run started after")
    check(threading.active_count() == 1 and not (T / "p14-wing.lock").exists(),
          "the second Ctrl-C left no worker behind and the lock goes only now")
    for k in ("FAKE_SLOW", "FAKE_LOG", "FAKE_PIDS"):
        os.environ.pop(k)
    full()

    # ------------------------------------------------------------------------------------ the commands, as `main` runs them
    E, T = fresh("cmd")
    only("D1")
    os.environ["AEROTRACE_TOOLS"] = "{}"
    try:
        W.main(["run", "D1-inv"])
        msg = None
    except SystemExit as e:
        msg = str(e)
    check(msg and "AEROTRACE_TOOLS" in msg and not (T / "meshes").exists(), "an AEROTRACE_TOOLS in the shell is refused before anything runs")
    del os.environ["AEROTRACE_TOOLS"]
    os.environ["AEROTRACE_CLI_STAGE"] = str(scratch / "another-stage")
    try:
        W.main(["run", "D1-inv"])
        msg = None
    except SystemExit as e:
        msg = str(e)
    check(msg and "AEROTRACE_CLI_STAGE" in msg and not (T / "meshes").exists(),
          "an AEROTRACE_CLI_STAGE in the shell is refused before anything runs (item 16 (e))")
    del os.environ["AEROTRACE_CLI_STAGE"]
    old_term = signal.getsignal(signal.SIGTERM)
    rc = W.main(["run", "D1-inv"])
    check(rc == 0 and W.run_record("D1-inv") and signal.getsignal(signal.SIGTERM) == W._sigterm,
          "`run D1-inv` through main runs under supervision and turns SIGTERM into a halt")
    signal.signal(signal.SIGTERM, old_term)
    try:
        W.main(["run", "nope"])
        msg = None
    except SystemExit as e:
        msg = str(e)
    check(msg and "no run nope" in msg, "a run outside the plan is refused")
    (T / "abandoned" / "mesh-X__1").mkdir(parents=True)
    (T / "abandoned" / "mesh-X__1" / "why.txt").write_text("test\n")
    check(W.main(["clean-abandoned"]) == 0 and not any((T / "abandoned").iterdir()),
          "`clean-abandoned` deletes what was set aside, under the temp folder only")
    W.status()
    full()
    print(f"{len(fails)} failures of {checks[0]} checks")
    return 1 if fails else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
