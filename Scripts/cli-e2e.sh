#!/bin/bash
# End-to-end check of the CLI's engine commands through the launcher (CLI stage B, item 8, and the
# [B] tests of the specification): mesh run, solve run and run on the tracer wing, then a stop
# (SIGINT) during solve run. Inputs and outputs live on the internal disk (D-012, D-018).
#
#   Scripts/cli-e2e.sh [WORK]    # about a minute; WORK defaults to a folder in the user temp dir
#
# The case is session 10's (Documentation/reports/core-integration.md): the defaults with alpha 5°.
# Prints every run's coefficients and one line per check; exits 0 only when every check passes.
# Gmsh gives a different mesh on every run (V-2), so a fresh mesh's CL may be off by up to 10 % (D-020);
# SU2 on one mesh must repeat exactly (solve and solve2 share the mesh run's mesh).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CLI="$ROOT/Scripts/aerotrace.sh"
W="${1:-$(getconf DARWIN_USER_TEMP_DIR)aerotrace-e2e}"
rm -rf "$W" && mkdir -p "$W" || exit 1
/bin/cp "$ROOT/Validation/runs/gmsh-dev/wing.stl" "$W/wing.stl" || exit 1

"$CLI" case default > "$W/default.json" || exit 1
/usr/bin/python3 -I - "$W" <<'PY' || exit 1
import json, sys
w = sys.argv[1]
case = json.load(open(w + "/default.json"))
case["flow"]["alphaDeg"] = 5.0
json.dump(case, open(w + "/case.json", "w"), indent=2)
case["solver"]["convergence"]["residualReduction"] = 14.0  # out of reach: SU2 runs until stopped
json.dump(case, open(w + "/endless.json", "w"), indent=2)
PY

# step NAME ARGS...: runs the CLI through the launcher and keeps stdout, stderr and the exit code.
step() {
  local name="$1"; shift
  echo "== $name: aerotrace $*" | sed "s|$W|\$W|g"
  "$CLI" "$@" > "$W/$name.json" 2> "$W/$name.err"
  echo $? > "$W/$name.rc"
  echo "   exit $(cat "$W/$name.rc")"
}

step mesh mesh run "$W/wing.stl" --case "$W/case.json" --dir "$W/mesh"
step solve solve run --case "$W/case.json" --mesh "$W/mesh/mesh.su2" --dir "$W/solve" --geometry "$W/wing.stl"
step solve2 solve run --case "$W/case.json" --mesh "$W/mesh/mesh.su2" --dir "$W/solve2" --geometry "$W/wing.stl"
step run run "$W/wing.stl" --case "$W/case.json" --dir "$W/run"

echo "== stop: solve run with an unreachable residual target, SIGINT after the first iteration line"
"$CLI" solve run --case "$W/endless.json" --mesh "$W/mesh/mesh.su2" --dir "$W/stop" --geometry "$W/wing.stl" \
  > "$W/stop.json" 2> "$W/stop.err" &
PID=$!
for _ in $(seq 1 600); do
  grep -q "^solve: iteration" "$W/stop.err" 2>/dev/null && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.1
done
kill -INT "$PID" 2>/dev/null
wait "$PID"
echo $? > "$W/stop.rc"
sleep 1
pgrep -f "aerotrace-cli/su2/SU2_CFD" > "$W/stop.left" || true
echo "   exit $(cat "$W/stop.rc")"

/usr/bin/python3 -I - "$W" <<'PY'
import json, os, sys
w = sys.argv[1]
REF = 0.2975  # V-2: session 10's CL for this case (Documentation/VALIDATION.md)

def load(name):
    try:
        with open(f"{w}/{name}.json") as f:
            return json.load(f)
    except Exception:
        return None

def code(name):
    return int(open(f"{w}/{name}.rc").read().strip())

def dig(value, *keys):
    for key in keys:
        if not isinstance(value, dict) or key not in value:
            return None
        value = value[key]
    return value

def cl(forces):
    return dig(forces, "coefficients", "cl", "total")

mesh, solve, solve2, run, stop = load("mesh"), load("solve"), load("solve2"), load("run"), load("stop")
TOL = 0.10  # D-020: a fresh mesh's CL scatters (V-2)
results = []

def check(ok, text):
    results.append(bool(ok))
    print(("PASS " if ok else "FAIL ") + text)

def near(value, ref, tol):
    return value is not None and abs(value - ref) <= tol

print("== coefficients")
for name, forces, status, report in (
        ("solve run", dig(solve, "forces"), dig(solve, "status"), None),
        ("run", dig(run, "solver", "forces"), dig(run, "solver", "status"), dig(run, "mesh", "report"))):
    print(f"   {name}: CL {cl(forces)}, CD {dig(forces, 'coefficients', 'cd', 'total')}, "
          f"CMy {dig(forces, 'coefficients', 'cmy', 'total')}, state {dig(status, 'state')}, "
          f"iterations {dig(status, 'iterations')}" + (f", mesh cells {dig(report, 'cells')}" if report else ""))
print(f"   mesh run: cells {dig(mesh, 'report', 'cells')}, verdict {dig(mesh, 'report', 'verdict')}, "
      f"{dig(mesh, 'seconds')} s")
print(f"   run cross-check: CL {cl(dig(run, 'crossCheck'))} from the core's integration")

print("== checks")
check(code("mesh") == 0, f"mesh run: exit {code('mesh')} (expected 0)")
def text(path):
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except Exception:
        return ""
# Item 14: the host's capture and Gmsh's own -log are separate files, and the capture still carries the progress.
check("Done meshing 3D" in text(f"{w}/mesh/gmsh-output.log"),
      "mesh run: gmsh-output.log (the capture) has Gmsh's 'Done meshing 3D' line")
check("Done meshing 3D" in text(f"{w}/mesh/gmsh.log"), "mesh run: gmsh.log (Gmsh's -log) has 'Done meshing 3D'")
check(dig(mesh, "report", "verdict") in ("acceptable", "good"),
      f"mesh run: verdict {dig(mesh, 'report', 'verdict')} (acceptable or good)")
check(code("solve") in (0, 4), f"solve run: exit {code('solve')} (0 or 4)")
check(near(cl(dig(solve, "forces")), REF, TOL * REF), f"solve run: CL {cl(dig(solve, 'forces'))} within 10 % of {REF}")
coef = lambda doc: dig(doc, "forces", "coefficients")
check(code("solve2") in (0, 4) and coef(solve) is not None and coef(solve2) == coef(solve),
      f"solve run again on the same mesh: identical coefficients (CL {cl(dig(solve2, 'forces'))})")
check(code("run") in (0, 4), f"run: exit {code('run')} (0 or 4)")
check(run is not None and "stoppedAt" not in run, f"run: no stoppedAt ({dig(run, 'stoppedAt')})")
check(dig(run, "mesh", "report", "verdict") in ("acceptable", "good"),
      f"run: mesh verdict {dig(run, 'mesh', 'report', 'verdict')} (acceptable or good)")
c_run, c_cross = cl(dig(run, "solver", "forces")), cl(dig(run, "crossCheck"))
check(near(c_run, REF, TOL * REF), f"run: CL {c_run} within 10 % of {REF}")
check(c_cross is not None and near(c_cross, c_run, 1e-5),
      f"run: cross-check CL {c_cross} equals SU2's {c_run} within 1e-5"
      + (f" (difference {c_cross - c_run:.3g})" if c_cross is not None and c_run is not None else ""))
check(dig(run, "labels", "indicative") is True and dig(run, "labels", "dragReliable") is False,
      f"run: labels {dig(run, 'labels')}")
check(dig(run, "case", "reference", "area") == dig(run, "domain", "reference", "area"),
      f"run: reference area copied into the case ({dig(run, 'case', 'reference', 'area')})")
stop_err = open(f"{w}/stop.err").read()
check(code("stop") == 130, f"stop: exit {code('stop')} (130)")
check("aerotrace: stopped" in stop_err, "stop: \"aerotrace: stopped\" on stderr")
check("solve: iteration" in stop_err, "stop: progress lines before the stop")
check(os.path.getsize(f"{w}/stop.left") == 0, "stop: no SU2_CFD left running")
check(dig(stop, "stopped") is True, f"stop: document with \"stopped\": true (signal {dig(stop, 'signal')}, "
      f"exit {dig(stop, 'exit')})")
print(f"== {sum(results)} of {len(results)} checks passed; outputs in {w}")
sys.exit(0 if all(results) else 1)
PY
