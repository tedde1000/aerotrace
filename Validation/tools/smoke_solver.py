"""Solver half of the C API integration (session 10, 2026-11-17).

Drives the chain the way a host would, through libAeroCore.dylib with ctypes, on the tracer wing:
  load -> validate -> aero_meshing_prepare -> Gmsh job -> aero_meshing_report_json
  -> aero_solver_prepare -> SU2 job, polled with aero_solver_history_json and aero_solver_status_json
     while it runs -> aero_solver_status_json, aero_solver_forces_json
then the glue's error paths. Jobs are run exactly as aerocore.h describes: executable + arguments in
workingDirectory, environment added, stdout+stderr captured into the job's "log".

Run with Apple's Python:   /usr/bin/python3 -I smoke_solver.py WORK OUT [ALPHA_DEG]
WORK must be on the internal disk: F-Secure DeepGuard blocks SU2 (built here) on the T7 (D-012, D-023).
OUT (on the T7) receives copies of the inputs and outputs and summary.json.
"""
import csv, ctypes, json, os, re, shutil, subprocess, sys, time

R = "/Users/theodor/T7/aerotrace"
WORK, OUT = (os.path.abspath(a) for a in sys.argv[1:3])
ALPHA = float(sys.argv[3]) if len(sys.argv) > 3 else 5.0
TRACER_CL = 0.3052            # tracer bullet, 195k cells, recipe box (PROJECT_STATE.md)
V1_CL = (0.308, 0.318)        # V-1 mesh study, 196k to 3.45M cells (VALIDATION.md)
os.makedirs(WORK, exist_ok=True)
os.makedirs(OUT, exist_ok=True)

P, S = ctypes.c_void_p, ctypes.c_char_p
PP = ctypes.POINTER(P)
lib = ctypes.CDLL(R + "/Build/core/install/lib/libAeroCore.dylib")
lib.aero_last_error.argtypes, lib.aero_last_error.restype = [], S
lib.aero_string_free.argtypes, lib.aero_string_free.restype = [P], None
lib.aero_geometry_release.argtypes, lib.aero_geometry_release.restype = [P], None
for name, args in {
    "aero_case_default_json": [PP],
    "aero_geometry_load": [S, S, PP],
    "aero_geometry_validate_json": [P, PP],
    "aero_domain_json": [P, S, PP],
    "aero_meshing_prepare": [P, S, S, S, PP],
    "aero_meshing_report_json": [S, PP],
    "aero_solver_prepare": [S, S, S, S, PP],
    "aero_solver_history_json": [S, ctypes.c_int64, PP],
    "aero_solver_status_json": [S, S, PP],
    "aero_solver_forces_json": [S, S, PP],
}.items():
    fn = getattr(lib, name)
    fn.argtypes, fn.restype = args, ctypes.c_int

CODE = {0: "OK", 1: "INVALID_ARGUMENT", 2: "INVALID_JSON", 3: "INVALID_CASE", 4: "IO", 5: "FORMAT",
        6: "UNSUPPORTED", 7: "GEOMETRY", 8: "NOT_FOUND", 9: "OUT_OF_MEMORY", 99: "INTERNAL"}
summary = {"alphaDeg": ALPHA, "work": WORK}


def call(fn, *args, out=True):
    """fn(*args, &result) -> (code, parsed JSON on success, error text on failure)."""
    result = P()
    code = fn(*args, ctypes.byref(result) if out else None)
    if code != 0:
        note = ""
        if result.value is not None:   # the contract gives no output on failure
            note = " [OUTPUT SET ON FAILURE]"
            lib.aero_string_free(result)
        return code, lib.aero_last_error().decode() + note
    text = ctypes.cast(result, S).value.decode()
    lib.aero_string_free(result)
    return code, json.loads(text)


def ok(fn, *args):
    code, value = call(fn, *args)
    if code != 0:
        sys.exit(f"{fn.__name__}: {CODE.get(code, code)}: {value}")
    return value


def load(path):
    g = P()
    code = lib.aero_geometry_load(path.encode(), None, ctypes.byref(g))
    return code, (g if code == 0 else lib.aero_last_error().decode())


def run_job(job, poll=None):
    """Runs a job spec as aerocore.h describes; returns (exit code, seconds)."""
    env = dict(os.environ)
    env.update(job["environment"])
    start = time.time()
    with open(os.path.join(job["workingDirectory"], job["log"]), "wb") as log:
        proc = subprocess.Popen([job["executable"], *job["arguments"]], cwd=job["workingDirectory"],
                                env=env, stdout=log, stderr=subprocess.STDOUT)
        while proc.poll() is None:
            if poll:
                poll()
            time.sleep(0.2)
    return proc.returncode, round(time.time() - start, 2)


def short(job):
    return {k: job[k] for k in ("tool", "executable", "arguments", "environment", "log", "outputs")}


# ---------------------------------------------------------------- the chain
case = ok(lib.aero_case_default_json)
case["flow"]["alphaDeg"] = ALPHA
case_text = json.dumps(case).encode()
print(f"case: default, alpha {ALPHA} deg, {case['flow']['speed']} m/s, {case['solver']['physics']}, "
      f"max {case['solver']['iterations']} iterations, convergence {case['solver']['convergence']}")

code, wing = load(R + "/Validation/runs/gmsh-dev/wing.stl")
assert code == 0, wing
valid = ok(lib.aero_geometry_validate_json, wing)
print("validate: meshable", valid["meshable"], "| issues", [i["code"] for i in valid["issues"]])
# aerocore.h, aero_domain_json: in "auto" mode hosts copy the derived reference values into the case
# before preparing the solver. --no-reference-copy skips that step (the first run did, by mistake).
COPY_REFERENCE = "--no-reference-copy" not in sys.argv
domain = ok(lib.aero_domain_json, wing, case_text)
if COPY_REFERENCE:
    for k in ("length", "area", "momentOrigin"):
        case["reference"][k] = domain["reference"][k]
    case_text = json.dumps(case).encode()
summary["domainReference"], summary["referenceCopied"] = domain["reference"], COPY_REFERENCE
print("domain reference:", domain["reference"], "| copied into the case:", COPY_REFERENCE)

su2 = os.path.join(WORK, "bin", "SU2_CFD")
os.makedirs(os.path.dirname(su2), exist_ok=True)
subprocess.run(["/bin/cp", R + "/Solvers/su2/bin/SU2_CFD", su2], check=True)
tools = json.dumps({"gmsh": ["/usr/bin/python3", "-I", R + "/MeshingTools/gmsh-run.py"],
                    "su2": su2, "threads": 4}).encode()

mesh_dir, run_dir = os.path.join(WORK, "mesh"), os.path.join(WORK, "run")
mesh_job = ok(lib.aero_meshing_prepare, wing, case_text, mesh_dir.encode(), tools)
print("mesh job:", short(mesh_job))
if mesh_job["log"] in mesh_job["arguments"]:
    print("NOTE: the Gmsh job's log is also Gmsh's own -log target:", mesh_job["log"])
rc, secs = run_job(mesh_job)
summary["gmsh"] = {"exit": rc, "seconds": secs, "job": short(mesh_job)}
print(f"gmsh: exit {rc} in {secs} s")
report = ok(lib.aero_meshing_report_json, mesh_dir.encode())
summary["meshReport"] = report
print("mesh report:", report.get("verdict"), "| cells", report.get("cells"),
      "| issues", [i["code"] for i in report.get("issues", [])])
mesh_path = os.path.join(mesh_dir, mesh_job["outputs"]["mesh"])

job = ok(lib.aero_solver_prepare, case_text, mesh_path.encode(), run_dir.encode(), tools)
print("solver job:", short(job))
inputs = json.load(open(os.path.join(run_dir, "run-inputs.json")))
print("run-inputs:", {k: inputs[k] for k in ("meshInRunDirectory", "previousOutputsRemoved")}, "| flow", inputs["flow"])
summary["solverJob"] = short(job)
summary["runInputs"] = inputs

# Before the run: status says notStarted, history and forces have nothing to read.
summary["beforeRun"] = {
    "status": call(lib.aero_solver_status_json, case_text, run_dir.encode()),
    "history": call(lib.aero_solver_history_json, run_dir.encode(), 0),
    "forces": call(lib.aero_solver_forces_json, case_text, run_dir.encode()),
}
for k, (c, v) in summary["beforeRun"].items():
    print(f"before run, {k}: {CODE[c]}:", v.get("state", v) if isinstance(v, dict) else v)

live = {"polls": 0, "states": [], "rows": [], "errors": {}}


def poll():
    """What a host's live plot does: fetch new history rows and the verdict while SU2 runs."""
    live["polls"] += 1
    start = live["rows"][-1] if live["rows"] else 0
    c, h = call(lib.aero_solver_history_json, run_dir.encode(), start)
    if c != 0:
        live["errors"].setdefault("history " + CODE[c] + ": " + h[:120], 0)
        live["errors"]["history " + CODE[c] + ": " + h[:120]] += 1
    else:
        assert h["from"] == start, (h["from"], start)
        live["rows"].append(h["rows"])
    c, s = call(lib.aero_solver_status_json, case_text, run_dir.encode())
    state = s["state"] if c == 0 else "error " + CODE[c]
    if not live["states"] or live["states"][-1] != state:
        live["states"].append(state)


rc, secs = run_job(job, poll)
summary["su2"] = {"exit": rc, "seconds": secs}
summary["live"] = {"polls": live["polls"], "states": live["states"], "errors": live["errors"],
                   "rowsMonotonic": all(a <= b for a, b in zip(live["rows"], live["rows"][1:])),
                   "rowsSeen": sorted(set(live["rows"]))[:5] + ["..."] + sorted(set(live["rows"]))[-3:]}
print(f"su2: exit {rc} in {secs} s | live: {summary['live']}")

history = ok(lib.aero_solver_history_json, run_dir.encode(), 0)
status = ok(lib.aero_solver_status_json, case_text, run_dir.encode())
forces = ok(lib.aero_solver_forces_json, case_text, run_dir.encode())
summary.update(history_columns=history["columns"], history_rows=history["rows"], status=status, forces=forces)
print("history:", history["rows"], "rows | columns", history["columns"])
print("status:", status)
print("forces:", json.dumps(forces)[:1500])

# ------------------------------------------------- independent reading of SU2's own files
with open(os.path.join(run_dir, "history.csv"), newline="") as f:
    rows = list(csv.reader(f))
head = [h.strip().strip('"').strip() for h in rows[0]]
last = dict(zip(head, (x.strip() for x in rows[-1])))
dat = open(os.path.join(run_dir, "forces_breakdown.dat"), errors="replace").read()
def total(name):
    m = re.search(r"Total " + name + r":\s*([-+0-9.eE]+)", dat)
    return float(m.group(1)) if m else None
check = {}
for key, col in (("cl", "CL"), ("cd", "CD"), ("cmy", "CMy")):
    core = forces["coefficients"][key]["total"]
    check[key] = {"core": core, "historyLastRow": float(last[col]) if col in last else None,
                  "forcesBreakdown": total(col)}
ref = forces["reference"]
q, area = ref["dynamicPressure"], ref["area"]
check["liftFromCl"] = {"core": forces["forces"]["lift"], "clTimesQS": forces["coefficients"]["cl"]["total"] * q * area}
check["dynamicPressure"] = {"core": q, "halfRhoV2": 0.5 * case["fluid"]["density"] * case["flow"]["speed"] ** 2}
summary["independentCheck"] = check
print("independent check:", json.dumps(check))
cl = forces["coefficients"]["cl"]["total"]
summary["clComparison"] = {"cl": cl, "tracerBullet": TRACER_CL, "relative": cl / TRACER_CL - 1, "v1Range": V1_CL,
                           "cells": report.get("cells")}
print(f"CL {cl:.4f} vs tracer bullet {TRACER_CL} ({100 * (cl / TRACER_CL - 1):+.1f} %), V-1 range {V1_CL} | "
      f"CD {forces['coefficients']['cd']['total']:.4f} (tracer -0.0072) | CMy {forces['coefficients']['cmy']['total']:.4f} "
      f"(tracer -0.0167) | reference {ref}")

# The generated configuration against the one the tracer bullet ran with.
def options(path):
    d = {}
    for line in open(path, errors="replace"):
        line = line.split("%")[0].strip()
        if "=" in line:
            k, v = line.split("=", 1)
            d[k.strip()] = v.strip()
    return d
mine, tracer = options(os.path.join(run_dir, "config.cfg")), options(R + "/Validation/runs/tracer-euler/wing_inc_euler.cfg")
diff = {k: (tracer.get(k), mine.get(k)) for k in sorted(set(mine) | set(tracer)) if mine.get(k) != tracer.get(k)}
summary["configVsTracer"] = diff
print("config vs tracer (tracer, core):", diff)

# A different case than the one the run was prepared with.
other = json.loads(case_text)
other["flow"]["speed"] = 60.0
c, f2 = call(lib.aero_solver_forces_json, json.dumps(other).encode(), run_dir.encode())
summary["forcesWithOtherCase"] = f2
print("forces with a 60 m/s case:", CODE[c], json.dumps(f2)[:600])

# ---------------------------------------------------------------- error paths
errors = []
def expect(label, result, expected=None, check_fn=None):
    code, value = result
    extra = check_fn() if check_fn else ""
    verdict = "observed" if expected is None else ("PASS" if code == expected else f"FAIL (expected {CODE[expected]})")
    if check_fn and extra:
        verdict += " | " + extra
    text = value if isinstance(value, str) else json.dumps(value)[:160]
    errors.append({"label": label, "code": CODE.get(code, code), "verdict": verdict, "message": text})
    print(f"  {label}: {CODE.get(code, code)} -> {verdict} | {text[:200]}")

def fresh(name):
    path = os.path.join(WORK, "err", name)
    shutil.rmtree(path, ignore_errors=True)
    return path

def absent(path):
    return lambda: "" if not os.path.exists(path) else "DIRECTORY CREATED"

print("error paths:")
bad_case = json.loads(case_text); bad_case["flow"]["speed"] = -30.0
d = fresh("a"); expect("prepare: case null", call(lib.aero_solver_prepare, None, mesh_path.encode(), d.encode(), tools), 1, absent(d))
d = fresh("b"); expect("prepare: case not JSON", call(lib.aero_solver_prepare, b"{", mesh_path.encode(), d.encode(), tools), 2, absent(d))
d = fresh("c"); expect("prepare: case is an array", call(lib.aero_solver_prepare, b"[]", mesh_path.encode(), d.encode(), tools), 3, absent(d))
d = fresh("d"); expect("prepare: speed -30", call(lib.aero_solver_prepare, json.dumps(bad_case).encode(), mesh_path.encode(), d.encode(), tools), 3, absent(d))
d = fresh("e"); expect("prepare: mesh null", call(lib.aero_solver_prepare, case_text, None, d.encode(), tools), 1, absent(d))
d = fresh("f"); expect("prepare: mesh empty", call(lib.aero_solver_prepare, case_text, b"", d.encode(), tools), 1, absent(d))
d = fresh("g"); expect("prepare: mesh missing", call(lib.aero_solver_prepare, case_text, b"/nonexistent/mesh.su2", d.encode(), tools), 4, absent(d))
expect("prepare: run dir null", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), None, tools), 1)
expect("prepare: run dir empty", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), b"", tools), 1)
d = fresh("h"); expect("prepare: tools null", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), None), 1, absent(d))
d = fresh("i"); expect("prepare: tools not JSON", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), b"{"), 2, absent(d))
d = fresh("j"); expect("prepare: tools without su2", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), b'{"gmsh":"/x"}'), 1, absent(d))
d = fresh("k"); expect("prepare: su2 is a number", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), b'{"su2":5}'), None, absent(d))
d = fresh("l"); expect("prepare: output null", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), tools, out=False), 1, absent(d))
d = fresh("m"); os.makedirs(d); open(os.path.join(d, "mesh.su2"), "w").write("NDIME= 3\n")
expect("prepare: foreign mesh.su2 in run dir", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), tools), 4,
       lambda: "" if open(os.path.join(d, "mesh.su2")).read() == "NDIME= 3\n" and sorted(os.listdir(d)) == ["mesh.su2"] else "FOREIGN FILE OR DIR CHANGED")
d = fresh("n"); call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), tools)
for name in ("history.csv", "forces_breakdown.dat", "solver.log"):
    open(os.path.join(d, name), "w").write("old\n")
expect("prepare again over old outputs", call(lib.aero_solver_prepare, case_text, mesh_path.encode(), d.encode(), tools), 0,
       lambda: "removed " + str(json.load(open(os.path.join(d, "run-inputs.json")))["previousOutputsRemoved"])
               + ("" if not any(os.path.exists(os.path.join(d, n)) for n in ("history.csv", "forces_breakdown.dat", "solver.log")) else " OLD FILES LEFT"))
nd = os.path.join(WORK, "err", "nonexistent")
expect("history: run dir null", call(lib.aero_solver_history_json, None, 0), 1)
expect("history: run dir empty", call(lib.aero_solver_history_json, b"", 0), 1)
expect("history: run dir missing", call(lib.aero_solver_history_json, nd.encode(), 0), None)
expect("history: prepared, not run", call(lib.aero_solver_history_json, d.encode(), 0), None)
expect("history: from_row -1", call(lib.aero_solver_history_json, run_dir.encode(), -1), None)
expect("history: from_row = rows", call(lib.aero_solver_history_json, run_dir.encode(), history["rows"]), None)
expect("history: from_row = rows + 5", call(lib.aero_solver_history_json, run_dir.encode(), history["rows"] + 5), None)
expect("history: output null", call(lib.aero_solver_history_json, run_dir.encode(), 0, out=False), 1)
expect("status: case null", call(lib.aero_solver_status_json, None, run_dir.encode()), 1)
expect("status: case not JSON", call(lib.aero_solver_status_json, b"{", run_dir.encode()), 2)
expect("status: run dir missing", call(lib.aero_solver_status_json, case_text, nd.encode()), None)
expect("status: prepared, not run", call(lib.aero_solver_status_json, case_text, d.encode()), 0)
expect("status: output null", call(lib.aero_solver_status_json, case_text, run_dir.encode(), out=False), 1)
expect("forces: case null", call(lib.aero_solver_forces_json, None, run_dir.encode()), 1)
expect("forces: run dir missing", call(lib.aero_solver_forces_json, case_text, nd.encode()), None)
expect("forces: prepared, not run", call(lib.aero_solver_forces_json, case_text, d.encode()), None)
expect("forces: output null", call(lib.aero_solver_forces_json, case_text, run_dir.encode(), out=False), 1)

code, leaky = load(R + "/Validation/runs/gmsh-dev/wing_leaky.stl")
d = fresh("leaky")
expect("meshing prepare: leaky wing", call(lib.aero_meshing_prepare, leaky, case_text, d.encode(), tools), 7,
       lambda: "" if not os.path.exists(d) or not os.listdir(d) else "WROTE " + str(sorted(os.listdir(d))))
if code == 0:
    lib.aero_geometry_release(leaky)
expect("meshing prepare: geometry null", call(lib.aero_meshing_prepare, None, case_text, fresh("gnull").encode(), tools), 1)
expect("meshing report: empty dir", call(lib.aero_meshing_report_json, os.path.join(WORK, "err").encode()), None)
expect("geometry load: missing file", load(os.path.join(WORK, "none.stl")), 4)
junk = os.path.join(WORK, "err", "junk.stl")
open(junk, "w").write("this is not an STL file\n")
c, g = load(junk)
expect("geometry load: text named .stl", (c, g if c else "loaded"), 5)
if c == 0:
    lib.aero_geometry_release(g)
c, g = load(os.path.join(WORK, "err", "wing.xyz"))
expect("geometry load: unknown extension", (c, g if c else "loaded"), None)
lib.aero_string_free(None)
print("  aero_string_free(NULL): no crash")
summary["errorPaths"] = errors
lib.aero_geometry_release(wing)

# ---------------------------------------------------------------- evidence to the T7
for src, names in ((mesh_dir, ["mesh-inputs.json", "domain.geo", "gmsh.log"]),
                   (run_dir, ["config.cfg", "case.snapshot.json", "run-inputs.json", "history.csv",
                              "forces_breakdown.dat", "solver.log", "flow.vtu", "surface_flow.vtu"])):
    dest = os.path.join(OUT, os.path.basename(src))
    os.makedirs(dest, exist_ok=True)
    for n in names:
        if os.path.exists(os.path.join(src, n)):
            shutil.copyfile(os.path.join(src, n), os.path.join(dest, n))
with open(os.path.join(OUT, "summary.json"), "w") as f:
    json.dump(summary, f, indent=1)
print("evidence:", OUT)
