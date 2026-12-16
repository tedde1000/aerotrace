#!/usr/bin/python3 -I
"""P14, Part A: the laminar flat plate against Blasius (Documentation/reports/validation-p14.md, section 3).

  p14_validation.py blasius                      the reference solve and its checks (prints them)
  p14_validation.py mesh LEVEL [--domain2] DIR   writes DIR/mesh.su2 and DIR/mesh.json and checks them
  p14_validation.py run NAME --level L1|L2|L3 --limiter default|none [--domain2] --cap N
  p14_validation.py report

run     Writes the level's mesh in the temp folder, the case through the core's defaults (laminar, Re_L 1e5 through a
        manual viscosity, manual reference values), runs SU2 through the CLI (`aerotrace.sh solve run`), asks the core
        for its status and copies the evidence to Validation/runs/p14-2026-12-09/NAME/. Never overwrites evidence.
        The config is the core's as written: no line is changed (the tool checks the lines that matter).
report  Reads SU2's own files in every evidence folder and writes report.json and report.md there and in
        Documentation/reports/validation-p14/: convergence (P13's criterion, section 3.5), the self-checks, the Cf
        errors over the window, Richardson at the stations, the profile at x = 0.5 L, the total drag (reported only),
        the domain check and the limiter measures (sections 3.6-3.7).

Runs from the main checkout (its Build/core/install), like P13's driver. Standard library only; Apple's /usr/bin/python3.
"""
import hashlib, importlib.util, json, math, os, shutil, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "Scripts/aerotrace.sh"
_spec = importlib.util.spec_from_file_location("p13", ROOT / "Validation/tools/p13_naca0012.py")
P13 = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(P13)
EVIDENCE = ROOT / "Validation/runs/p14-2026-12-09"
PUB = ROOT / "Documentation/reports/validation-p14"
TEMP = P13.TEMP.parent / "aerotrace-p14"
STAGE = P13.TEMP.parent / "aerotrace-cli"

# Flow (section 3.1): Re 1e5 per metre through a manual viscosity; the plate is 3 m long, the reference length 1 m.
U, RHO, RE_M, LP, LREF = 30.0, 1.225, 1.0e5, 3.0, 1.0
MU = RHO * U * 1.0 / RE_M
# Meshes (section 3.2): cells per segment on L1, the plate map's c, the outer distances, the first normal cell.
N_PLATE, N_UP, N_WAKE, N_NORMAL = 96, 40, 24, 48
C_PLATE, X_OUT, Y_OUT, DY1 = 6.0, 10.0, 10.0, 1.0e-4
LEVELS = {"L1": 1, "L2": 2, "L3": 4}
WINDOW = (0.1, 0.8)
BEYOND = (0.8, 2.0)
STATION_S = (49, 60, 68, 74)       # plate nodes on L1 (s = i/96)
PROFILE_STATION = 68
RESIDUAL_TARGET = 10.0

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

# ------------------------------------------------------------------------------------------------- Blasius (3.3)
def _rk4(kappa, h=1e-3, eta_max=20.0):
    """f''' = -f f''/2 from f = f' = 0, f'' = kappa; returns the grid and f, f', f''."""
    n = int(round(eta_max / h))
    f, g, p = 0.0, 0.0, kappa
    F, G, P = [f], [g], [p]
    def rhs(f, g, p):
        return g, p, -0.5 * f * p
    for _ in range(n):
        k1 = rhs(f, g, p)
        k2 = rhs(f + 0.5 * h * k1[0], g + 0.5 * h * k1[1], p + 0.5 * h * k1[2])
        k3 = rhs(f + 0.5 * h * k2[0], g + 0.5 * h * k2[1], p + 0.5 * h * k2[2])
        k4 = rhs(f + h * k3[0], g + h * k3[1], p + h * k3[2])
        f += h * (k1[0] + 2 * k2[0] + 2 * k3[0] + k4[0]) / 6
        g += h * (k1[1] + 2 * k2[1] + 2 * k3[1] + k4[1]) / 6
        p += h * (k1[2] + 2 * k2[2] + 2 * k3[2] + k4[2]) / 6
        F.append(f); G.append(g); P.append(p)
    return h, F, G, P

_BLASIUS = None
def blasius():
    """Shooting on kappa = f''(0): Toepfer's scaling gives the start (kappa = F'(inf)^-3/2 for F''(0) = 1), the
    secant method finishes it so that f'(20) = 1."""
    global _BLASIUS
    if _BLASIUS:
        return _BLASIUS
    _, _, G1, _ = _rk4(1.0, eta_max=10.0)
    k0 = G1[-1] ** -1.5
    k1 = k0 * 1.0001
    r0 = _rk4(k0)[2][-1] - 1.0
    for _ in range(50):
        r1 = _rk4(k1)[2][-1] - 1.0
        if abs(r1) < 1e-13 or r1 == r0:
            break
        k0, k1, r0 = k1, k1 - r1 * (k1 - k0) / (r1 - r0), r1
    h, F, G, P = _rk4(k1)
    eta_max = h * (len(F) - 1)
    _BLASIUS = {"kappa": k1, "fp_end": G[-1], "beta": eta_max - F[-1], "h": h, "F": F, "G": G, "P": P,
                "eta_max": eta_max, "cf_coeff": 2 * k1, "cd_side_coeff": 4 * k1,
                "checks": {"fp_end_minus_1": G[-1] - 1.0, "fpp_end": P[-1]}}
    return _BLASIUS

def blasius_at(eta):
    """f, f' at eta: cubic Hermite on the RK4 grid (f' with f'' as its slope, f with f' as its slope)."""
    b = blasius()
    if eta >= b["eta_max"]:
        return b["F"][-1] + (eta - b["eta_max"]), 1.0
    h = b["h"]
    i = min(int(eta / h), len(b["F"]) - 2)
    t = (eta - i * h) / h
    h00, h10, h01, h11 = 2 * t**3 - 3 * t**2 + 1, t**3 - 2 * t**2 + t, -2 * t**3 + 3 * t**2, t**3 - t**2
    fp = h00 * b["G"][i] + h10 * h * b["P"][i] + h01 * b["G"][i + 1] + h11 * h * b["P"][i + 1]
    f = h00 * b["F"][i] + h10 * h * b["G"][i] + h01 * b["F"][i + 1] + h11 * h * b["G"][i + 1]
    return f, fp

def cf_blasius(x):
    return blasius()["cf_coeff"] / math.sqrt(RE_M * x)

# ------------------------------------------------------------------------------------------------- meshes (3.2)
def plate_x(s):
    return LP * math.expm1(C_PLATE * s) / math.expm1(C_PLATE)

def plate_slope(s):
    """The plate map's slope per L1 cell at s."""
    return LP * C_PLATE * math.exp(C_PLATE * s) / math.expm1(C_PLATE) / N_PLATE

def outer_b(distance, cells, slope):
    """b of x = D (e^{bs} - 1)/(e^b - 1) whose slope per L1 cell at s = 0 equals `slope` (the plate map's at the
    junction): solves D b / ((e^b - 1) cells) = slope by bisection."""
    target = slope * cells / distance
    lo, hi = 1e-9, 60.0
    for _ in range(200):
        mid = 0.5 * (lo + hi)
        lo, hi = (mid, hi) if mid / math.expm1(mid) > target else (lo, mid)
    return 0.5 * (lo + hi)

def normal_q():
    """q of y = DY1 (q^{48 s} - 1)/(q - 1) with y(1) = Y_OUT."""
    lo, hi = 1.0 + 1e-12, 3.0
    for _ in range(200):
        mid = 0.5 * (lo + hi)
        lo, hi = (mid, hi) if DY1 * (mid ** N_NORMAL - 1) / (mid - 1) < Y_OUT else (lo, mid)
    return 0.5 * (lo + hi)

def outer_map(distance, b):
    return lambda s: distance * math.expm1(b * s) / math.expm1(b)

def segment(fn, cells, reach=None):
    """fn at s = i/cells for i = 0..cells; with `reach`, continued past s = 1 until fn(s) >= reach."""
    pts = [fn(i / cells) for i in range(cells + 1)]
    if reach is not None:
        i = cells
        while pts[-1] < reach:
            i += 1
            pts.append(fn(i / cells))
    return pts

def plate_mesh(level, domain2=False):
    m = LEVELS[level]
    b_up, b_wake, q = outer_b(X_OUT, N_UP, plate_slope(0.0)), outer_b(X_OUT, N_WAKE, plate_slope(1.0)), normal_q()
    up = segment(outer_map(X_OUT, b_up), N_UP * m, 2 * X_OUT if domain2 else None)
    wake = segment(outer_map(X_OUT, b_wake), N_WAKE * m, 2 * X_OUT if domain2 else None)
    plate = [plate_x(i / (N_PLATE * m)) for i in range(N_PLATE * m + 1)]
    ynorm = segment(lambda s: DY1 * (q ** (N_NORMAL * s) - 1) / (q - 1), N_NORMAL * m, 2 * Y_OUT if domain2 else None)
    xs = [-v for v in reversed(up[1:])] + plate + [LP + v for v in wake[1:]]
    i_le = len(up) - 1
    i_te = i_le + N_PLATE * m
    params = {"level": level, "domain2": domain2, "plate_length": LP, "c_plate": C_PLATE, "X_out": X_OUT, "Y_out": Y_OUT, "dy1": DY1,
              "b_up": b_up, "b_wake": b_wake, "q": q, "cells_L1": {"plate": N_PLATE, "up": N_UP, "wake": N_WAKE,
              "normal": N_NORMAL}, "multiplier": m, "x_min": xs[0], "x_max": xs[-1], "y_max": ynorm[-1]}
    return xs, ynorm, i_le, i_te, params

def write_plate_mesh(path, level, domain2=False):
    xs, ys, i_le, i_te, params = plate_mesh(level, domain2)
    nx, ny = len(xs), len(ys)
    pts, up, lo = [], {}, {}
    for j in range(ny):
        for i in range(nx):
            up[(i, j)] = len(pts); pts.append((xs[i], ys[j]))
    for j in range(ny):
        for i in range(nx):
            if j == 0 and not (i_le < i < i_te):
                lo[(i, j)] = up[(i, 0)]
            else:
                lo[(i, j)] = len(pts); pts.append((xs[i], -ys[j]))
    elems, flipped = [], 0
    def quad(q):
        nonlocal flipped
        area = sum(pts[q[k]][0] * pts[q[(k + 1) % 4]][1] - pts[q[(k + 1) % 4]][0] * pts[q[k]][1] for k in range(4))
        if area <= 0:
            q = q[::-1]; flipped += 1
            area = -area
        if not area > 0:
            sys.exit("p14: a cell without area")
        elems.append(q)
    for j in range(ny - 1):
        for i in range(nx - 1):
            quad([up[(i, j)], up[(i + 1, j)], up[(i + 1, j + 1)], up[(i, j + 1)]])
            quad([lo[(i, j)], lo[(i + 1, j)], lo[(i + 1, j + 1)], lo[(i, j + 1)]])
    wall = [(up[(i, 0)], up[(i + 1, 0)]) for i in range(i_le, i_te)]
    wall += [(lo[(i + 1, 0)], lo[(i, 0)]) for i in range(i_le, i_te)]
    far = [(lo[(i, ny - 1)], lo[(i + 1, ny - 1)]) for i in range(nx - 1)]
    far += [(lo[(nx - 1, j + 1)], lo[(nx - 1, j)]) for j in range(ny - 1)]
    far += [(up[(nx - 1, j)], up[(nx - 1, j + 1)]) for j in range(ny - 1)]
    far += [(up[(i + 1, ny - 1)], up[(i, ny - 1)]) for i in range(nx - 1)]
    far += [(up[(0, j + 1)], up[(0, j)]) for j in range(ny - 1)]
    far += [(lo[(0, j)], lo[(0, j + 1)]) for j in range(ny - 1)]
    with open(path, "w") as f:
        f.write("NDIME= 2\n")
        f.write(f"NELEM= {len(elems)}\n")
        for k, q in enumerate(elems):
            f.write(f"9 {q[0]} {q[1]} {q[2]} {q[3]} {k}\n")
        f.write(f"NPOIN= {len(pts)}\n")
        for k, (x, y) in enumerate(pts):
            f.write(f"{x!r} {y!r} {k}\n")
        f.write("NMARK= 2\n")
        for name, edges in (("wall", wall), ("farfield", far)):
            f.write(f"MARKER_TAG= {name}\nMARKER_ELEMS= {len(edges)}\n")
            for a, b in edges:
                f.write(f"3 {a} {b}\n")
    # Checks (3.2): counts, every node used, wall and far-field edges, nesting against L1.
    used = set(v for q in elems for v in q)
    n_plate = i_te - i_le
    checks = {"cells": len(elems) == 2 * (nx - 1) * (ny - 1), "points": len(pts) == 2 * nx * ny - nx + (n_plate - 1),
              "all_points_used": len(used) == len(pts), "wall_edges": len(wall) == 2 * n_plate,
              "far_edges": len(far) == 2 * (nx - 1) + 4 * (ny - 1), "flipped_lower_cells": flipped == (nx - 1) * (ny - 1)}
    if level != "L1":
        x1, y1, le1, te1, _ = plate_mesh("L1", False)
        m = LEVELS[level]
        # L1's nodes are every m-th node of this level inside L1's extent (exact equality, same doubles).
        off_x = i_le - le1 * m
        checks["nested_x"] = all(xs[off_x + k * m] == x1[k] for k in range(len(x1)))
        checks["nested_y"] = all(ys[k * m] == y1[k] for k in range(len(y1)))
    if not all(checks.values()):
        sys.exit(f"p14: mesh checks failed: {checks}")
    stations = {str(i): plate_x(i / N_PLATE) for i in STATION_S}
    meta = {**params, "cells": len(elems), "points": len(pts), "nx": nx, "ny_side": ny, "i_le": i_le, "i_te": i_te,
            "plate_cells": n_plate, "checks": checks, "stations_x": stations, "sha256": sha256(path),
            "first_cells": {"plate_le": xs[i_le + 1] - xs[i_le], "upstream_le": xs[i_le] - xs[i_le - 1],
                            "plate_te": xs[i_te] - xs[i_te - 1], "wake_te": xs[i_te + 1] - xs[i_te],
                            "normal": ys[1] - ys[0]}}
    Path(path).with_name("mesh.json").write_text(json.dumps(meta, indent=2) + "\n")
    return meta

# ------------------------------------------------------------------------------------------------- runs (3.4)
def sh(args, log=None):
    cmd = ["/bin/bash", "-c", 'source "$0/Scripts/env.sh" >/dev/null 2>&1; exec "$@"', str(ROOT)] + [str(a) for a in args]
    if log is None:
        return subprocess.run(cmd, capture_output=True, text=True)
    with open(log, "w") as out:
        return subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT)

def staged_hashes():
    return {n: sha256(STAGE / p) if (STAGE / p).exists() else None
            for n, p in (("aerotrace", "bin/aerotrace"), ("libAeroCore", "lib/libAeroCore.0.dylib"), ("SU2_CFD", "su2/SU2_CFD"))}

def config_lines(path):
    out = {}
    for line in Path(path).read_text().splitlines():
        if "=" in line and not line.startswith("%"):
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out

def run(name, level, limiter, domain2, cap):
    if level not in LEVELS or limiter not in ("default", "none") or cap <= 0:
        sys.exit("p14: run needs --level L1|L2|L3, --limiter default|none and a positive --cap")
    out = EVIDENCE / name
    if out.exists():
        sys.exit(f"p14: {out} exists; evidence is never overwritten")
    work = TEMP / f"{name}-{time.strftime('%Y%m%dT%H%M%S')}"
    work.mkdir(parents=True)
    print(f"p14: {name}: working in {work}", flush=True)
    meta = write_plate_mesh(work / "mesh.su2", level, domain2)
    case = json.loads(sh([CLI, "case", "default"]).stdout)
    case["name"] = f"P14 {name}: laminar flat plate 3 m, Re 1e5 per metre, {level}{' (domain doubled)' if domain2 else ''}, limiter {limiter}"
    case["solver"]["physics"] = "laminar"
    case["solver"]["iterations"] = cap
    case["solver"]["convergence"]["residualReduction"] = RESIDUAL_TARGET
    if limiter == "none":
        case["solver"]["numerics"]["limiter"] = "none"
    case["flow"].update({"speed": U, "alphaDeg": 0.0, "betaDeg": 0.0})
    case["fluid"].update({"mode": "manual", "temperature": 288.15, "pressure": 101325.0, "density": RHO,
                          "dynamicViscosity": MU})
    case["reference"].update({"mode": "manual", "length": LREF, "area": LREF, "momentOrigin": [0.0, 0.0, 0.0]})
    (work / "case.json").write_text(json.dumps(case, indent=2) + "\n")
    before = staged_hashes()
    t0 = time.time()
    code = sh([CLI, "solve", "run", "--case", work / "case.json", "--mesh", work / "mesh.su2", "--dir", work / "run"],
              log=work / "solve-run.log").returncode
    seconds = round(time.time() - t0, 1)
    after = staged_hashes()
    rundir = work / "run"
    cfg = config_lines(rundir / "config.cfg") if (rundir / "config.cfg").exists() else {}
    want = {"SOLVER": "INC_NAVIER_STOKES", "MARKER_HEATFLUX": "( wall, 0.0 )", "MARKER_FAR": "( farfield )",
            "SLOPE_LIMITER_FLOW": "VENKATAKRISHNAN" if limiter == "default" else "NONE",
            "CONV_FIELD": "REL_RMS_PRESSURE", "INC_NONDIM": "INITIAL_VALUES", "ITER": str(cap)}
    if limiter == "default":
        want["VENKAT_LIMITER_COEFF"] = "0.05"
    config_ok = {k: cfg.get(k) == v for k, v in want.items()}
    config_ok["MU_CONSTANT"] = abs(float(cfg.get("MU_CONSTANT", "nan")) - MU) <= 1e-12 * MU
    status = sh([CLI, "solve", "status", rundir, "--case", work / "case.json"])
    (rundir / "status.json").write_text(status.stdout or status.stderr)
    log = (rundir / "solver.log").read_text(errors="replace") if (rundir / "solver.log").exists() else ""
    record = {"name": name, "level": level, "limiter": limiter, "domain2": domain2, "cap": cap,
              "residual_target": RESIDUAL_TARGET, "re_per_m": RE_M, "plate_length": LP, "mu": MU, "speed": U, "density": RHO,
              "solve_run_exit": code, "seconds": seconds, "su2_exit_success": "Exit Success (SU2_CFD)" in log,
              "config_checks": config_ok, "binaries_before": before, "binaries_after": after,
              "mesh_sha256": meta["sha256"], "workdir": str(work), "finished": time.strftime("%Y-%m-%dT%H:%M:%S")}
    (rundir / "run.json").write_text(json.dumps(record, indent=2) + "\n")
    out.mkdir(parents=True)
    for f in ["case.json", "mesh.su2", "mesh.json", "solve-run.log"]:
        shutil.copy2(work / f, out / f)
    for f in ["config.cfg", "solver.log", "history.csv", "forces_breakdown.dat", "surface_flow.vtu", "flow.vtu",
              "status.json", "run.json", "case.snapshot.json"]:
        if (rundir / f).exists():
            shutil.copy2(rundir / f, out / f)
    if not all(config_ok.values()):
        print(f"p14: {name}: CONFIG CHECK FAILED {config_ok}", flush=True)
    print(f"p14: {name}: solve run exit {code} in {seconds} s, SU2 exit success {record['su2_exit_success']}; "
          f"evidence in {out}", flush=True)

# ------------------------------------------------------------------------------------------------- report (3.5-3.7)
def criterion(hist, log=""):
    """Section 3.5, with the clarification of section 9 (item 10). Target branch: SU2 stopped at its target (its log
    says "All convergence criteria satisfied"; the history's last row is written one iteration after SU2's test, so
    the target is read on the last two rows) or the last row is at relrms[P] <= -10, and CD varies by <= 1e-9 over the
    last 100 rows. Cap branch: P13's criterion, n = 1000, with CD's span and extrapolated drift tightened to 1e-8.
    A run is converged if the branch for how it stopped passes; both branches are computed and shown for every run."""
    out = {"pass": False, "rows": len(hist)}
    if not hist:
        out["reason"] = "no history"
        return out
    out["last_relrms_p"] = hist[-1]["relrms[P]"]
    out["su2_stopped_at_target"] = "All convergence criteria satisfied" in log
    reached = out["su2_stopped_at_target"] or min(h["relrms[P]"] for h in hist[-2:]) <= -RESIDUAL_TARGET
    tail = hist[-100:]
    span = max(h["CD"] for h in tail) - min(h["CD"] for h in tail)
    target_ok = reached and len(tail) == 100 and span <= 1e-9
    c = P13.p13_criterion(hist, 1000)
    cd = c.get("CD", {})
    cap_ok = bool(c.get("pass")) and cd.get("span", math.inf) <= 1e-8 and cd.get("remaining_extrapolated", math.inf) <= 1e-8
    out.update({"branch": "target reached" if reached else "cap", "cd_span_last_100": span,
                "target_branch_pass": target_ok, "cap_branch_pass": cap_ok, "p13": c})
    out["pass"] = target_ok if reached else cap_ok
    return out

def wall_nodes(d, n_plate):
    """Section 3.6, the sides: upper = wall nodes at y = +0.0 (the shared end nodes included), lower = y = -0.0.
    Checks the counts (n_plate + 1 and n_plate - 1) and that every wall cell joins one side or a shared end node."""
    xy, cells, f = P13.read_vtu(d / "surface_flow.vtu")
    arr, nc = f["Skin_Friction_Coefficient"]
    cp = f["Pressure_Coefficient"][0]
    side = ["lo" if math.copysign(1.0, y) < 0 else "up" for x, y in xy]
    xs = [x for x, y in xy]
    ends = {i for i, x in enumerate(xs) if side[i] == "up" and (x == min(xs) or x == max(xs))}
    conn = cells["connectivity"][0]
    bad_cells = sum(1 for k in range(len(conn) // 2)
                    if side[conn[2 * k]] != side[conn[2 * k + 1]] and not ({conn[2 * k], conn[2 * k + 1]} & ends))
    up = sorted((xs[i], arr[nc * i], arr[nc * i + 1], cp[i]) for i in range(len(xy)) if side[i] == "up")
    lo = sorted((xs[i], arr[nc * i], arr[nc * i + 1], cp[i]) for i in range(len(xy)) if side[i] == "lo")
    checks = {"upper_count": len(up) == n_plate + 1, "lower_count": len(lo) == n_plate - 1,
              "cells_one_side": bad_cells == 0, "two_end_nodes": len(ends) == 2}
    return up, lo, checks

def dual_lengths(xs_exact):
    """Half of each adjacent wall edge, from the tool's double-precision plate coordinates (end nodes included)."""
    n = len(xs_exact)
    return [0.5 * ((xs_exact[k] - xs_exact[k - 1] if k > 0 else 0.0) + (xs_exact[k + 1] - xs_exact[k] if k + 1 < n else 0.0))
            for k in range(n)]

def quadrature(up, lo, plate_xs):
    """Sum over both sides of Cf_x times the dual length; each VTU node matched to the nearest exact plate x."""
    dl = dual_lengths(plate_xs)
    def side_sum(nodes):
        total, worst = 0.0, 0.0
        for x, cfx, _, _ in nodes:
            k = min(range(len(plate_xs)), key=lambda j: abs(plate_xs[j] - x)) if len(plate_xs) < 50 else \
                _nearest(plate_xs, x)
            worst = max(worst, abs(plate_xs[k] - x))
            total += cfx * dl[k]
        return total, worst
    su, wu = side_sum(up)
    sl, wl = side_sum(lo)
    return su + sl, max(wu, wl)

def _nearest(sorted_xs, x):
    import bisect
    j = bisect.bisect_left(sorted_xs, x)
    cands = [k for k in (j - 1, j) if 0 <= k < len(sorted_xs)]
    return min(cands, key=lambda k: abs(sorted_xs[k] - x))

def profile(d, x0):
    """u/U and v sqrt(Re_x)/U on the node column at x = x0 above the plate, against Blasius (3.6 item 3)."""
    xy, cells, f = P13.read_vtu(d / "flow.vtu")
    vel, nv = f["Velocity"]
    col = sorted((y, vel[nv * i], vel[nv * i + 1]) for i, (x, y) in enumerate(xy)
                 if abs(x - x0) <= 1e-6 * max(1.0, abs(x0)) and math.copysign(1.0, y) > 0)
    scale = math.sqrt(RE_M / x0)
    worst, at, n = 0.0, None, 0
    for y, u, v in col:
        eta = y * scale
        if eta > 8.0:
            continue
        n += 1
        fb, fpb = blasius_at(eta)
        if abs(u - fpb) > worst:
            worst, at = abs(u - fpb), eta
    vref = None
    if col:
        y, u, v = min(col, key=lambda r: abs(r[0] * scale - 8.0))
        eta_e = y * scale
        fb, fpb = blasius_at(eta_e)
        vref = {"eta": eta_e, "v_sqrtRex": v * math.sqrt(RE_M * x0), "blasius": 0.5 * (eta_e * fpb - fb)}
    farup = [vel[nv * i] for i, (x, y) in enumerate(xy) if x <= -X_OUT + 1e-6]
    return {"x": x0, "nodes_eta_le_8": n, "max_abs_u_error": worst, "at_eta": at, "v_edge": vref,
            "u_on_upstream_boundary": [min(farup), max(farup)] if farup else None}

def evaluate(d):
    rec = json.loads((d / "run.json").read_text())
    meta = json.loads((d / "mesh.json").read_text())
    log = (d / "solver.log").read_text(errors="replace") if (d / "solver.log").exists() else ""
    hist = P13.read_history(d / "history.csv") if (d / "history.csv").exists() else []
    r = {"run": d.name, "level": rec["level"], "limiter": rec["limiter"], "domain2": rec["domain2"],
         "cells": meta["cells"], "rows": len(hist), "seconds": rec["seconds"],
         "config_checks_pass": all(rec["config_checks"].values()), "binaries": rec["binaries_after"], "core_status": None}
    try:
        r["core_status"] = json.loads((d / "status.json").read_text()).get("state")
    except Exception:
        pass
    finite = bool(hist) and all(math.isfinite(v) for v in hist[-1].values())
    if "Exit Success (SU2_CFD)" not in log or not finite:
        r["state"] = "DIVERGED" if (hist and not finite) else "INTERRUPTED"
        return r
    crit = criterion(hist, log)
    r["criterion"] = crit
    r["state"] = "converged" if crit["pass"] else "NOT converged"
    r["cd_history"] = hist[-1]["CD"]
    r["cl_history"] = hist[-1]["CL"]
    xs, ys, i_le, i_te, _ = plate_mesh(rec["level"], rec["domain2"])
    plate_xs = xs[i_le:i_te + 1]
    up, lo, side_checks = wall_nodes(d, i_te - i_le)
    lw = {}
    for x, cfx, _, _ in lo:
        lw[_nearest(plate_xs, x)] = cfx
    sym = []
    for x, cfx, _, _ in up:
        k = _nearest(plate_xs, x)
        if WINDOW[0] <= x <= WINDOW[1] and k in lw:
            sym.append(abs(cfx - lw[k]) / abs(cfx))
    quad, match = quadrature(up, lo, plate_xs)
    sc = {"sides": side_checks, "sides_pass": all(side_checks.values()),
          "symmetry_max_rel": max(sym) if sym else None, "symmetry_pairs": len(sym),
          "symmetry_pass": bool(sym) and max(sym) <= 1e-4,
          "cf_quadrature_cd": quad, "cd_history": r["cd_history"], "node_match_max_dx": match,
          "quadrature_rel": abs(quad - r["cd_history"]) / abs(r["cd_history"])}
    sc["quadrature_pass"] = sc["quadrature_rel"] <= 1e-5
    sc["pass"] = sc["sides_pass"] and sc["symmetry_pass"] and sc["quadrature_pass"]
    r["self_checks"] = sc
    errs = [(x, cfx / cf_blasius(x) - 1.0) for x, cfx, _, _ in up if WINDOW[0] <= x <= WINDOW[1]]
    worst = max(errs, key=lambda e: abs(e[1]))
    r["cf_window"] = {"nodes": len(errs), "rms": math.sqrt(sum(e * e for _, e in errs) / len(errs)),
                      "max_abs": abs(worst[1]), "max_at_x": worst[0], "mean": sum(e for _, e in errs) / len(errs)}
    beyond = [(x, cfx / cf_blasius(x) - 1.0) for x, cfx, _, _ in up if BEYOND[0] < x <= BEYOND[1]]
    r["cf_beyond"] = {"nodes": len(beyond), "mean": sum(e for _, e in beyond) / len(beyond) if beyond else None,
                      "at": [(round(x, 4), e) for x, e in beyond[:: max(1, len(beyond) // 8)]]}
    st = {}
    for i, xst in meta["stations_x"].items():
        node = min(up, key=lambda n: abs(n[0] - xst))
        st[i] = {"x": xst, "x_node": node[0], "cf": node[1], "cf_blasius": cf_blasius(xst),
                 "err": node[1] / cf_blasius(xst) - 1}
    r["stations"] = st
    r["upper_cf"] = [(_nearest(plate_xs, x), x, cfx) for x, cfx, _, _ in up]
    b = blasius()
    ref = 2 * 2 * b["cf_coeff"] * math.sqrt(LP / RE_M) / LREF
    r["cd_total_vs_blasius"] = {"cd": r["cd_history"], "blasius_both_sides": ref, "ratio": r["cd_history"] / ref}
    r["cp_range_plate"] = [min(n[3] for n in up), max(n[3] for n in up)]
    if (d / "flow.vtu").exists():
        r["profile"] = profile(d, plate_x(PROFILE_STATION / N_PLATE))
    return r

def richardson(f1, f2, f3, r=2.0):
    """Section 3.6 item 2: mesh-converged, valid, or neither."""
    if abs(f2 - f3) / abs(f3) < 1e-4:
        return {"valid": True, "mesh_converged": True, "extrapolated": f3, "uncertainty_rel": 1e-4}
    if not ((f1 - f2) * (f2 - f3) > 0):
        return {"valid": False, "reason": "not monotone"}
    p = math.log(abs((f1 - f2) / (f2 - f3))) / math.log(r)
    if not 0.5 <= p <= 4.0:
        return {"valid": False, "reason": f"order {p:.3f} outside 0.5-4", "p": p}
    ext = f3 + (f3 - f2) / (r ** p - 1)
    gci = 1.25 * abs(f3 - f2) / (r ** p - 1) / abs(f3)
    return {"valid": True, "mesh_converged": False, "p": p, "extrapolated": ext, "gci_fine": gci}

def paired(a, n):
    """RMS over W of (Cf_A - Cf_N)/Cf_Blasius, nodes paired by their plate index (same mesh file)."""
    na = {k: c for k, x, c in n["upper_cf"]}
    vals = [(ca - na[k]) / cf_blasius(x) for k, x, ca in a["upper_cf"] if WINDOW[0] <= x <= WINDOW[1] and k in na]
    return math.sqrt(sum(v * v for v in vals) / len(vals)) if vals else None

def report():
    b = blasius()
    runs = [evaluate(d) for d in sorted(p for p in EVIDENCE.iterdir() if (p / "run.json").exists())] if EVIDENCE.exists() else []
    def pick(level, limiter, domain2=False):
        c = [r for r in runs if r["level"] == level and r["limiter"] == limiter and r["domain2"] == domain2]
        return c[-1] if c else None
    ok = lambda r: r is not None and r.get("state") == "converged"
    doc = {"specification": "Documentation/reports/validation-p14.md",
           "blasius": {k: b[k] for k in ("kappa", "beta", "cf_coeff", "cd_side_coeff", "checks")},
           "blasius_literature": {"kappa": 0.33205733621519630, "source": "Boyd 2008, SIAM Review 50(4):791-804",
                                  "agrees_9_digits": abs(b["kappa"] - 0.33205733621519630) < 5e-10},
           "runs": [{k: v for k, v in r.items() if k != "upper_cf"} for r in runs]}
    studies = {}
    for lim in ("default", "none"):
        trio = [pick(l, lim) for l in ("L1", "L2", "L3")]
        s = {"levels_converged": [ok(r) for r in trio]}
        if all(ok(r) for r in trio):
            s["self_checks_pass"] = all(r["self_checks"]["pass"] for r in trio)
            s["rms_by_level"] = [r["cf_window"]["rms"] for r in trio]
            s["stations"] = {}
            for i in trio[0]["stations"]:
                f1, f2, f3 = (r["stations"][i]["cf"] for r in trio)
                rich = richardson(f1, f2, f3)
                ref = trio[0]["stations"][i]["cf_blasius"]
                if rich.get("valid"):
                    rich["err_extrapolated"] = rich["extrapolated"] / ref - 1
                rich["spread_L1_L3_rel"] = (max(f1, f2, f3) - min(f1, f2, f3)) / ref
                s["stations"][i] = {"x": trio[0]["stations"][i]["x"], "cf": [f1, f2, f3], "blasius": ref, **rich}
        studies[lim] = s
    doc["studies"] = studies
    # Verdict (3.6): the first rule that applies decides.
    A, L3 = studies["default"], pick("L3", "default")
    a_runs = [pick(l, "default") for l in ("L1", "L2", "L3")]
    if any(r is not None and r.get("self_checks") and not r["self_checks"]["pass"] for r in a_runs):
        verdict, why = "❌ not evaluated", "a self-check failed"
    elif not all(A["levels_converged"]):
        verdict, why = "❌", "an A level did not converge: the mesh study is void"
    elif L3["cf_window"]["rms"] > 0.03:
        verdict, why = "❌", "L3's RMS error over W is above 3 %"
    else:
        good = [v for v in A["stations"].values() if v.get("valid")]
        conds = {"L3_rms_le_1pct": L3["cf_window"]["rms"] <= 0.01, "L3_max_le_2pct": L3["cf_window"]["max_abs"] <= 0.02,
                 "3_of_4_stations_valid": len(good) >= 3,
                 "valid_stations_within_1pct": bool(good) and all(abs(v["err_extrapolated"]) <= 0.01 for v in good),
                 "L3_profile_le_0.01": L3.get("profile", {}).get("max_abs_u_error", 1.0) <= 0.01}
        verdict, why = ("✅" if all(conds.values()) else "⚠️"), conds
    doc["verdict"] = {"verdict": verdict, "conditions": why}
    # Limiter (3.7): the paired measure on the finest level where A and N both converge.
    lim, finest = {}, None
    for l in ("L1", "L2", "L3"):
        a, n = pick(l, "default"), pick(l, "none")
        lim[l] = {"A": a and a.get("state"), "N": n and n.get("state")}
        if ok(a) and ok(n):
            lim[l].update({"P_K_pct": 100 * paired(a, n), "delta_K_pp": 100 * (a["cf_window"]["rms"] - n["cf_window"]["rms"]),
                           "rms_A_pct": 100 * a["cf_window"]["rms"], "rms_N_pct": 100 * n["cf_window"]["rms"]})
            finest = l
        elif n is not None and n.get("state") != "converged":
            lim[l]["limiter_needed_for_robustness"] = True
    ratios = {}
    for l1, l2 in (("L1", "L2"), ("L2", "L3")):
        if "P_K_pct" in lim[l1] and "P_K_pct" in lim[l2] and lim[l2]["P_K_pct"] > 0:
            ratios[f"{l1}/{l2}"] = lim[l1]["P_K_pct"] / lim[l2]["P_K_pct"]
    rule = None
    if finest:
        rule = {"level": finest, "P_K_pct": lim[finest]["P_K_pct"], "costs_accuracy": lim[finest]["P_K_pct"] > 0.5,
                "fading": bool(ratios) and all(v >= 1.5 for v in ratios.values()), "ratios": ratios}
    doc["limiter"] = {"per_level": lim, "rule": rule}
    a2, d2 = pick("L2", "default"), pick("L2", "default", True)
    if ok(a2) and ok(d2):
        da = {k: c for k, x, c in a2["upper_cf"]}
        diffs = [c / da[k] - 1 for k, x, c in d2["upper_cf"] if WINDOW[0] <= x <= WINDOW[1] and k in da]
        doc["domain"] = {"rms_rel": math.sqrt(sum(v * v for v in diffs) / len(diffs)), "nodes": len(diffs)}
    for target in (EVIDENCE, PUB):
        target.mkdir(parents=True, exist_ok=True)
        (target / "report.json").write_text(json.dumps(doc, indent=2) + "\n")
        write_markdown(doc, target / "report.md")
    print(json.dumps({"verdict": doc["verdict"], "limiter_rule": rule}, indent=2))

def fmt(v, n=5):
    return "—" if v is None else f"{v:.{n}g}" if isinstance(v, float) else str(v)

def write_markdown(doc, path):
    b = doc["blasius"]
    L = ["# P14 Part A — laminar flat plate against Blasius (report)", "",
         "Written by `Validation/tools/p14_validation.py report` from SU2's own files; the rules are those of",
         "`Documentation/reports/validation-p14.md` sections 3.5-3.7, registered before any run.", "",
         f"Blasius (own RK4 solve): f''(0) = {b['kappa']:.10f}, beta = {b['beta']:.8f}, Cf sqrt(Re_x) = {b['cf_coeff']:.8f}, "
         f"per-side CD sqrt(Re_L) = {b['cd_side_coeff']:.8f}; f'(20) - 1 = {b['checks']['fp_end_minus_1']:.2e}. "
         f"Literature (Boyd 2008): 0.33205733621519630; nine digits agree: {doc['blasius_literature']['agrees_9_digits']}.", "",
         "Expected physical offset not in Blasius (section 3.3): +0.14 % to +0.39 % over the window "
         "(`Validation/tools/p14_displacement_estimate.py`).", "",
         "## Runs", "", "| Run | Level | Limiter | Domain x2 | Cells | Rows | Seconds | State | Core's state | CD | Cf RMS err | Cf max err (x) | Profile max |u err| |",
         "|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        cw = r.get("cf_window", {})
        L.append(f"| {r['run']} | {r['level']} | {r['limiter']} | {r['domain2']} | {r['cells']} | {r['rows']} | {r['seconds']} | "
                 f"{r['state']} | {r.get('core_status')} | {fmt(r.get('cd_history'), 7)} | "
                 f"{fmt(100 * cw['rms'], 4) + ' %' if cw else '—'} | "
                 f"{(fmt(100 * cw['max_abs'], 4) + ' % (' + fmt(cw['max_at_x'], 4) + ')') if cw else '—'} | "
                 f"{fmt(r.get('profile', {}).get('max_abs_u_error'), 4)} |")
    L += ["", "## Self-checks", ""]
    for r in doc["runs"]:
        sc = r.get("self_checks")
        if sc:
            L.append(f"- {r['run']}: sides {sc['sides']} ({'pass' if sc['sides_pass'] else 'FAIL'}); "
                     f"symmetry max {fmt(sc['symmetry_max_rel'], 3)} over {sc['symmetry_pairs']} pairs ({'pass' if sc['symmetry_pass'] else 'FAIL'}); "
                     f"Cf quadrature {fmt(sc['cf_quadrature_cd'], 9)} against history CD {fmt(sc['cd_history'], 9)}, "
                     f"rel {fmt(sc['quadrature_rel'], 3)} ({'pass' if sc['quadrature_pass'] else 'FAIL'}; nodes matched within "
                     f"{fmt(sc['node_match_max_dx'], 2)} m)")
    for lim, s in doc["studies"].items():
        L += ["", f"## Stations, limiter {lim}", ""]
        if "stations" not in s:
            L.append(f"Not evaluated: levels converged {s['levels_converged']}.")
            continue
        L += ["| Node | x (m) | Cf L1 | Cf L2 | Cf L3 | Blasius | order p | extrapolated | its error | GCI fine | L1-L3 spread |",
              "|---|---|---|---|---|---|---|---|---|---|---|"]
        for i, v in s["stations"].items():
            L.append(f"| {i} | {fmt(v['x'], 5)} | {fmt(v['cf'][0], 6)} | {fmt(v['cf'][1], 6)} | {fmt(v['cf'][2], 6)} | "
                     f"{fmt(v['blasius'], 6)} | {'mesh-converged' if v.get('mesh_converged') else fmt(v.get('p'), 3)} | {fmt(v.get('extrapolated'), 6)} | "
                     f"{fmt(100 * v['err_extrapolated'], 3) + ' %' if 'err_extrapolated' in v else v.get('reason', '—')} | "
                     f"{fmt(100 * v['gci_fine'], 3) + ' %' if 'gci_fine' in v else '—'} | {fmt(100 * v['spread_L1_L3_rel'], 3)} % |")
    L += ["", "## Verdict (A runs)", "", f"**{doc['verdict']['verdict']}** — {doc['verdict']['conditions']}", "",
          "## The limiter default (3.7)", "", f"Per level: {doc['limiter']['per_level']}", "", f"Rule: {doc['limiter']['rule']}", ""]
    L += ["## Profile and beyond the window (reported)", ""]
    for r in doc["runs"]:
        pr = r.get("profile")
        if pr:
            L.append(f"- {r['run']}: u/U at x = {fmt(pr['x'], 5)} m, largest |u/U - f'| {fmt(pr['max_abs_u_error'], 3)} at eta "
                     f"{fmt(pr['at_eta'], 3)} ({pr['nodes_eta_le_8']} nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: "
                     f"{fmt(pr['v_edge']['v_sqrtRex'], 4) if pr['v_edge'] else '—'} against {fmt(pr['v_edge']['blasius'], 4) if pr['v_edge'] else '—'}; "
                     f"Cf/Cf_B - 1 over 0.8-2.0 m: mean {fmt(100 * r['cf_beyond']['mean'], 3) if r['cf_beyond']['mean'] is not None else '—'} %")
    L.append("")
    if "domain" in doc:
        L += ["## Domain check (L2, distances doubled)", "", f"RMS of Cf(D-L2)/Cf(A-L2) - 1 over the window: "
              f"{fmt(100 * doc['domain']['rms_rel'], 3)} % ({doc['domain']['nodes']} nodes)", ""]
    L += ["## Total drag (reported, not judged)", ""]
    for r in doc["runs"]:
        if "cd_total_vs_blasius" in r:
            c = r["cd_total_vs_blasius"]
            L.append(f"- {r['run']}: CD {fmt(c['cd'], 7)} against Blasius' both sides over 3 m, {fmt(c['blasius_both_sides'], 7)} (ratio {fmt(c['ratio'], 6)})")
    path.write_text("\n".join(L) + "\n")

def main(argv):
    if argv == ["blasius"]:
        b = blasius()
        print(json.dumps({k: b[k] for k in ("kappa", "beta", "cf_coeff", "cd_side_coeff", "checks", "eta_max", "h")}, indent=2))
        for eta in (1.0, 2.0, 3.0, 5.0):
            print("eta", eta, "f, f'", blasius_at(eta))
    elif len(argv) >= 3 and argv[0] == "mesh":
        dom = "--domain2" in argv
        rest = [a for a in argv[1:] if a != "--domain2"]
        out = Path(rest[1]); out.mkdir(parents=True, exist_ok=True)
        meta = write_plate_mesh(out / "mesh.su2", rest[0], dom)
        print(json.dumps({k: meta[k] for k in ("level", "domain2", "cells", "points", "checks", "stations_x", "first_cells",
                                                "b_up", "q", "x_min", "x_max", "y_max")}, indent=2))
    elif len(argv) >= 2 and argv[0] == "run":
        name, args = argv[1], argv[2:]
        def opt(k, default=None):
            return args[args.index(k) + 1] if k in args else default
        run(name, opt("--level"), opt("--limiter", "default"), "--domain2" in args, int(opt("--cap", "0")))
    elif argv == ["report"]:
        report()
    else:
        print(__doc__)
        sys.exit(2)

if __name__ == "__main__":
    main(sys.argv[1:])
