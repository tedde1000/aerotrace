#!/usr/bin/python3 -I
"""Limiter study, gate G4 and the inviscid frame test (Documentation/reports/limiter-default.md, section 7 and
section 9, amendments A9, A12, B1, B2): the app's own 3-D case at K 0.05 and at a chosen K, on one kept mesh.

  limiter_g4.py OUTDIR K [K ...]

Meshes Validation/runs/gmsh-dev/wing.stl once (OUTDIR/mesh, kept and reused) with the core's default case at alpha
5 deg (draft preset, the self-test's and D-020's case). For each physics (inviscid, ransSA, ransSST) and each K:
the app's numerics (adaptive CFL) with the cap 4,000 and residual target 14, so the cap decides; solve prepare (auto
reference values through --geometry); VENKAT_LIMITER_COEFF changed in the core's config and no other line; SU2 from
the job; P13's criterion on SU2's own history; C2 from flow.vtu (Cp_t = Cp + |V/V_inf|^2).
The inviscid frame pair (A9, B2): (b) is the inviscid run above; (r) is the kept mesh turned 5 deg nose-up about Y
around the origin, the flow along X, manual reference values copied from (b)'s snapshot.
Works in the temp folder (`$(getconf DARWIN_USER_TEMP_DIR)aerotrace-limiter-g4`): the CLI cannot open files in the
workspace until the user's DeepGuard rule exists (NEXT_SESSION item 21), as for P13's driver. Copies each run's
evidence to OUTDIR/<run>/ and writes OUTDIR/g4.json and g4.md over every run found. Never overwrites a run.
Standard library only; run with Apple's /usr/bin/python3.
"""
import importlib.util, json, math, os, shutil, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "Scripts/aerotrace.sh"
WING = ROOT / "Validation/runs/gmsh-dev/wing.stl"
PHYSICS = ("inviscid", "ransSA", "ransSST")
ALPHA, CAP, TARGET = 5.0, 4000, 14.0
_spec = importlib.util.spec_from_file_location("p13", ROOT / "Validation/tools/p13_naca0012.py")
P13 = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(P13)
WORK = P13.TEMP.parent / "aerotrace-limiter-g4"
KEEP = ["case.snapshot.json", "config.cfg", "config.core.cfg", "solver.log", "history.csv", "forces_breakdown.dat",
        "surface_flow.vtu", "flow.vtu", "run-inputs.json", "job.json", "status.json", "g4-run.json"]

def sh(args, log=None):
    cmd = ["/bin/bash", "-c", 'source "$0/Scripts/env.sh" >/dev/null 2>&1; exec "$@"', str(ROOT)] + [str(a) for a in args]
    if log is None:
        return subprocess.run(cmd, capture_output=True, text=True)
    with open(log, "w") as out:
        return subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT)

def turn_mesh_about_y(src, dst, deg):
    """Every node turned `deg` nose-up about Y around the origin (the nose is at -X): x' = x cos + z sin,
    z' = -x sin + z cos. The node order and every other line kept. Returns the points turned."""
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    lines = open(src).read().splitlines(keepends=True)
    out, i, n_rot = [], 0, 0
    while i < len(lines):
        out.append(lines[i])
        if lines[i].startswith("NPOIN="):
            n = int(lines[i].split("=")[1].split()[0])
            for k in range(1, n + 1):
                f = lines[i + k].split()
                x, y, z = float(f[0]), float(f[1]), float(f[2])
                out.append(" ".join([repr(x * ca + z * sa), repr(y), repr(-x * sa + z * ca)] + f[3:]) + "\n")
                n_rot += 1
            i += n
        i += 1
    open(dst, "w").write("".join(out))
    return n_rot

def run_one(out, name, case_path, mesh_path, k, geometry=True):
    if (out / name).exists():
        sys.exit(f"g4: {out / name} exists; runs are never overwritten")
    rundir = WORK / f"{name}-{time.strftime('%Y%m%dT%H%M%S')}"
    args = [CLI, "solve", "prepare", "--case", case_path, "--mesh", mesh_path, "--dir", rundir]
    if geometry:
        args += ["--geometry", WORK / "wing.stl"]
    prep = sh(args)
    if prep.returncode != 0:
        sys.exit(f"g4: solve prepare failed for {name}: {prep.stdout}{prep.stderr}")
    job = json.loads(prep.stdout)
    (rundir / "job.json").write_text(prep.stdout)
    cfg = rundir / "config.cfg"
    shutil.copy2(cfg, rundir / "config.core.cfg")
    lines = cfg.read_text().splitlines(keepends=True)
    hits = [i for i, l in enumerate(lines) if l.startswith("VENKAT_LIMITER_COEFF=")]
    if len(hits) != 1:
        sys.exit("g4: VENKAT_LIMITER_COEFF not found exactly once in the core's config")
    lines[hits[0]] = f"VENKAT_LIMITER_COEFF= {k!r}\n"
    cfg.write_text("".join(lines))
    old, new = (rundir / "config.core.cfg").read_text().splitlines(), cfg.read_text().splitlines()
    changed = [i for i, (a, b) in enumerate(zip(old, new)) if a != b]
    if not set(changed) <= {hits[0]} or len(old) != len(new):
        sys.exit(f"g4: the config changed outside VENKAT_LIMITER_COEFF: {changed}")
    env = dict(os.environ, **job.get("environment", {}))
    argv = [job.get("executable") or job.get("program")] + job.get("arguments", [])
    t0 = time.time()
    with open(Path(job["workingDirectory"]) / job.get("log", "solver.log"), "w") as logf:
        code = subprocess.run(argv, cwd=job["workingDirectory"], env=env, stdout=logf,
                              stderr=subprocess.STDOUT).returncode
    seconds = round(time.time() - t0, 1)
    snap = rundir / "case.snapshot.json"
    (rundir / "status.json").write_text(sh([CLI, "solve", "status", rundir, "--case", snap]).stdout)
    meta = {"name": name, "K": k, "exit": code, "seconds": seconds, "changed_lines": [new[i].strip() for i in changed],
            "mesh": str(mesh_path), "mesh_sha256": P13.sha256(mesh_path)}
    meta["workdir"] = str(rundir)
    (rundir / "g4-run.json").write_text(json.dumps(meta, indent=2) + "\n")
    (out / name).mkdir(parents=True)
    for f in KEEP:
        if (rundir / f).exists():
            shutil.copy2(rundir / f, out / name / f)
    print(f"g4: {name}: SU2 exit {code} in {seconds} s; evidence in {out / name}", flush=True)

def judge(d):
    meta = json.loads((d / "g4-run.json").read_text())
    snap = json.loads((d / "case.snapshot.json").read_text())
    log = (d / "solver.log").read_text(errors="replace") if (d / "solver.log").exists() else ""
    hist = P13.read_history(d / "history.csv") if (d / "history.csv").exists() else []
    last = hist[-1] if hist else {}
    finite = bool(hist) and all(math.isfinite(v) for v in last.values())
    r = {"run": d.name, "physics": snap["solver"]["physics"], "K": meta["K"], "frame": "r" if d.name.endswith("-r") or "-r-" in d.name else "b",
         "exit": meta["exit"], "seconds": meta["seconds"], "rows": len(hist), "mesh_sha256": meta["mesh_sha256"]}
    if "SU2 has diverged" in log or (hist and not finite):
        r["status"] = "DIVERGED"
    elif "Exit Success (SU2_CFD)" not in log:
        r["status"] = "INTERRUPTED"
    else:
        crit = P13.p13_criterion(hist)
        r["p13_convergence"] = crit
        r["status"] = "pass" if crit["pass"] else "NOT converged"
        xy, cells, f = P13.read_vtu(d / "flow.vtu")
        cp, _ = f["Pressure_Coefficient"]
        v, nv = f["Velocity"]
        cpt = [cp[i] + sum(v[nv * i + j] ** 2 for j in range(nv)) for i in range(len(cp))]
        r["c2"] = {"nodes": len(cpt), "max_excess": max(cpt) - 1.0, "above_1.05": sum(1 for c in cpt if c > 1.05)}
        if crit["pass"]:
            r["cl"], r["cd"] = last["CL"], last["CD"]
    return r

def summarise(out):
    rows = [judge(d) for d in sorted(p for p in out.iterdir() if (p / "g4-run.json").exists())]
    def find(physics, k, frame="b"):
        c = [r for r in rows if r["physics"] == physics and abs(r["K"] - k) < 1e-12 and r["frame"] == frame]
        return c[-1] if c else None
    gates, frames = {}, {}
    ks = sorted({r["K"] for r in rows})
    for p in PHYSICS:
        base = find(p, 0.05)
        for k in ks:
            if k == 0.05 or not find(p, k):
                continue
            r = find(p, k)
            if not base or base["status"] != "pass":
                gates[f"{p} K={k!r}"] = {"result": "not evaluable: the 0.05 baseline did not pass P13's criterion "
                                                   "(this physics keeps 0.05, amendment A12)"}
                continue
            c2 = None
            if "c2" in r:
                lim_max = max(2 * base["c2"]["max_excess"], 0.05)
                lim_n = max(2 * base["c2"]["above_1.05"], 0.001 * r["c2"]["nodes"])
                c2 = r["c2"]["max_excess"] <= lim_max and r["c2"]["above_1.05"] <= lim_n
            ok = r["status"] == "pass" and bool(c2)
            g = {"result": "pass" if ok else "FAIL", "status": r["status"], "c2_pass": c2}
            if r["status"] == "pass":
                g.update({"dcl_vs_0.05": r["cl"] - base["cl"], "dcd_counts_vs_0.05": 1e4 * (r["cd"] - base["cd"])})
            gates[f"{p} K={k!r}"] = g
    for k in ks:
        b, rr = find("inviscid", k, "b"), find("inviscid", k, "r")
        if not (b and rr):
            continue
        f = {"b": b["run"], "r": rr["run"], "statuses": [b["status"], rr["status"]]}
        if b["status"] == "pass" and rr["status"] == "pass":
            f.update({"fd_cl": abs(b["cl"] - rr["cl"]) / abs(b["cl"]), "fd_cd": abs(b["cd"] - rr["cd"]) / abs(b["cd"]),
                      "dcl": b["cl"] - rr["cl"], "dcd_counts": 1e4 * (b["cd"] - rr["cd"])})
        frames[f"K={k!r}"] = f
    base_f = frames.get("K=0.05", {})
    for key, f in frames.items():
        if key != "K=0.05" and "fd_cl" in f and "fd_cl" in base_f:
            f["benefit"] = f["fd_cl"] <= base_f["fd_cl"] / 5 and f["fd_cd"] <= base_f["fd_cd"] / 5
    doc = {"registration": "Documentation/reports/limiter-default.md: section 7 and amendments A9, A12, B1, B2",
           "cap": CAP, "target": TARGET, "alpha": ALPHA, "runs": rows, "g4": gates, "inviscid_frame": frames}
    (out / "g4.json").write_text(json.dumps(doc, indent=2, default=str) + "\n")
    f = lambda v, n: "–" if v is None else f"{v:.{n}f}"
    L = ["# Limiter study: G4 and the inviscid frame test (the app's 3-D case)", "",
         "Tracer wing (`Validation/runs/gmsh-dev/wing.stl`), the core's default case at α 5°, draft preset, one kept",
         f"mesh; the app's numerics with the cap {CAP} and target {TARGET:g}; P13's criterion; K in `VENKAT_LIMITER_COEFF`",
         "only. Values only for runs the criterion accepts.", "",
         "| Run | Physics | Frame | K | Status | Rows | CL | CD | max Cp_t − 1 | nodes > 1.05 | Seconds |",
         "|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        c2 = r.get("c2") or {}
        L.append(f"| {r['run']} | {r['physics']} | {r['frame']} | {r['K']} | {r['status']} | {r['rows']} | "
                 f"{f(r.get('cl'), 6)} | {f(r.get('cd'), 7)} | {f(c2.get('max_excess'), 4)} | {c2.get('above_1.05', '–')} | "
                 f"{r['seconds']} |")
    L += ["", "## G4", ""] + [f"- **{k}:** {v}" for k, v in gates.items()]
    L += ["", "## Inviscid frame pair (A9)", ""] + [f"- **{k}:** {v}" for k, v in frames.items()]
    (out / "g4.md").write_text("\n".join(L) + "\n")
    print(f"g4: summary of {len(rows)} run(s) in {out / 'g4.md'}")

def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    out = Path(argv[0]).resolve()
    ks = [float(k) for k in argv[1:]]
    if any(not (math.isfinite(k) and k > 0) for k in ks):
        sys.exit("g4: every K must be a finite number above 0")
    out.mkdir(parents=True, exist_ok=True)
    WORK.mkdir(parents=True, exist_ok=True)
    if not (WORK / "wing.stl").exists():
        shutil.copy2(WING, WORK / "wing.stl")
    for p in PHYSICS:
        path = WORK / f"case-{p}.json"
        if not path.exists():
            case = json.loads(sh([CLI, "case", "default"]).stdout)
            case["flow"]["alphaDeg"] = ALPHA
            case["solver"]["physics"] = p
            case["solver"]["iterations"] = CAP
            case["solver"]["convergence"]["residualReduction"] = TARGET
            path.write_text(json.dumps(case, indent=2) + "\n")
            shutil.copy2(path, out / path.name)
    if not (WORK / "mesh/mesh.su2").exists():
        r = sh([CLI, "mesh", "run", WORK / "wing.stl", "--case", WORK / "case-inviscid.json", "--dir", WORK / "mesh"],
               log=out / "mesh-run.log")
        if r.returncode != 0:
            sys.exit(f"g4: mesh run failed (see {out / 'mesh-run.log'})")
        (out / "mesh").mkdir(exist_ok=True)
        for f in ("mesh.su2", "mesh-inputs.json", "gmsh.log"):
            if (WORK / "mesh" / f).exists():
                shutil.copy2(WORK / "mesh" / f, out / "mesh" / f)
    for k in ks:
        for p in PHYSICS:
            run_one(out, f"{p}-K{k!r}", WORK / f"case-{p}.json", WORK / "mesh/mesh.su2", k)
        # (r) of the inviscid frame pair: (b)'s snapshot with alpha 0 and manual reference values.
        mesh_r = WORK / "mesh-r/mesh.su2"
        if not mesh_r.exists():
            mesh_r.parent.mkdir(exist_ok=True)
            turn_mesh_about_y(WORK / "mesh/mesh.su2", mesh_r, ALPHA)
        case_r = WORK / f"case-inviscid-r-K{k!r}.json"
        snap = json.loads((out / f"inviscid-K{k!r}/case.snapshot.json").read_text())
        snap["flow"]["alphaDeg"] = 0.0
        snap["reference"]["mode"] = "manual"
        case_r.write_text(json.dumps(snap, indent=2) + "\n")
        shutil.copy2(case_r, out / case_r.name)
        run_one(out, f"inviscid-r-K{k!r}", case_r, mesh_r, k, geometry=False)
    summarise(out)

if __name__ == "__main__":
    main(sys.argv[1:])
