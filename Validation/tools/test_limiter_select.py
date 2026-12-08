#!/usr/bin/python3 -I
"""Tests of the limiter study's `select` and `study` (Validation/tools/p13_naca0012.py) on fabricated run folders,
written before either reads a real run (Documentation/reports/limiter-default.md, section 9, amendment A).

  test_limiter_select.py SCRATCH_DIR

Each scenario builds run folders with synthetic histories (CL and CD given, CFx and CFy consistent with the flow's
angle), the registered meshes' hashes, and V-7's real L1 wall and volume files for C1 and C2. V-7's own runs are read
from the real evidence folder, as `select` does. Nothing in the repository is written: STUDY_PUB points into
SCRATCH_DIR. Standard library only; exits 1 on the first failure.
"""
import importlib.util, json, math, shutil, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("p13", ROOT / "Validation/tools/p13_naca0012.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
V7 = m.EVIDENCE / "L1-a10-xcheck"
V7_VOLUME = ROOT / "Validation/runs/limiter-study-2026-12-08/v7-volume/L1-a10-xcheck/flow.vtu"
FLOW = {"b": 10.0, "r": 0.0, "t-35": 45.0, "t90": -80.0}
CAPS = {("L1", 10.0): 30000, ("L2", 10.0): 30000, ("L3", 10.0): 60000}

def make_run(folder, name, frame, k, cl, cd, *, level="L1", alpha=10.0, cap=None, state="pass", cfl_adapt="NO",
             rows=3500, mesh_sha=None, last_row=None):
    d = folder / name
    d.mkdir(parents=True)
    variant = frame[0]
    cap = cap or CAPS[(level, alpha)]
    theta = math.radians(FLOW[frame])
    s = m.SPEED
    if frame == "t90":
        u, v = s * math.sin(math.radians(10)), -s * math.cos(math.radians(10))
    elif frame == "r":
        u, v = s, 0.0
    else:
        u, v = s * math.cos(theta), s * math.sin(theta)
    sha = mesh_sha or m.REGISTERED_MESH[level]
    mesh = {"level": level, "NELEM": 1, "sha256": sha if variant == "b" else "turned"}
    if variant != "b":
        mesh["unrotated_sha256"] = sha
    (d / "mesh.json").write_text(json.dumps(mesh))
    run = {"name": name, "level": level, "alpha_deg": alpha, "crosscheck": variant == "b", "variant": variant,
           "venkat_coeff": k, "iterations_limit": cap, "turn_deg": {"t-35": -35.0, "t90": 90.0}.get(frame), "seconds": 1}
    (d / "run.json").write_text(json.dumps(run))
    (d / "config.cfg").write_text(f"SLOPE_LIMITER_FLOW= VENKATAKRISHNAN\nVENKAT_LIMITER_COEFF= {k!r}\nCFL_NUMBER= 10\n"
                                  f"CFL_ADAPT= {cfl_adapt}\nINC_VELOCITY_INIT= ( {u!r}, {v!r}, 0 )\n")
    log = {"pass": "Exit Success (SU2_CFD)\n", "drift": "Exit Success (SU2_CFD)\n",
           "diverged": "SU2 has diverged (Residual > 10^20 detected).\n", "interrupted": "iteration 1200\n"}[state]
    (d / "solver.log").write_text(log)
    cols = ["Time_Iter", "Outer_Iter", "Inner_Iter", "Time(sec)", "rms[P]", "rms[U]", "rms[V]", "CD", "CL", "CFx", "CFy", "relrms[P]"]
    lines = [",".join(f'"{c}"' for c in cols)]
    for i in range(rows):
        c_l = cl + (1e-4 * i / rows if state == "drift" else 0.0)
        cfx, cfy = cd * math.cos(theta) - c_l * math.sin(theta), cd * math.sin(theta) + c_l * math.cos(theta)
        vals = [0, 0, i, 0.1, -9.0, -9.5, -9.7, cd, c_l, cfx, cfy, -6.0]
        if last_row and i == rows - 1:
            vals = [0, 0, i, 0.1, last_row["rms[P]"], last_row["rms[U]"], last_row["rms[V]"], cd, c_l, cfx, cfy, -6.0]
        if state == "diverged" and i == rows - 1:
            vals[7] = float("nan")
        lines.append(",".join(repr(float(x)) for x in vals))
    (d / "history.csv").write_text("\n".join(lines) + "\n")
    if state != "interrupted":
        (d / "forces_breakdown.dat").write_text(f"Total CD:  {cd!r} | Pressure ( 50%):  {cd / 2!r} | Friction ( 50%):  "
                                                 f"{cd / 2!r} | Momentum (  0%):  0.0\n")
    shutil.copy2(V7 / "surface_flow.vtu", d / "surface_flow.vtu")
    shutil.copy2(V7_VOLUME, d / "flow.vtu")
    return d

def base_005(folder):
    make_run(folder, "b-0.05", "b", 0.05, 1.066851, 0.0139)
    make_run(folder, "r-0.05", "r", 0.05, 1.022618, 0.0083293)
    make_run(folder, "t-0.05", "t-35", 0.05, 1.05, 0.0120)

def trio(folder, k, cl, cd, dcl, dcd, tag=""):
    make_run(folder, f"b-{k}{tag}", "b", k, cl, cd)
    make_run(folder, f"r-{k}{tag}", "r", k, cl - dcl, cd - dcd)
    make_run(folder, f"t-{k}{tag}", "t-35", k, cl - dcl / 2, cd - dcd / 2)

def decide(folder):
    m.select(folder)
    return json.loads((folder / "selection.json").read_text())["decision"]

FAIL = []
def check(name, cond, info):
    print(("ok   " if cond else "FAIL ") + name + ("" if cond else f": {info}"))
    if not cond:
        FAIL.append(name)

def main(scratch):
    scratch = Path(scratch).resolve()
    shutil.rmtree(scratch, ignore_errors=True)
    scratch.mkdir(parents=True)
    m.STUDY_PUB = scratch / "pub"

    f = scratch / "one-removes"; base_005(f)
    trio(f, 0.1, 1.07, 0.0130, 0.010, 0.0010)        # FD_CL 0.93 % > 0.83 %: does not qualify
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002)    # removed
    trio(f, 1.0, 1.073, 0.01240, 0.0001, 0.00001)    # removed
    d = decide(f)
    check("one removes: the smallest removing K, 0.3", d.get("decision") == 0.3, d)
    check("one removes: bisection 0.17 requested", "0.17" in d.get("next", ""), d)

    f = scratch / "bisection-replaces"; base_005(f)
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002); trio(f, 1.0, 1.073, 0.01240, 0.0001, 0.00001)
    trio(f, 0.17, 1.071, 0.01255, 0.0003, 0.00003)
    d = decide(f)
    check("bisection removing replaces 0.3", d.get("decision") == 0.17 and d["bisection"]["replaces"], d)

    f = scratch / "bisection-keeps"; base_005(f)
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002); trio(f, 1.0, 1.073, 0.01240, 0.0001, 0.00001)
    trio(f, 0.17, 1.071, 0.01255, 0.004, 0.0002)     # qualifies but does not remove
    d = decide(f)
    check("bisection not removing keeps 0.3", d.get("decision") == 0.3 and not d["bisection"]["replaces"], d)

    f = scratch / "none-qualify"; base_005(f)
    for k in (0.1, 0.3, 1.0):
        trio(f, k, 1.07, 0.0130, 0.02, 0.003)
    d = decide(f)
    check("none qualify: keep 0.05 and the 15-deg study at 0.05", d.get("decision") == "keep 0.05" and "0.05 15" in d.get("next", ""), d)

    f = scratch / "smallest-S-near"; base_005(f)
    trio(f, 0.3, 1.07, 0.0130, 0.0060, 0.00060)      # S = max(0.0060/1.07/0.04146, 6/130/0.4007) = 0.135
    trio(f, 1.0, 1.07, 0.0130, 0.0050, 0.00050)      # S = 0.113: within 0.05 of it, so 0.3
    d = decide(f)
    check("S within 0.05: the smaller K, 0.3", d.get("decision") == 0.3 and d.get("test") == "smallest S", d)

    f = scratch / "smallest-S-far"; base_005(f)
    trio(f, 0.3, 1.07, 0.0130, 0.0080, 0.00080)      # S about 0.18
    trio(f, 1.0, 1.07, 0.0130, 0.0020, 0.00020)      # S about 0.045
    d = decide(f)
    check("S apart: the smallest S, 1.0", d.get("decision") == 1.0, d)

    f = scratch / "diverged"; base_005(f)
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002)
    make_run(f, "b-1.0", "b", 1.0, 1.073, 0.0124); make_run(f, "r-1.0", "r", 1.0, 1.073, 0.0124, state="diverged")
    make_run(f, "t-1.0", "t-35", 1.0, 1.073, 0.0124)
    d = decide(f)
    sel = json.loads((f / "selection.json").read_text())
    check("diverged: 1.0 not evaluated, 0.3 chosen", d.get("decision") == 0.3
          and not sel["frame_differences"]["1.0"]["evaluated"], sel["frame_differences"].get("1.0"))

    f = scratch / "setup"; base_005(f)
    make_run(f, "b-0.3", "b", 0.3, 1.072, 0.0125, cfl_adapt="YES"); make_run(f, "r-0.3", "r", 0.3, 1.0718, 0.01248)
    make_run(f, "t-0.3", "t-35", 0.3, 1.0719, 0.01249)
    make_run(f, "b-1.0", "b", 1.0, 1.073, 0.0124, mesh_sha="0" * 64); make_run(f, "r-1.0", "r", 1.0, 1.0729, 0.01239)
    make_run(f, "t-1.0", "t-35", 1.0, 1.07295, 0.012395)
    d = decide(f)
    sel = json.loads((f / "selection.json").read_text())
    why3, why1 = " ".join(sel["frame_differences"]["0.3"].get("why", [])), " ".join(sel["frame_differences"]["1.0"].get("why", []))
    check("set-up differs: no K evaluated, keep 0.05", d.get("decision") == "keep 0.05" and "CFL_ADAPT" in why3
          and "registered mesh" in why1, (d, why3, why1))

    f = scratch / "rerun"; base_005(f)
    make_run(f, "b-0.3", "b", 0.3, 1.072, 0.0125); make_run(f, "t-0.3", "t-35", 0.3, 1.0719, 0.01249)
    make_run(f, "r-0.3", "r", 0.3, 1.0718, 0.01248, state="drift")
    make_run(f, "r-0.3-60k", "r", 0.3, 1.0718, 0.01248, cap=60000)
    d = decide(f)
    check("rerun at twice the cap after a miss is used", d.get("decision") == 0.3, d)
    make_run(f, "r-0.3-120k", "r", 0.3, 1.0718, 0.01248, cap=120000)
    d = decide(f)
    sel = json.loads((f / "selection.json").read_text())
    check("a third attempt breaks the rule: no figures", d.get("decision") == "keep 0.05"
          and "rerun rule broken" in " ".join(sel["frame_differences"]["0.3"].get("why", [])), sel["frame_differences"]["0.3"])

    f = scratch / "rerun-after-pass"; base_005(f)
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002)
    make_run(f, "r-0.3-60k", "r", 0.3, 1.0, 0.012, cap=60000)
    d = decide(f)
    check("a rerun after a pass breaks the rule", d.get("decision") == "keep 0.05", d)

    f = scratch / "interrupted"; base_005(f)
    make_run(f, "b-0.3", "b", 0.3, 1.072, 0.0125); make_run(f, "r-0.3", "r", 0.3, 1.0718, 0.01248)
    make_run(f, "t-0.3-a", "t-35", 0.3, 1.0, 0.01, state="interrupted")
    make_run(f, "t-0.3-b", "t-35", 0.3, 1.0719, 0.01249)
    d = decide(f)
    check("an interrupted attempt does not count; its same-cap rerun is used", d.get("decision") == 0.3, d)

    f = scratch / "q90"; base_005(f)
    ref = m.read_history(V7 / "history.csv")[-1]
    make_run(f, "q90-pass", "t90", 0.05, ref["CL"], ref["CD"],
             last_row={"rms[P]": ref["rms[P]"], "rms[U]": ref["rms[V]"], "rms[V]": ref["rms[U]"]})
    m.select(f)
    q = json.loads((f / "selection.json").read_text())["checks"]["q90"]
    check("q90 equal to L1-a10-xcheck passes", q.get("evaluated") and q.get("pass"), q)
    g = scratch / "q90-fail"; base_005(g)
    make_run(g, "q90-fail", "t90", 0.05, ref["CL"] + 1e-4, ref["CD"],
             last_row={"rms[P]": ref["rms[P]"], "rms[U]": ref["rms[V]"], "rms[V]": ref["rms[U]"]})
    m.select(g)
    q = json.loads((g / "selection.json").read_text())["checks"]["q90"]
    check("q90 off by 1e-4 in CL fails", q.get("evaluated") and not q.get("pass"), q)

    f = scratch / "study-g3"; base_005(f)
    trio(f, 0.3, 1.072, 0.01250, 0.0002, 0.00002)
    make_run(f, "b-0.3-L2", "b", 0.3, 1.0755, 0.012200, level="L2")
    make_run(f, "b-0.3-L3", "b", 0.3, 1.0762, 0.012080, level="L3")
    m.study(f)
    doc = json.loads((f / "study.json").read_text())
    g3 = doc["g3"].get("K=0.3", {})
    check("study runs and evaluates G3 against V-7's L2 and L3", g3.get("evaluated") is True, g3)
    shown = [e for e in doc["runs"] if e["status"] != "pass" and e.get("cl") is not None]
    check("study prints no value for a run the criterion did not accept", not shown, shown)

    print(f"\n{len(FAIL)} failure(s)")
    sys.exit(1 if FAIL else 0)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/private/tmp/limiter-select-tests")
