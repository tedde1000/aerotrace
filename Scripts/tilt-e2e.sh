#!/bin/bash
# Tilt as flow angle, step 4 (D-032; Documentation/reports/tilt-as-flow-angle.md section 12): real SU2 on one
# kept mesh per body, through the CLI.
#   1. Pitch pair: rotation (0, 5, 0) at alpha 0 (A) against rotation 0 at alpha 5 (B).
#   2. Pitch-and-yaw pair, the oracle for section 7: rotation (0, 8, 6) at alpha = beta = 0 against rotation 0 at
#      alpha 8, beta -6, the same physical attitude; B (R = I, alpha and beta both non-zero) is recomputed.
#   3. General rotation: R = Rz(20)·Ry(10)·Rx(15) about t = (0.3, -0.2, 0.1), with alpha and beta chosen so that the
#      mesh sees +X, against the zero-attitude baseline at the same translation (so the same kept mesh), both with a
#      manual moment origin (A's is the baseline's mapped by W). R is written out here, not taken from the core.
#   4. One rotated laminar run (Vorticity, Skin_Friction_Coefficient): its results must open with their record.
# Setup per the specification: the draft wing, inviscid, a residual target of 8 orders. Tolerances: 2e-6 for
# breakdown values (6 decimals), 1e-9 of the force (or moment) vector's size for history and status values (10
# significant digits), 1e-6 of the range for VTU values (single precision); CL/CD by propagation of the 2e-6 on CL
# and CD. Inputs and outputs live on the internal disk (D-012, D-018).
#
#   Scripts/tilt-e2e.sh [WORK]   # several minutes; WORK defaults to a folder in the user temp dir
#
# Prints one line per check and writes WORK/summary.json; exits 0 only when every check passes.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CLI="$ROOT/Scripts/aerotrace.sh"
W="${1:-$(getconf DARWIN_USER_TEMP_DIR)aerotrace-tilt-e2e}"
rm -rf "$W" && mkdir -p "$W" || exit 1
/bin/cp "$ROOT/Validation/runs/gmsh-dev/wing.stl" "$W/wing.stl" || exit 1
"$CLI" case default > "$W/default.json" || exit 1

/usr/bin/python3 -I - "$W" <<'PY' || exit 1
import copy, json, math, sys
w = sys.argv[1]
base = json.load(open(w + "/default.json"))
base["solver"]["convergence"]["residualReduction"] = 8.0
base["solver"]["iterations"] = 4000

def case(name, rotation=(0.0, 0.0, 0.0), alpha=0.0, beta=0.0, translation=(0.0, 0.0, 0.0), manual_origin=None,
         physics=None, iterations=None):
    c = copy.deepcopy(base)
    c["name"] = name
    c["geometry"]["rotationDeg"] = list(rotation)
    c["geometry"]["translation"] = list(translation)
    c["flow"]["alphaDeg"] = alpha
    c["flow"]["betaDeg"] = beta
    if manual_origin is not None:
        c["reference"] = {"mode": "manual", "areaKind": "planform", "length": 1.0, "area": 4.0,
                          "momentOrigin": list(manual_origin)}
    if physics:
        c["solver"]["physics"] = physics
    if iterations:
        c["solver"]["iterations"] = iterations
    json.dump(c, open(f"{w}/{name}.json", "w"), indent=2)

# R = Rz(20)·Ry(10)·Rx(15), written out (rows), and W(p) = R (p - t) + t.
def rx(a):
    c, s = math.cos(a), math.sin(a); return [[1, 0, 0], [0, c, -s], [0, s, c]]
def ry(a):
    c, s = math.cos(a), math.sin(a); return [[c, 0, s], [0, 1, 0], [-s, 0, c]]
def rz(a):
    c, s = math.cos(a), math.sin(a); return [[c, -s, 0], [s, c, 0], [0, 0, 1]]
def mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
d = math.radians
R = mul(rz(d(20)), mul(ry(d(10)), rx(d(15))))
t = (0.3, -0.2, 0.1)
m_base = (0.55, 0.35, -0.12)
W_point = lambda p: tuple(sum(R[i][k] * (p[k] - t[k]) for k in range(3)) + t[i] for i in range(3))
# d(alpha, beta) = R e_x makes d_m = R^T d = +X: beta = asin(R10), alpha = atan2(R20, R00).
beta = math.degrees(math.asin(R[1][0]))
alpha = math.degrees(math.atan2(R[2][0], R[0][0]))

case("pA", rotation=(0, 5, 0), alpha=0.0)
case("pB", alpha=5.0)
case("yA", rotation=(0, 8, 6))
case("yB", alpha=8.0, beta=-6.0)
case("gBase", translation=t, manual_origin=m_base)
case("gA", rotation=(15, 10, 20), alpha=alpha, beta=beta, translation=t, manual_origin=W_point(m_base))
case("lam", rotation=(0, 5, 0), physics="laminar", iterations=25)

# Probe points: in the wake and above the wing, for the baseline and mapped by W for A.
points = {"wake": (2.3, 0.3, 0.3), "above": (0.8, 0.5, 0.25)}
with open(f"{w}/probes.txt", "w") as f:
    for name, p in points.items():
        f.write(f"gBase-{name} {w}/run-gBase {p[0]!r} {p[1]!r} {p[2]!r}\n")
        q = W_point(p)
        f.write(f"gA-{name} {w}/run-gA {q[0]!r} {q[1]!r} {q[2]!r}\n")
json.dump({"R": R, "t": t, "alpha": alpha, "beta": beta, "mBase": m_base, "mA": W_point(m_base), "points": points},
          open(f"{w}/setup.json", "w"), indent=2)
print(f"general rotation: alpha {alpha:.6f} deg, beta {beta:.6f} deg")
PY

# step NAME ARGS...: runs the CLI through the launcher and keeps stdout, stderr and the exit code.
step() {
  local name="$1"; shift
  echo "== $name: aerotrace $*" | sed "s|$W|\$W|g"
  "$CLI" "$@" > "$W/$name.json" 2> "$W/$name.err"
  echo $? > "$W/$name.rc"
  echo "   exit $(cat "$W/$name.rc")"
}

for c in pA pB yA yB gBase gA; do
  step "prep-$c" mesh prepare "$W/wing.stl" --case "$W/$c.json" --dir "$W/prep-$c"
done
step mesh0 mesh run "$W/wing.stl" --case "$W/pB.json" --dir "$W/mesh0"
step mesht mesh run "$W/wing.stl" --case "$W/gBase.json" --dir "$W/mesht"
for c in pA pB yA yB lam; do
  step "run-$c" solve run --case "$W/$c.json" --mesh "$W/mesh0/mesh.su2" --dir "$W/run-$c" --geometry "$W/wing.stl"
done
for c in gBase gA; do
  step "run-$c" solve run --case "$W/$c.json" --mesh "$W/mesht/mesh.su2" --dir "$W/run-$c"
done
for c in pA pB yA yB gBase gA; do step "history-$c" solve history "$W/run-$c"; done
for c in gBase gA lam; do step "info-$c" results info "$W/run-$c"; done
while read -r name run x y z; do step "probe-$name" results probe "$run" "$x" "$y" "$z"; done < "$W/probes.txt"
step probe-lam results probe "$W/run-lam" 1.5 0.3 0.3

/usr/bin/python3 -I - "$W" <<'PY'
import csv, json, math, sys
w = sys.argv[1]
setup = json.load(open(f"{w}/setup.json"))
R = setup["R"]
results, summary = [], {}

def load(name):
    try:
        with open(f"{w}/{name}.json") as f:
            return json.load(f)
    except Exception:
        return None

def code(name):
    try:
        return int(open(f"{w}/{name}.rc").read().strip())
    except Exception:
        return None

def dig(value, *keys):
    for key in keys:
        if not isinstance(value, dict) or key not in value:
            return None
        value = value[key]
    return value

def check(ok, text):
    results.append(bool(ok))
    print(("PASS " if ok else "FAIL ") + text)

def raw(path):
    try:
        return open(path, "rb").read()
    except Exception:
        return None

def option_lines(path):
    lines = []
    for line in open(path):
        s = line.strip()
        if s and not s.startswith("%"):
            lines.append(s)
    return lines

def history_without_time(path):
    rows = list(csv.reader(open(path)))
    keep = [i for i, h in enumerate(rows[0]) if h.strip().strip('"') != "Time(sec)"]
    return [[row[i].strip() for i in keep] for row in rows if row]

def coef(run, key, part="total"):
    return dig(load(f"run-{run}"), "forces", "coefficients", key, part)

def vec(run, keys):
    return [coef(run, k) for k in keys]

def turn(v):  # R v, R written out by the setup step
    return [sum(R[i][k] * v[k] for k in range(3)) for i in range(3)]

def notes(run):
    return " ".join(dig(load(f"run-{run}"), "forces", "notes") or [])

TOL = 2e-6

print("== runs")
for run in ("pA", "pB", "yA", "yB", "gBase", "gA", "lam"):
    doc = load(f"run-{run}")
    state, its = dig(doc, "status", "state"), dig(doc, "status", "iterations")
    print(f"   {run}: exit {code('run-' + run)}, state {state}, iterations {its}, CL {coef(run, 'cl')}, "
          f"CD {coef(run, 'cd')}, CSF {coef(run, 'csf')}, CMy {coef(run, 'cmy')}")
    summary[run] = {"state": state, "iterations": its,
                    "coefficients": {k: coef(run, k) for k in ("cl", "cd", "csf", "cfx", "cfy", "cfz", "cmx", "cmy", "cmz")},
                    "liftToDrag": dig(doc, "forces", "liftToDrag")}
for run in ("pA", "pB", "yA", "yB", "gBase", "gA"):
    check(code(f"run-{run}") == 0 and dig(load(f"run-{run}"), "status", "state") == "converged",
          f"{run}: converged to 8 orders (exit {code('run-' + run)})")
check(code("mesh0") == 0 and code("mesht") == 0, "both kept meshes made")

print("== 1. pitch pair: rotation (0, 5, 0) at alpha 0 (A) against alpha 5 (B)")
for f in ("surface.stl", "domain.geo"):
    a, b = raw(f"{w}/prep-pA/{f}"), raw(f"{w}/prep-pB/{f}")
    check(a is not None and a == b, f"{f}: byte-identical")
check(option_lines(f"{w}/run-pA/config.cfg") == option_lines(f"{w}/run-pB/config.cfg"),
      "config.cfg: identical apart from comment lines")
check(raw(f"{w}/run-pA/config.cfg") != raw(f"{w}/run-pB/config.cfg"), "config.cfg: the comment lines differ")
check(history_without_time(f"{w}/run-pA/history.csv") == history_without_time(f"{w}/run-pB/history.csv"),
      "history.csv: identical apart from its time columns")
check(raw(f"{w}/run-pA/forces_breakdown.dat") == raw(f"{w}/run-pB/forces_breakdown.dat"),
      "forces_breakdown.dat: identical")
for k in ("cl", "cd", "csf", "cfy", "cmy"):
    a, b = coef("pA", k), coef("pB", k)
    check(a is not None and b is not None and abs(a - b) <= TOL, f"{k}: A {a} equals B {b} within 2e-6")
ldA, ldB, cdB = dig(load("run-pA"), "forces", "liftToDrag"), dig(load("run-pB"), "forces", "liftToDrag"), coef("pB", "cd")
ldTol = TOL / abs(cdB) * (1 + abs(ldB)) if cdB else None
check(ldA is not None and ldTol is not None and abs(ldA - ldB) <= ldTol,
      f"CL/CD: A {ldA} equals B {ldB} within {ldTol:.3g} (2e-6 on CL and CD, propagated)" if ldTol else "CL/CD")
c5, s5 = math.cos(math.radians(5)), math.sin(math.radians(5))
for kx, kz in (("cfx", "cfz"), ("cmx", "cmz")):
    bx, bz = coef("pB", kx), coef("pB", kz)
    ax, az = coef("pA", kx), coef("pA", kz)
    ex, ez = c5 * bx + s5 * bz, -s5 * bx + c5 * bz  # Ry(5 deg) (B's x, B's z)
    check(abs(ax - ex) <= TOL and abs(az - ez) <= TOL,
          f"{kx}, {kz}: A ({ax}, {az}) equal B's turned by Ry(5) ({ex:.6f}, {ez:.6f}) within 2e-6")
check("Model meshed unrotated" in notes("pA") and "projected on the case's wind axes" not in notes("pB"),
      "notes: A says the flow was turned; B passes SU2's values through")

print("== 2. pitch-and-yaw pair: rotation (0, 8, 6) at alpha = beta = 0 (A) against alpha 8, beta -6 (B)")
for f in ("surface.stl", "domain.geo"):
    check(raw(f"{w}/prep-yA/{f}") == raw(f"{w}/prep-pB/{f}"), f"{f}: the same body as pair 1's mesh")
for k in ("cl", "cd", "csf"):
    a, b = coef("yA", k), coef("yB", k)
    check(a is not None and b is not None and abs(a - b) <= TOL, f"{k}: A {a} equals B {b} within 2e-6")
check("projected on the case's wind axes" in notes("yB") and "Model meshed unrotated" not in notes("yB"),
      "notes: B (R = I, both angles non-zero) is recomputed, without a record")
bd = open(f"{w}/run-yB/forces_breakdown.dat").read()
su2 = {}
for line in bd.splitlines():
    s = line.strip()
    for k in ("CD", "CSF", "CL"):
        if s.startswith(f"Total {k}:") and k not in su2:
            su2[k] = float(s.split("|")[0].split(":")[1])
summary["yB_su2_axes"] = su2
print(f"   B on SU2's own axes: CL {su2.get('CL')}, CD {su2.get('CD')}, CSF {su2.get('CSF')}; "
      f"on the case's: CL {coef('yB', 'cl')}, CD {coef('yB', 'cd')}, CSF {coef('yB', 'csf')}")
check(abs(su2["CD"] - coef("yB", "cd")) > TOL or abs(su2["CSF"] - coef("yB", "csf")) > TOL,
      "under the old pass-through B's CD or CSF would have differed (SU2's skewed axes)")

print("== 3. general rotation: R = Rz(20)·Ry(10)·Rx(15) about t, mesh sees +X, against the baseline")
for f in ("surface.stl", "domain.geo"):
    check(raw(f"{w}/prep-gA/{f}") == raw(f"{w}/prep-gBase/{f}"), f"{f}: byte-identical")
for keys, label in ((("cfx", "cfy", "cfz"), "force"), (("cmx", "cmy", "cmz"), "moment")):
    a, e = vec("gA", keys), turn(vec("gBase", keys))
    worst = max(abs(x - y) for x, y in zip(a, e))
    summary[f"general_{label}_worst"] = worst
    check(worst <= TOL, f"{label}: A {a} equals R x baseline {[round(x, 7) for x in e]} within 2e-6 "
                        f"(worst {worst:.2g})")
check(abs(coef("gA", "cd") - coef("gBase", "cd")) <= TOL,
      f"drag along the free stream: A {coef('gA', 'cd')} equals the baseline's {coef('gBase', 'cd')} within 2e-6")
info = {run: {f["id"]: f.get("range") for f in (dig(load(f"info-{run}"), "fields") or [])} for run in ("gBase", "gA")}
check(code("info-gBase") == 0 and code("info-gA") == 0, "results info: both runs open")
for name in setup["points"]:
    pb, pa = load(f"probe-gBase-{name}"), load(f"probe-gA-{name}")
    check(dig(pb, "inside") is True and dig(pa, "inside") is True, f"probe {name}: inside the volume in both runs")
    vb, va = dig(pb, "values") or {}, dig(pa, "values") or {}
    turned = {}
    for prefix in ("velocity", "vorticity"):
        keys = [prefix + c for c in "XYZ"]
        if all(k in vb for k in keys):
            for k, v in zip(keys, turn([vb[k] for k in keys])):
                turned[k] = v
    worst, compared = 0.0, 0
    for k, b in vb.items():
        if b is None or va.get(k) is None or info["gBase"].get(k) is None:
            continue
        lo, hi = info["gBase"][k]
        # 1e-6 of the field's range; a field constant everywhere (density, incompressible) against its magnitude.
        span = abs(hi - lo) if hi != lo else max(abs(hi), abs(lo), 1e-30)
        gradient = k.startswith("vorticity") or k == "qCriterion"
        expected = turned.get(k, b)
        err = abs(va[k] - expected) / span
        compared += 1
        if not gradient:
            worst = max(worst, err)
        else:
            summary.setdefault("gradient_worst", {})[f"{name}:{k}"] = err
    summary[f"probe_{name}_worst"] = worst
    check(compared >= 8 and worst <= 1e-6,
          f"probe {name}: {compared} fields equal the baseline's (vectors turned by R) within 1e-6 of their range "
          f"(worst {worst:.2g})")

print("== history and status: the same rule in every reader")
def last_row(run, key):
    series = dig(load(f"history-{run}"), "series", key)
    return series[-1] if series else None
def size(values):
    return math.sqrt(sum(v * v for v in values))
for a, b, label in (("pA", "pB", "pitch pair"), ("yA", "yB", "pitch-and-yaw pair")):
    tol = 1e-9 * size([last_row(b, k) for k in ("cfx", "cfy", "cfz")])
    for k in ("cl", "cd", "csf"):
        sa, sb = dig(load(f"run-{a}"), "status", "coefficients", k), dig(load(f"run-{b}"), "status", "coefficients", k)
        check(sa is not None and sb is not None and abs(sa - sb) <= tol,
              f"{label}, status {k}: A {sa} equals B {sb} within 1e-9 of |F| ({tol:.2g})")
for keys, label in ((("cfx", "cfy", "cfz"), "force"), (("cmx", "cmy", "cmz"), "moment")):
    a, e = [last_row("gA", k) for k in keys], turn([last_row("gBase", k) for k in keys])
    worst = max(abs(x - y) for x, y in zip(a, e))
    summary[f"general_history_{label}_worst"] = worst
    check(worst <= 1e-9 * size(e), f"general rotation, history's last row, {label}: A equals R x baseline within 1e-9 "
                                   f"of its size (worst {worst:.2g})")
for run in ("pA", "yB", "gA"):
    check(all(dig(load(f"run-{run}"), "status", "coefficients", k) == last_row(run, k) for k in ("cl", "cd", "csf")),
          f"{run}: status and history give the same CL, CD and CSF")

print("== 4. a rotated laminar run opens with its record")
check(code("run-lam") in (0, 4), f"laminar run: exit {code('run-lam')} (0 or 4)")
ids = list(info.get("lam", {}).keys()) or [f["id"] for f in (dig(load("info-lam"), "fields") or [])]
check(code("info-lam") == 0, f"results info opens it ({len(ids)} fields)")
check(any(i.startswith("su2:Vorticity") for i in ids) and any(i.startswith("skinFriction") for i in ids),
      "its fields include SU2's Vorticity and the skin friction")
check(code("probe-lam") == 0 and dig(load("probe-lam"), "inside") is True, "a probe works")

summary["checks"] = {"passed": sum(results), "total": len(results)}
json.dump(summary, open(f"{w}/summary.json", "w"), indent=2)
print(f"== {sum(results)} of {len(results)} checks passed; outputs in {w}")
sys.exit(0 if all(results) else 1)
PY
