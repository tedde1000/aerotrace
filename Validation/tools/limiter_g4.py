#!/usr/bin/python3 -I
"""Limiter study, gate G4 (Documentation/reports/limiter-default.md, section 7): the app's own 3-D cases at K 0.05
and at the chosen K, from scratch, on one kept mesh, with the app's default targets and iteration limits.

  limiter_g4.py OUTDIR K [K ...]

Meshes Validation/runs/gmsh-dev/wing.stl once (OUTDIR/mesh, kept and reused when it exists) with the core's default
case at alpha 5 deg (draft preset, the self-test's and D-020's case). Then, for each physics (inviscid, the app's
default, and ransSA through the core's RANS path) and each K:
  solve prepare (auto reference values through --geometry), VENKAT_LIMITER_COEFF changed in the core's config and no
  other line, SU2 from the job, the core's verdict (solve status) and SU2's forces (solve forces), both read with the
  run's own case snapshot.
Writes OUTDIR/<physics>-K<k>/ per run and OUTDIR/g4.json and g4.md over every run found. Never overwrites a run.

G4 passes for a physics when K reaches the core's "converged" verdict wherever 0.05 does, and, for inviscid, K's CL
lies in D-020's band. Standard library only; run with Apple's /usr/bin/python3.
"""
import json, os, shutil, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "Scripts/aerotrace.sh"
WING = ROOT / "Validation/runs/gmsh-dev/wing.stl"
BAND = (0.268, 0.327)  # D-020: a fresh draft mesh's CL at alpha 5 within 10 % of 0.2975 (V-2)
PHYSICS = ("inviscid", "ransSA")

def sh(args, log=None):
    cmd = ["/bin/bash", "-c", 'source "$0/Scripts/env.sh" >/dev/null 2>&1; exec "$@"', str(ROOT)] + [str(a) for a in args]
    if log is None:
        return subprocess.run(cmd, capture_output=True, text=True)
    with open(log, "w") as out:
        return subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT)

def run_one(out, physics, k):
    rundir = out / f"{physics}-K{k!r}"
    if rundir.exists():
        sys.exit(f"g4: {rundir} exists; runs are never overwritten")
    case = out / f"case-{physics}.json"
    prep = sh([CLI, "solve", "prepare", "--case", case, "--mesh", out / "mesh/mesh.su2", "--dir", rundir,
               "--geometry", out / "wing.stl"])
    if prep.returncode != 0:
        sys.exit(f"g4: solve prepare failed for {rundir.name}: {prep.stdout}{prep.stderr}")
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
    status = sh([CLI, "solve", "status", rundir, "--case", snap])
    forces = sh([CLI, "solve", "forces", rundir, "--case", snap])
    (rundir / "status.json").write_text(status.stdout)
    (rundir / "forces.json").write_text(forces.stdout)
    meta = {"physics": physics, "K": k, "exit": code, "seconds": seconds,
            "changed_lines": [new[i].strip() for i in changed]}
    (rundir / "g4-run.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(f"g4: {rundir.name}: SU2 exit {code} in {seconds} s", flush=True)

def summarise(out):
    rows = []
    for d in sorted(p for p in out.iterdir() if (p / "g4-run.json").exists()):
        meta = json.loads((d / "g4-run.json").read_text())
        st = json.loads((d / "status.json").read_text() or "{}")
        fo = json.loads((d / "forces.json").read_text() or "{}")
        coef = fo.get("coefficients", {})
        rows.append({"run": d.name, "physics": meta["physics"], "K": meta["K"], "exit": meta["exit"],
                     "seconds": meta["seconds"], "state": st.get("state"), "iterations": st.get("iterations"),
                     "residualDrop": st.get("residualDrop"),
                     "cl": (coef.get("cl") or {}).get("total"), "cd": (coef.get("cd") or {}).get("total")})
    gates = {}
    for p in PHYSICS:
        base = [r for r in rows if r["physics"] == p and r["K"] == 0.05]
        for r in rows:
            if r["physics"] != p or r["K"] == 0.05:
                continue
            ok = not base or base[0]["state"] != "converged" or r["state"] == "converged"
            if p == "inviscid":
                ok = ok and r["cl"] is not None and BAND[0] <= r["cl"] <= BAND[1]
            gates[f"{p} K={r['K']!r}"] = {"pass": ok, "baseline_state": base[0]["state"] if base else None,
                                          "state": r["state"], "cl": r["cl"]}
    doc = {"registration": "Documentation/reports/limiter-default.md, section 7 (G4)", "band_inviscid_cl": BAND,
           "runs": rows, "g4": gates}
    (out / "g4.json").write_text(json.dumps(doc, indent=2) + "\n")
    L = ["# Limiter study: G4, the app's 3-D cases", "",
         "Tracer wing (`Validation/runs/gmsh-dev/wing.stl`), the core's default case at α 5°, draft preset, one kept",
         "mesh; the app's default targets and iteration limit; K changed in `VENKAT_LIMITER_COEFF` only.", "",
         "| Run | Physics | K | SU2 exit | Verdict | Iterations | Residual drop | CL | CD | Seconds |",
         "|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        f = lambda v, n: "–" if v is None else f"{v:.{n}f}"
        L.append(f"| {r['run']} | {r['physics']} | {r['K']} | {r['exit']} | {r['state']} | {r['iterations']} | "
                 f"{f(r['residualDrop'], 2)} | {f(r['cl'], 5)} | {f(r['cd'], 5)} | {r['seconds']} |")
    L += ["", f"Inviscid CL band (D-020): {BAND[0]}-{BAND[1]}.", ""]
    for key, g in gates.items():
        L.append(f"- **{key}: {'pass' if g['pass'] else 'FAIL'}** (0.05: {g['baseline_state']}; K: {g['state']}; "
                 f"CL {g['cl']})")
    (out / "g4.md").write_text("\n".join(L) + "\n")
    print(f"g4: summary of {len(rows)} run(s) in {out / 'g4.md'}")

def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    out = Path(argv[0]).resolve()
    ks = [float(k) for k in argv[1:]]
    out.mkdir(parents=True, exist_ok=True)
    if not (out / "wing.stl").exists():
        shutil.copy2(WING, out / "wing.stl")
    for p in PHYSICS:
        path = out / f"case-{p}.json"
        if not path.exists():
            case = json.loads(sh([CLI, "case", "default"]).stdout)
            case["flow"]["alphaDeg"] = 5.0
            case["solver"]["physics"] = p
            path.write_text(json.dumps(case, indent=2) + "\n")
    if not (out / "mesh/mesh.su2").exists():
        r = sh([CLI, "mesh", "run", out / "wing.stl", "--case", out / "case-inviscid.json", "--dir", out / "mesh"],
               log=out / "mesh-run.log")
        if r.returncode != 0:
            sys.exit(f"g4: mesh run failed (see {out / 'mesh-run.log'})")
    for p in PHYSICS:
        for k in ks:
            run_one(out, p, k)
    summarise(out)

if __name__ == "__main__":
    main(sys.argv[1:])
