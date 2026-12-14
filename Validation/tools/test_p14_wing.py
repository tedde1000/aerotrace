#!/usr/bin/python3 -I
"""Tests p14_wing.py's meshing and solving commands end to end against a fake CLI (no Gmsh, no SU2): the plan run
with three workers, the evidence layout and its SHA-256 records, the working folders' cleanup, a mesh Gmsh fails to
make, 4.1's rerun with the cap doubled, a run SU2 stops early, a `none` run that misses its target, section 10's
one-row lag (the core agrees since D-036) and a last row too far above the target (the core still differs), resuming,
the STOP file, the free-space guard, the lock, and evidence that is never overwritten. The fake CLI answers `case
default`, `mesh run`, `solve run` and `solve status` as the core does (its residual rule, D-015 and D-036; not its CL/CD
test), with the core's own SU2 test files (Source/Core/tests/data/su2-tiny) as the flow files.

  /usr/bin/python3 -I Validation/tools/test_p14_wing.py SCRATCH_DIR

SCRATCH_DIR must be empty; on the Mac, one on the internal disk ("$(mktemp -d)"). Exit 0 when every check passes.
"""
import importlib.util, json, os, stat, sys, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

FAKE_CLI = r'''#!@@PYTHON@@ -I
import json, math, shutil, sys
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

if args[:2] == ["mesh", "run"]:
    case = resolved(json.loads(Path(opt("--case")).read_text()))
    d = Path(opt("--dir"))
    if not Path(args[2]).exists():
        sys.exit("mesh run: no geometry")
    if case["name"].startswith("P14 wing f0125-3:"):
        print("mesh: error: Gmsh failed (fake)", file=sys.stderr)
        sys.exit(3)
    d.mkdir(parents=True)
    cells = int(round(3000 / case["mesh"]["surfaceSize"] ** 2))
    (d / "mesh.su2").write_text(f"NDIME= 3\nNELEM= {cells}\nNPOIN= {cells // 5}\nNMARK= 2\nMARKER_TAG= wall\n"
                                "MARKER_TAG= farfield\n")
    (d / "mesh-inputs.json").write_text(json.dumps({"case": case, "domain": {"reference": {"length": 1.0}}}) + "\n")
    for n in ("gmsh.log", "gmsh-output.log", "domain.geo", "surface.stl"):
        (d / n).write_text("fake\n")
    print(json.dumps({"cells": cells, "verdict": "usable"}))
    sys.exit(0)

if args[:2] == ["solve", "run"]:
    case = resolved(json.loads(Path(opt("--case")).read_text()))
    mesh, d = Path(opt("--mesh")), Path(opt("--dir"))
    if not (mesh.parent / "mesh-inputs.json").exists():   # read_mesh_record in auto mode
        sys.exit("solve run: the mesh has no mesh-inputs.json beside it")
    Path(opt("--geometry")).read_bytes()
    d.mkdir(parents=True, exist_ok=True)
    (d / "case.snapshot.json").write_text(json.dumps(case, indent=1) + "\n")
    (d / "config.cfg").write_text("ITER= %d\n" % case["solver"]["iterations"])
    (d / "run-inputs.json").write_text(json.dumps({"engine": "su2", "mesh": str(mesh)}) + "\n")
    name = case["name"].split(":")[0].replace("P14 wing ", "")
    physics, limiter = case["solver"]["physics"], case["solver"]["numerics"]["limiter"]
    cap, target = case["solver"]["iterations"], case["solver"]["convergence"]["residualReduction"]
    if name == "B3" and physics == "inviscid" and limiter != "none":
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
        if mode == "cap":
            rel = -8.0 * (k + 1) / rows
        elif mode == "artifact" and k == rows - 1:
            rel = -9.97 if name == "D2" else -9.5      # D-036: 0.03 short of the target (D2), or 0.5 (D3)
        else:
            rel = -(target + 0.002) * (k + 1) / (rows - (1 if mode == "artifact" else 0))
        lines.append(f"{k},{rel:.6f},{cl:.8f},{0.008:.8f},{-0.01:.8f}")
    (d / "history.csv").write_text("\n".join(lines) + "\n")
    log = "fake SU2\n"
    if mode in ("target", "artifact"):
        log += "All convergence criteria satisfied.\n"
    log += "Error: SU2 has diverged (NaN detected).\n" if mode == "stop" else "Exit Success (SU2_CFD)\n"
    (d / "solver.log").write_text(log)
    for n in ("flow.vtu", "surface_flow.vtu", "forces_breakdown.dat"):
        shutil.copy2(TINY / n, d / n)
    print(json.dumps({"run": str(d)}))
    # the CLI's codes: 0 converged, 3 unusable (SU2 did not finish), 4 not converged; D2's last row is within
    # D-036's 0.1 orders, so the core calls it converged
    sys.exit(0 if mode == "target" or (mode, name) == ("artifact", "D2") else 3 if mode == "stop" else 4)

if args[:2] == ["solve", "status"]:
    d, case = Path(args[2]), json.loads(Path(opt("--case")).read_text())
    rows = [l.split(",") for l in (d / "history.csv").read_text().splitlines()[1:]]
    log = (d / "solver.log").read_text()
    target, rel = case["solver"]["convergence"]["residualReduction"], [float(r[1]) for r in rows]
    # the core's residual rule: the last row (D-015), or the row before it when SU2 says it stopped at its target (no
    # signal) and the last row lies at most 0.1 orders short of it (D-036); its CL/CD test is not modelled here
    stopped = "All convergence criteria satisfied" in log and "Interrupt signal" not in log
    met = rel[-1] <= -target or (stopped and len(rel) >= 2 and rel[-2] <= -target and rel[-1] <= -target + 0.1)
    if "Exit Success" not in log:
        state = "diverged"
    elif met:
        state = "converged"
    else:
        state = "maxIterations"
    print(json.dumps({"state": state, "iterations": len(rows)}))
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
    W.EVIDENCE, W.PUB, W.TEMP = scratch / "evidence", scratch / "pub", scratch / "temp"
    E, T = W.EVIDENCE, W.TEMP

    t0 = time.time()
    with W.locked():
        code = W.run_all(3, 0.0)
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
          and (E / "meshes/f0125-3/mesh-run.log").read_text().strip().endswith("(fake)"),
          "the mesh Gmsh failed to make is recorded as failed, with its log")
    good = [n for n, r in mrecs.items() if not r["failed"]]
    check(len(good) == 30, f"30 meshes made: {len(good)}")
    ok_files = all(W.sha256(E / "meshes" / n / f) == h for n in good for f, h in mrecs[n]["files"].items())
    check(ok_files and all(mrecs[n]["sha256"] == W.sha256(E / "meshes" / n / "mesh.su2") for n in good),
          "every mesh file in the evidence matches its recorded SHA-256")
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
          "a last row 0.5 orders short: SU2's target, the core's maxIterations (D-036's 0.1 limit)")
    check(json.loads((E / "runs/B1-none/case.snapshot.json").read_text())["solver"]["numerics"]["limiter"] == "none"
          and json.loads((E / "runs/B1-sa/case.snapshot.json").read_text())["solver"]["physics"] == "ransSA",
          "the limiter and RANS runs ran with their settings")

    # the temp folder after the plan
    left = sorted(str(p.relative_to(T)) for p in T.rglob("*") if p.is_file())
    check(left == ["wing.stl"], f"every working folder was deleted after its evidence verified: {left[:5]}")
    check(not (T / "p14-wing.lock").exists(), "the lock is released")

    # the report from this evidence
    doc = W.report()
    lv = doc["studies"]["mesh"]["levels"]
    check(doc["classification_differs"] == ["D3-inv"], f"D3 is classified differently: {doc['classification_differs']}")
    check((lv["Draft"]["CL"]["n"], lv["Balanced"]["CL"]["n"], lv["High"]["CL"]["n"], lv["Fine"]["CL"]["n"]) == (5, 4, 3, 3),
          "the mesh study's N: Draft 5 (D3 by section 10), Balanced 4 (B3 stopped), High 3 (H2's rerun), Fine 3")
    check(doc["studies_literal"]["mesh"]["levels"]["Draft"]["CL"]["n"] == 4, "the literal test leaves Draft 4")
    check(doc["studies"]["farfield"]["f"]["0.125"]["CL"]["n"] == 4, "f 0.125 has 4 (the failed mesh counts as a failure)")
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

    # resuming makes nothing new
    before = {p: p.stat().st_mtime_ns for p in E.rglob("*") if p.is_file() and "wing-report" not in p.name}
    with W.locked():
        code2 = W.run_all(3, 0.0)
    after = {p: p.stat().st_mtime_ns for p in E.rglob("*") if p.is_file() and "wing-report" not in p.name}
    check(code2 == 0 and before == after, "a second `all` changes no evidence and makes nothing")

    # a partial evidence folder is never overwritten; the other chains go on
    bad = E / "runs" / "X"
    W_plan = W.plan
    W.plan = lambda: ([dict(m) for m in W_plan()[0] if m["name"] == "D1"],
                      [dict(r, name="X") for r in W_plan()[1] if r["name"] == "D1-inv"])
    bad.mkdir()
    with W.locked():
        code3 = W.run_all(1, 0.0)
    check(code3 == 1 and bad.exists() and not any(bad.iterdir()), "a partial evidence folder stops its chain, untouched")
    W.plan = W_plan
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
    print(f"{len(fails)} failures of {checks[0]} checks")
    return 1 if fails else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
