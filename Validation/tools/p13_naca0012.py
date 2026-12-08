#!/usr/bin/python3 -I
"""P13: NACA 0012, 2-D RANS-SA, against NASA TMR's 2DN00 case.

Specification: Documentation/reports/validation-naca0012.md (decisions A-C, D-030).

  p13_naca0012.py run NAME --level L1|L2|L3 --alpha DEG [--iterations N] [--limiter none] [--cfl X] [--cfl-fixed] [--target ORDERS, default 14] [--crosscheck]
  p13_naca0012.py report

run     Meshes Validation/tracer/naca0012_2d.geo in the temp folder (TMR's airfoil, 500-chord far field, the airfoil
        rotated nose-up by alpha about the quarter chord, D-030), writes the case through the core's own defaults,
        runs SU2 through the CLI (`aerotrace.sh solve run`), asks the core for its verdict (`solve status`) and
        copies the evidence into Validation/runs/p13-naca0012-2026-12-07/NAME/. It never overwrites evidence.
        --crosscheck: one unrotated mesh and the core's config with one line changed (INC_VELOCITY_INIT in XY);
        SU2 is started from the job `solve prepare` prints.
report  Reads SU2's own output in every evidence folder (history.csv, forces_breakdown.dat, surface_flow.vtu; the
        core's results module does not read 2-D runs), compares with the TMR files in
        Validation/reference/tmr-2dn00/ and writes report.json, report.md and SVG plots there. Nothing is edited.

Standard library only; run with Apple's /usr/bin/python3.
"""
import array, bisect, json, math, os, re, shutil, struct, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "Scripts/aerotrace.sh"
GMSH = ROOT / "MeshingTools/gmsh-run.py"
RECIPE = ROOT / "Validation/tracer/naca0012_2d.geo"
REF = ROOT / "Validation/reference/tmr-2dn00"
EVIDENCE = ROOT / "Validation/runs/p13-naca0012-2026-12-07"
TEMP = Path(subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True).stdout.strip()) / "aerotrace-p13"

# Flow (specification facts 3 and 9): M 0.15 at 288.15 K, Re 6 million on a 1 m chord through a manual viscosity.
T0, P0, RHO = 288.15, 101325.0, 1.225
SPEED = 0.15 * math.sqrt(1.4 * 287.05 * T0)
MU = RHO * SPEED * 1.0 / 6.0e6
XQ = 0.25  # rotation centre and moment reference (quarter chord)

def level(name):
    """Section 4.1: every spacing divided by 1.5 per level; the growth ratio keeps 1.5x the layers per level."""
    f = {"L1": 1.5, "L2": 1.0, "L3": 1 / 1.5}[name]
    return {"lc_af": 0.005 * f, "lc_edge": 0.001 * f, "lc_far": 10 * f, "bl_first": 4e-6 * f,
            "bl_ratio": 1.15 ** f, "fan_n": round(9 / f), "bl_thick": 0.02, "npts": 200,
            "profile": 1, "r_far": 500}

def sh(args, log=None, cwd=None, env=None):
    """Runs a command with Scripts/env.sh sourced; returns the exit code (output to `log` when given)."""
    cmd = ["/bin/bash", "-c", 'source "$0/Scripts/env.sh" >/dev/null 2>&1; exec "$@"', str(ROOT)] + [str(a) for a in args]
    if log is None:
        return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)
    with open(log, "w") as out:
        return subprocess.run(cmd, cwd=cwd, env=env, stdout=out, stderr=subprocess.STDOUT).returncode

def sha256(path):
    import hashlib
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()

# ----------------------------------------------------------------------------------------------------------- run
def run(name, lev, alpha, iterations, limiter, crosscheck, cfl=None, cfl_fixed=False, target=14.0):
    out = EVIDENCE / name
    if out.exists():
        sys.exit(f"p13: {out} exists; evidence is never overwritten (choose another name)")
    # A unique temp folder per attempt: a stopped run's history is never deleted by a rerun (advisor, 2026-12-07).
    work = TEMP / f"{name}-{time.strftime('%Y%m%dT%H%M%S')}"
    work.mkdir(parents=True)
    print(f"p13: {name}: working in {work}", flush=True)
    params = level(lev)
    mesh_alpha = 0.0 if crosscheck else alpha
    gargs = [GMSH, RECIPE]
    for k, v in params.items():
        gargs += ["-setnumber", k, repr(v)]
    gargs += ["-setnumber", "alpha_deg", repr(mesh_alpha), "-setstring", "wall_name", "wall",
              "-setstring", "out_dir", f"{work}/", "-setstring", "out_base", "mesh", "-nt", "4",
              "-log", work / "gmsh.log", "-"]
    t0 = time.time()
    if sh(["/usr/bin/python3", "-I"] + gargs, log=work / "gmsh.out") != 0:
        sys.exit(f"p13: Gmsh failed (see {work}/gmsh.log)")
    head = {}
    with open(work / "mesh.su2") as f:
        for line in f:
            m = re.match(r"(NDIME|NELEM|NPOIN|NMARK)=\s*(\d+)", line)
            if m:
                head[m.group(1)] = int(m.group(2))
            if line.startswith("MARKER_TAG="):
                head.setdefault("markers", []).append(line.split("=", 1)[1].strip())
    version = re.search(r"\[Gmsh ([0-9.]+)", (work / "gmsh.log").read_text())
    mesh = {"level": lev, "alpha_deg": mesh_alpha, "params": params, "wall_name": "wall", "recipe": str(RECIPE.relative_to(ROOT)),
            "recipe_sha256": sha256(RECIPE), "sha256": sha256(work / "mesh.su2"), "gmsh": version.group(1) if version else None,
            "seconds": round(time.time() - t0, 1), **head}
    if head.get("NDIME") != 2 or head.get("markers") != ["wall", "farfield"]:
        sys.exit(f"p13: unexpected mesh header {head}")

    default = sh([CLI, "case", "default"])
    case = json.loads(default.stdout)
    case["name"] = f"P13 {name}: NACA 0012 2-D RANS-SA, {lev}, alpha {alpha} deg" + (" (cross-check)" if crosscheck else "")
    case["solver"]["physics"] = "ransSA"
    case["solver"]["iterations"] = iterations
    # Run rule of 2026-12-07 (specification section 5): new runs use an unreachable target, so the cap decides.
    case["solver"]["convergence"]["residualReduction"] = target
    if limiter:
        case["solver"]["numerics"]["limiter"] = limiter
    if cfl is not None:
        case["solver"]["numerics"]["cfl"] = cfl
    if cfl_fixed:
        case["solver"]["numerics"]["cflAdaptive"] = False
    case["fluid"].update({"mode": "manual", "temperature": T0, "pressure": P0, "density": RHO, "dynamicViscosity": MU})
    case["flow"].update({"speed": SPEED, "alphaDeg": alpha if crosscheck else 0.0, "betaDeg": 0.0})
    case["reference"].update({"mode": "manual", "length": 1.0, "area": 1.0, "momentOrigin": [XQ, 0.0, 0.0]})
    (work / "case.json").write_text(json.dumps(case, indent=2) + "\n")
    valid = sh([CLI, "case", "validate", work / "case.json"])
    if valid.returncode != 0:
        sys.exit(f"p13: the core refuses the case: {valid.stdout}{valid.stderr}")
    (work / "derived.json").write_text(sh([CLI, "case", "derived", work / "case.json"]).stdout)

    rundir = work / "run"
    t0 = time.time()
    if not crosscheck:
        code = sh([CLI, "solve", "run", "--case", work / "case.json", "--mesh", work / "mesh.su2", "--dir", rundir],
                  log=work / "solve-run.log")
        how = {"cli": "solve run", "exit": code}
    else:
        prep = sh([CLI, "solve", "prepare", "--case", work / "case.json", "--mesh", work / "mesh.su2", "--dir", rundir])
        if prep.returncode != 0:
            sys.exit(f"p13: solve prepare failed: {prep.stdout}{prep.stderr}")
        job = json.loads(prep.stdout)
        (work / "job.json").write_text(prep.stdout)
        cfg = rundir / "config.cfg"
        shutil.copy2(cfg, rundir / "config.core.cfg")
        lines = cfg.read_text().splitlines(keepends=True)
        a = math.radians(alpha)
        hits = [i for i, l in enumerate(lines) if l.startswith("INC_VELOCITY_INIT=")]
        if len(hits) != 1:
            sys.exit("p13: INC_VELOCITY_INIT not found exactly once")
        lines[hits[0]] = f"INC_VELOCITY_INIT= ( {SPEED * math.cos(a)!r}, {SPEED * math.sin(a)!r}, 0 )\n"
        cfg.write_text("".join(lines))
        old = (rundir / "config.core.cfg").read_text().splitlines()
        changed = [i for i, (x, y) in enumerate(zip(old, cfg.read_text().splitlines())) if x != y]
        if changed != [hits[0]] or len(old) != len(lines):
            sys.exit(f"p13: the cross-check changed more than one line: {changed}")
        env = dict(os.environ, **job.get("environment", {}))
        exe = job.get("executable") or job.get("program")
        argv = [exe] + job.get("arguments", [])
        with open(Path(job["workingDirectory"]) / job.get("log", "solver.log"), "w") as logf:
            code = subprocess.run(argv, cwd=job["workingDirectory"], env=env, stdout=logf, stderr=subprocess.STDOUT).returncode
        how = {"cli": "solve prepare + SU2 from its job, one config line changed", "exit": code, "changed_line": lines[hits[0]].strip()}
    how["seconds"] = round(time.time() - t0, 1)
    how["su2_exit_success"] = "Exit Success (SU2_CFD)" in (rundir / "solver.log").read_text(errors="replace")
    status = sh([CLI, "solve", "status", rundir, "--case", work / "case.json"])
    # The core's verdict with the app's default targets (4 orders), kept beside P13's own criterion (section 4.2).
    dflt = json.loads((work / "case.json").read_text())
    dflt["solver"]["convergence"]["residualReduction"] = 4.0
    (work / "case-default-targets.json").write_text(json.dumps(dflt, indent=2) + "\n")
    status_default = sh([CLI, "solve", "status", rundir, "--case", work / "case-default-targets.json"])

    out.mkdir(parents=True)
    (out / "status-default.json").write_text(status_default.stdout if status_default.stdout.strip()
                                             else json.dumps({"error": status_default.stderr}))
    (out / "mesh.json").write_text(json.dumps(mesh, indent=2) + "\n")
    (out / "run.json").write_text(json.dumps({"name": name, "level": lev, "alpha_deg": alpha, "crosscheck": crosscheck,
                                               "iterations_limit": iterations, "limiter": limiter or "default",
                                               "residual_target": target, "cfl": case["solver"]["numerics"]["cfl"],
                                               "cfl_adaptive": case["solver"]["numerics"]["cflAdaptive"], **how},
                                              indent=2) + "\n")
    (out / "status.json").write_text(status.stdout if status.stdout.strip() else json.dumps({"error": status.stderr}))
    for f in ["case.json", "case-default-targets.json", "derived.json", "gmsh.log", "solve-run.log", "job.json", "mesh.su2"]:
        if (work / f).exists():
            shutil.copy2(work / f, out / f)
    for f in ["config.cfg", "config.core.cfg", "solver.log", "history.csv", "forces_breakdown.dat", "surface_flow.vtu",
              "case.snapshot.json", "run-inputs.json"]:
        if (rundir / f).exists():
            shutil.copy2(rundir / f, out / f)
    print(f"p13: {name}: SU2 {'ok' if how['su2_exit_success'] else 'FAILED'} in {how['seconds']} s; evidence in {out}")

# -------------------------------------------------------------------------------------------------------- readers
def read_history(path):
    rows = list(csv_rows(path))
    return rows

def csv_rows(path):
    with open(path) as f:
        names = [h.strip().strip('"') for h in f.readline().split(",")]
        for line in f:
            vals = line.split(",")
            if len(vals) >= len(names):
                yield {n: float(v) for n, v in zip(names, vals)}

def read_breakdown(path):
    """The first 'Total CL:' etc. lines: total and pressure/friction parts (SU2 prints 6 decimals)."""
    out = {}
    for line in open(path):
        m = re.match(r"Total (CL|CD|CMz|CFx|CFy):\s*(\S+) \| Pressure \([^)]*\):\s*(\S+) \| Friction \([^)]*\):\s*(\S+)", line)
        if m and m.group(1) not in out:
            out[m.group(1)] = {"total": float(m.group(2)), "pressure": float(m.group(3)), "friction": float(m.group(4))}
    return out

def read_vtu(path):
    """SU2's binary appended VTU (raw encoding): points, line connectivity and point data by name."""
    data = open(path, "rb").read()
    start = data.index(b"<AppendedData")
    header = data[:start].decode("utf-8", "replace")
    enc = re.search(rb'<AppendedData encoding="(\w+)">\s*_', data)
    if enc.group(1) != b"raw" or 'byte_order="LittleEndian"' not in header:
        raise ValueError("unsupported VTU encoding")
    base = enc.end()
    hfmt, hsize = ("<Q", 8) if 'header_type="UInt64"' in header else ("<I", 4)
    types = {"Float32": "f", "Float64": "d", "Int32": "i", "Int64": "q", "UInt8": "B", "Int8": "b"}
    def block(section):
        m = re.search(rf"<{section}>(.*?)</{section}>", header, re.S)
        found = {}
        for dm in re.finditer(r"<DataArray([^>]*)>", m.group(1) if m else ""):
            attrs = dict(re.findall(r'(\w+)=\s*"([^"]*)"', dm.group(1)))
            off = int(attrs["offset"])
            n = struct.unpack_from(hfmt, data, base + off)[0]
            arr = array.array(types[attrs["type"]])
            arr.frombytes(data[base + off + hsize: base + off + hsize + n])
            found[attrs.get("Name", "")] = (arr, int(attrs.get("NumberOfComponents", "1")))
        return found
    pts = block("Points")[""][0]
    cells = block("Cells")
    fields = block("PointData")
    xy = [(pts[3 * i], pts[3 * i + 1]) for i in range(len(pts) // 3)]
    return xy, cells, fields

def to_airfoil_axes(x, y, alpha):
    """Undoes the recipe's nose-up rotation (D-030): counter-clockwise by alpha about the quarter chord."""
    a = math.radians(alpha)
    return XQ + (x - XQ) * math.cos(a) - y * math.sin(a), (x - XQ) * math.sin(a) + y * math.cos(a)

def wall_cp(run_dir, alpha):
    xy, cells, fields = read_vtu(run_dir / "surface_flow.vtu")
    cp = fields["Pressure_Coefficient"][0]
    conn = cells["connectivity"][0]
    segs = [(conn[2 * i], conn[2 * i + 1]) for i in range(len(conn) // 2)]
    # Pressure force from the Cp line (self-check, section 4.5): CF = -sum Cp_mid * n_out * ds, n_out for a CCW loop.
    area2 = sum(xy[i][0] * xy[j][1] - xy[j][0] * xy[i][1] for i, j in segs)
    sign = 1.0 if area2 > 0 else -1.0
    fx = fy = 0.0
    for i, j in segs:
        tx, ty = xy[j][0] - xy[i][0], xy[j][1] - xy[i][1]
        c = 0.5 * (cp[i] + cp[j])
        fx -= c * sign * ty
        fy -= c * sign * -tx
    upper, lower = [], []
    for (x, y), c in zip(xy, cp):
        xa, ya = to_airfoil_axes(x, y, alpha)
        (upper if ya >= 0 else lower).append((xa, c))
    # Skin friction (section 4.5: Cf against CFL3D). SU2's wall Cf is a vector, the tangential wall shear over the
    # dynamic pressure. Self-check, as for Cp: integrated along the wall it must reproduce SU2's friction drag (see
    # report(); SU2's friction force also holds the wall-normal viscous stress, which Cf leaves out).
    ffx = ffy = 0.0
    cf_upper = []
    if "Skin_Friction_Coefficient" in fields:
        arr, nc = fields["Skin_Friction_Coefficient"]
        cfv = [(arr[nc * i], arr[nc * i + 1]) for i in range(len(xy))]
        for i, j in segs:
            ds = math.hypot(xy[j][0] - xy[i][0], xy[j][1] - xy[i][1])
            ffx += 0.5 * (cfv[i][0] + cfv[j][0]) * ds
            ffy += 0.5 * (cfv[i][1] + cfv[j][1]) * ds
        # Signed Cf on the upper surface, as CFL3D's: the vector turned into the airfoil's axes, along the surface's
        # tangent from the nose to the trailing edge (TMR's analytic slope), so reversed flow reads negative.
        a = math.radians(alpha)
        for (x, y), (vx, vy) in zip(xy, cfv):
            xa, ya = to_airfoil_axes(x, y, alpha)
            if ya >= 0:
                tx, ty = tmr_upper_tangent(xa)
                cf_upper.append((xa, (vx * math.cos(a) - vy * math.sin(a)) * tx + (vx * math.sin(a) + vy * math.cos(a)) * ty))
    yplus = fields.get("Y_Plus", (None,))[0]
    return {"upper": sorted(upper), "lower": sorted(lower), "cfx_pressure": fx, "cfy_pressure": fy,
            "cf_upper": sorted(cf_upper), "cfx_friction": ffx, "cfy_friction": ffy,
            "yplus_max": max(yplus) if yplus else None, "yplus_mean": sum(yplus) / len(yplus) if yplus else None,
            "points": len(xy), "fields": sorted(fields)}

def zones(path):
    """TMR's Tecplot-like files: {zone title: [rows of floats]}."""
    out, cur = {}, None
    for line in open(path):
        s = line.strip()
        m = re.match(r'zone, t="([^"]*)"', s, re.I)
        if m:
            cur = m.group(1); out[cur] = []
        elif cur is not None and s and not s.startswith("#") and not s.lower().startswith("variables"):
            out[cur].append([float(v) for v in s.split()])
    return out

def interp(curve, x):
    xs = [p[0] for p in curve]
    i = bisect.bisect_left(xs, x)
    if i <= 0 or i >= len(xs):
        return None
    (x0, y0), (x1, y1) = curve[i - 1], curve[i]
    return y0 + (y1 - y0) * (x - x0) / (x1 - x0) if x1 != x0 else y0

def split_surfaces(rows):
    """A TMR Cp zone runs from the trailing edge round the leading edge and back: two halves, upper = lower Cp
    over 0.05 < x < 0.5 (any half at alpha = 0, which is symmetric)."""
    k = min(range(len(rows)), key=lambda i: rows[i][0])
    a, b = sorted((r[0], r[1]) for r in rows[:k + 1]), sorted((r[0], r[1]) for r in rows[k:])
    mean = lambda h: sum(c for x, c in h if 0.05 < x < 0.5) / max(1, sum(1 for x, c in h if 0.05 < x < 0.5))
    return (a, b) if mean(a) <= mean(b) else (b, a)

def tmr_half_thickness(x):
    """TMR's NACA 0012 (specification fact 10), sharp trailing edge at chord 1."""
    return 0.594689181 * (0.298222773 * math.sqrt(max(x, 0.0)) - 0.127125232 * x - 0.357907906 * x ** 2
                          + 0.291984971 * x ** 3 - 0.105174606 * x ** 4)

def tmr_upper_tangent(x):
    """Unit tangent of TMR's upper surface at x/c, pointing from the nose to the trailing edge (vertical at the nose)."""
    if x <= 0.0:
        return 0.0, 1.0
    s = 0.594689181 * (0.298222773 * 0.5 / math.sqrt(x) - 0.127125232 - 2 * 0.357907906 * x
                       + 3 * 0.291984971 * x ** 2 - 4 * 0.105174606 * x ** 3)
    n = math.sqrt(1.0 + s * s)
    return 1.0 / n, s / n

def cfl3d_pressure(upper, lower, alpha):
    """CFL3D's pressure force from its Cp round TMR's airfoil, as wall_cp integrates ours (midpoint rule,
    CF = -sum Cp n ds on a counter-clockwise loop: upper from the trailing edge to the nose, then lower back),
    turned into wind axes by alpha (TMR turns the free stream on one grid). Returns (CL, CD) of pressure."""
    loop = ([(x, tmr_half_thickness(x), c) for x, c in sorted(upper, reverse=True)] +
            [(x, -tmr_half_thickness(x), c) for x, c in sorted(lower)])
    fx = fy = 0.0
    for (x0, y0, c0), (x1, y1, c1) in zip(loop, loop[1:]):
        c = 0.5 * (c0 + c1)
        fx -= c * (y1 - y0)
        fy += c * (x1 - x0)
    a = math.radians(alpha)
    return -fx * math.sin(a) + fy * math.cos(a), fx * math.cos(a) + fy * math.sin(a)

def cp_compare(ours, ref, xmax=0.99):
    """Ours interpolated at the reference's x/c (x/c <= xmax), minus the reference: the RMS, the largest difference
    and where it lies, and the signed mean over 0.05 < x/c < 0.9 (away from the nose and the trailing edge)."""
    d = [(x, interp(ours, x) - c) for x, c in ref if x <= xmax and interp(ours, x) is not None]
    mid = [v for x, v in d if 0.05 < x < 0.9]
    aft = [v for x, v in d if x >= 0.05]
    big = max(d, key=lambda p: abs(p[1]), default=None)
    return {"n": len(d), "rms": math.sqrt(sum(v * v for x, v in d) / len(d)) if d else None,
            "max_abs": abs(big[1]) if big else None, "x_at_max": big[0] if big else None,
            "mean_mid": sum(mid) / len(mid) if mid else None,
            "rms_from_0.05": math.sqrt(sum(v * v for v in aft) / len(aft)) if aft else None}

def reversed_from(curve, x0=0.5):
    """The first x/c beyond x0 where a signed Cf curve turns negative (trailing-edge separation), or None. The
    trailing-edge vertex itself is left out: at a sharp corner it has no tangent, so its sign means nothing."""
    return next((x for x, c in sorted(curve) if x0 < x < 1.0 - 1e-6 and c < 0), None)

def p13_criterion(hist, n=1000):
    """P13's iterative-convergence criterion (specification 4.2, 2026-12-07), from SU2's own history:
    1. the worst relrms[P] over the last n iterations is <= -4 (the app's default drop, over the band);
    2. CL varies by <= 1e-5 and CD by <= 1e-6 over the last n iterations;
    3. the remaining drift extrapolated from consecutive n-iteration windows is <= 1e-4 (CL) and 1e-5 (CD)."""
    out = {"window": n, "pass": False}
    if len(hist) < 3 * n:
        out["reason"] = f"fewer than {3 * n} iterations"
        return out
    w2, w1, w0 = hist[-n:], hist[-2 * n:-n], hist[-3 * n:-2 * n]
    out["band_worst_relrms_p"] = max(h["relrms[P]"] for h in w2)
    ok = out["band_worst_relrms_p"] <= -4.0
    for q, span_lim, rem_lim in (("CL", 1e-5, 1e-4), ("CD", 1e-6, 1e-5)):
        span = max(h[q] for h in w2) - min(h[q] for h in w2)
        m0, m1, m2 = (sum(h[q] for h in w) / n for w in (w0, w1, w2))
        d_prev, d_last = abs(m1 - m0), abs(m2 - m1)
        if d_last < 1e-7:
            remaining = 0.0
        elif d_prev > 0 and d_last / d_prev < 1:
            ratio = d_last / d_prev
            remaining = d_last * ratio / (1 - ratio)
        else:
            remaining = math.inf
        out[q] = {"span": span, "last_window_change": d_last, "remaining_extrapolated": remaining,
                  "pass": span <= span_lim and remaining <= rem_lim}
        ok = ok and out[q]["pass"]
    out["pass"] = ok
    return out

# ------------------------------------------------------------------------------------------------------- report
def report():
    cfl3d = {int(round(r[0])): {"cl": r[1], "cd": r[2]} for r in zones_or_rows(REF / "n0012clcd_cfl3d_sa.dat")}
    band = {10: {"cl": (1.0891, 1.1000), "cd": (0.01225, 0.01245)}, 15: {"cl": (1.5446, 1.5642), "cd": (0.02073, 0.02159)},
            0: {"cl": None, "cd": (0.00812, 0.00830)}}   # TMR's seven codes (specification fact 12)
    cp_cfl3d = {int(t.split("=")[1]): split_surfaces(r) for t, r in zones(REF / "n0012cp_cfl3d_sa.dat").items()}
    # CFL3D's pressure part, from its own Cp round TMR's airfoil (a documented calculation); its friction part is the
    # total minus that. CL from its Cp must reproduce its total CL (the friction part of lift is small).
    cfl3d_parts = {}
    for ka, (up, lo) in cp_cfl3d.items():
        if ka in cfl3d:
            clp, cdp = cfl3d_pressure(up, lo, ka)
            cfl3d_parts[ka] = {"cl_from_cp": clp, "cl_total": cfl3d[ka]["cl"], "cd_pressure": cdp,
                               "cd_friction": cfl3d[ka]["cd"] - cdp, "cd_total": cfl3d[ka]["cd"]}
    cp_greg = {int(t.split("=")[1]): sorted((r[0], r[1]) for r in rows) for t, rows in zones(REF / "CP_Gregory_expdata.dat").items()}
    # CFL3D's signed Cf, upper surface only ("alpha=10, upper surface").
    cf_cfl3d = {int(t.split("=")[1].split(",")[0]): sorted((r[0], r[1]) for r in rows)
                for t, rows in zones(REF / "n0012cf_cfl3d_sa.dat").items()}
    ladson = {t: sorted(rows) for t, rows in zones(REF / "CLCD_Ladson_expdata.dat").items()}
    runs = []
    for d in sorted(p for p in EVIDENCE.iterdir() if (p / "run.json").exists()):
        meta = json.loads((d / "run.json").read_text())
        mesh = json.loads((d / "mesh.json").read_text())
        status = json.loads((d / "status.json").read_text() or "{}")
        target = json.loads((d / "case.json").read_text())["solver"]["convergence"]["residualReduction"]
        hist = read_history(d / "history.csv")
        last = hist[-1]
        win = hist[-100:]
        alpha = meta["alpha_deg"]
        a = math.radians(alpha)
        # Which axes SU2 used (advisor, D-030 check): CL from CFx/CFy with and without turning by alpha.
        cl_rot, cl_xy = -last["CFx"] * math.sin(a) + last["CFy"] * math.cos(a), last["CFy"]
        r = {"name": d.name, "level": meta["level"], "alpha": alpha, "crosscheck": meta["crosscheck"],
             "cells": mesh.get("NELEM"), "mesh_sha256": mesh.get("sha256"), "gmsh": mesh.get("gmsh"),
             "iterations": int(last["Inner_Iter"]) + 1, "limit": meta["iterations_limit"], "residual_target": target,
             "relrms_p": last.get("relrms[P]"), "su2_ok": meta.get("su2_exit_success"), "seconds": meta.get("seconds"),
             "core_residual_drop": status.get("residualDrop") if isinstance(status, dict) else None,
             "cl": last["CL"], "cd": last["CD"], "cmz": last.get("CMz"),
             "cl_window": max(h["CL"] for h in win) - min(h["CL"] for h in win),
             "cd_window": max(h["CD"] for h in win) - min(h["CD"] for h in win),
             "cl_axes_check": {"CL": last["CL"], "turned_by_alpha": cl_rot, "plain_y": cl_xy}}
        bd = read_breakdown(d / "forces_breakdown.dat")
        r["breakdown"] = bd
        # Section 4.2 (rule of 2026-12-07): only a run P13's iterative-convergence criterion accepts gives error figures.
        r["p13_convergence"] = p13_criterion(hist)
        r["converged"] = r["p13_convergence"]["pass"]
        r["verdict"] = status.get("state") if isinstance(status, dict) else "unknown"
        sd = d / "status-default.json"
        r["verdict_default_targets"] = (json.loads(sd.read_text()).get("state") if sd.exists() else None)
        r["cl_axes"] = ("turned by AOA" if abs(last["CL"] - cl_rot) < 1e-9 else
                        "plain Y" if abs(last["CL"] - cl_xy) < 1e-9 else "neither")
        w = wall_cp(d, 0.0 if meta["crosscheck"] else alpha)
        # Cp self-check (section 4.5) in the frame SU2 used, read from the run (r["cl_axes"]), never assumed.
        b = math.radians(alpha if (meta["crosscheck"] and r["cl_axes"] == "turned by AOA") else 0.0)
        cl_p = -w["cfx_pressure"] * math.sin(b) + w["cfy_pressure"] * math.cos(b)
        cd_p = w["cfx_pressure"] * math.cos(b) + w["cfy_pressure"] * math.sin(b)
        cp_max = max(c for x, c in w["upper"] + w["lower"])
        r["cp_selfcheck"] = {"cl_pressure_from_cp": cl_p, "cl_pressure_su2": bd["CL"]["pressure"],
                             "cd_pressure_from_cp": cd_p, "cd_pressure_su2": bd["CD"]["pressure"],
                             "integral_pass": abs(cl_p - bd["CL"]["pressure"]) <= max(0.01 * abs(bd["CL"]["pressure"]), 1e-3)
                             and abs(cd_p - bd["CD"]["pressure"]) <= max(0.01 * abs(bd["CD"]["pressure"]), 1e-4),
                             # an offset in Cp cancels round the contour; the stagnation value does not (advisor)
                             "cp_max": cp_max, "stagnation_pass": abs(cp_max - 1.0) <= 0.02}
        r["cp_selfcheck"]["pass"] = r["cp_selfcheck"]["integral_pass"] and r["cp_selfcheck"]["stagnation_pass"]
        # Cf self-check, in the same frame: the wall's Cf integrated reproduces SU2's friction drag within 1 %, which
        # confirms Cf's normalisation and our handling of its axes (specification 4.5). The friction part of CL (about
        # 1e-4) is reported but not tested, a change made after it failed on (a)'s L2 run at 10 deg: from Cf 0.000105
        # in both frames, from SU2 0.000175 in (a) and 0.000098 in (b). SU2's friction force also holds the
        # wall-normal viscous stress, which Cf leaves out; that this makes the difference is a hypothesis.
        cl_f = -w["cfx_friction"] * math.sin(b) + w["cfy_friction"] * math.cos(b)
        cd_f = w["cfx_friction"] * math.cos(b) + w["cfy_friction"] * math.sin(b)
        r["cf_selfcheck"] = {"cl_friction_from_cf": cl_f, "cl_friction_su2": bd["CL"]["friction"],
                             "cd_friction_from_cf": cd_f, "cd_friction_su2": bd["CD"]["friction"],
                             "pass": bool(w["cf_upper"])
                             and abs(cd_f - bd["CD"]["friction"]) <= 0.01 * abs(bd["CD"]["friction"])}
        r["yplus_max"], r["yplus_mean"], r["wall_points"] = w["yplus_max"], w["yplus_mean"], w["points"]
        ka = int(round(alpha))
        if ka in cp_cfl3d:
            r["cp_max_cfl3d"] = max(c for x, c in cp_cfl3d[ka][0] + cp_cfl3d[ka][1])
        if not r["converged"]:
            r["_cp"] = w
            runs.append(r)
            continue
        if ka in cfl3d:
            ref = cfl3d[ka]
            r["vs_cfl3d"] = {"dcl": r["cl"] - ref["cl"], "dcd_counts": (r["cd"] - ref["cd"]) * 1e4,
                             "dcl_pct": 100 * (r["cl"] - ref["cl"]) / ref["cl"] if ka else None,
                             "dcd_pct": 100 * (r["cd"] - ref["cd"]) / ref["cd"]}
            bb = band[ka]
            r["band"] = bb
            r["in_band"] = {"cl": (bb["cl"][0] <= r["cl"] <= bb["cl"][1]) if bb["cl"] else None,
                            "cd": bb["cd"][0] <= r["cd"] <= bb["cd"][1]}
        if ka in cp_cfl3d:
            up, lo = cp_cfl3d[ka]
            r["cp_vs_cfl3d"] = {"upper": cp_compare(w["upper"], up), "lower": cp_compare(w["lower"], lo),
                                "cp_min_ours": min(c for x, c in w["upper"]), "cp_min_cfl3d": min(c for x, c in up)}
        if ka in cp_greg:
            r["cp_vs_gregory_upper"] = cp_compare(w["upper"], cp_greg[ka], xmax=1.0)
        if ka in cf_cfl3d and w["cf_upper"]:
            r["cf_vs_cfl3d_upper"] = cp_compare(w["cf_upper"], cf_cfl3d[ka])
            r["cf_vs_cfl3d_upper"]["cfl3d_mean_mid"] = (sum(c for x, c in cf_cfl3d[ka] if 0.05 < x < 0.9) /
                                                       sum(1 for x, c in cf_cfl3d[ka] if 0.05 < x < 0.9))
            r["cf_vs_cfl3d_upper"]["reversed_from"] = {"ours": reversed_from(w["cf_upper"]),
                                                       "cfl3d": reversed_from(cf_cfl3d[ka])}
        r["vs_ladson"] = {}
        for grit, rows in ladson.items():
            curve_cl, curve_cd = [(x[0], x[1]) for x in rows], [(x[0], x[2]) for x in rows]
            cl_e, cd_e = interp(curve_cl, alpha), interp(curve_cd, alpha)
            r["vs_ladson"][grit] = {"cl": cl_e, "cd": cd_e,
                                    "dcl": r["cl"] - cl_e if cl_e is not None else None,
                                    "dcd_counts": (r["cd"] - cd_e) * 1e4 if cd_e is not None else None}
        r["_cp"] = w
        runs.append(r)
    # D-031: the main matrix is variant (b), the airfoil fixed and the flow turned (the cross-check runs); D-030's (a),
    # the airfoil rotated in its mesh, is the comparison. 0 deg is the same in both.
    for r in runs:
        r["variant"] = "shared" if r["alpha"] == 0 else ("b" if r["crosscheck"] else "a")
    def pick(var, level, alpha):
        """The converged run of a variant, level and angle (the latest if several), else the latest unconverged one."""
        c = [r for r in runs if r["variant"] in (var, "shared") and r["level"] == level and r["alpha"] == alpha]
        conv = [r for r in c if r["converged"]]
        return (conv or c or [None])[-1]
    studies = {}
    for var in ("b", "a"):
        by = {k: pick(var, k, 10.0) for k in ("L1", "L2", "L3")}
        unconv = [k for k, v in by.items() if v is not None and not v["converged"]]
        missing = [k for k, v in by.items() if v is None]
        if unconv:
            studies[var] = {"void": f"{', '.join(unconv)} at 10 deg NOT converged, so the mesh study gives no figure"}
            continue
        if missing:
            studies[var] = {"void": f"{', '.join(missing)} at 10 deg not run" + (" (L3 stopped by D-031)" if var == "a" else "")}
            continue
        ms = {"runs": {k: v["name"] for k, v in by.items()}}
        for q in ("cl", "cd"):
            f1, f2, f3 = by["L1"][q], by["L2"][q], by["L3"][q]
            mono = (f1 - f2) * (f2 - f3) > 0
            entry = {"L1": f1, "L2": f2, "L3": f3, "spread": max(f1, f2, f3) - min(f1, f2, f3), "monotone": mono}
            if mono and abs(f2 - f3) > 0:
                p = math.log(abs((f1 - f2) / (f2 - f3))) / math.log(1.5)
                entry["order"] = p
                entry["richardson"] = f3 + (f3 - f2) / (1.5 ** p - 1) if p > 0 else None
            ms[q] = entry
        studies[var] = ms
    cross = []
    for level, alpha in (("L1", 10.0), ("L2", 10.0), ("L2", 15.0)):
        a_, b_ = pick("a", level, alpha), pick("b", level, alpha)
        if a_ and b_ and a_["converged"] and b_["converged"]:
            cross.append({"level": level, "alpha": alpha, "a": a_["name"], "b": b_["name"], "dcl": b_["cl"] - a_["cl"],
                          "dcd_counts": (b_["cd"] - a_["cd"]) * 1e4, "b_su2_axes": b_["cl_axes"]})
    doc = {"runs": [{k: v for k, v in r.items() if k != "_cp"} for r in runs], "main_variant": "b (D-031)",
           "mesh_study_alpha10": studies, "b_minus_a": cross, "cfl3d_parts": cfl3d_parts}
    (EVIDENCE / "report.json").write_text(json.dumps(doc, indent=2, default=str) + "\n")
    write_markdown(doc, EVIDENCE / "report.md")
    plots(runs, cp_cfl3d, cp_greg, cfl3d, ladson, cf_cfl3d)
    # The evidence folder is git-ignored (mirrored to the T7 as data); the report and plots are also kept tracked.
    pub = ROOT / "Documentation/reports/validation-naca0012"
    pub.mkdir(exist_ok=True)
    for old in pub.glob("*.svg"):
        old.unlink()
    for f in ["report.md", "report.json"] + [p.name for p in EVIDENCE.glob("*.svg")]:
        shutil.copy2(EVIDENCE / f, pub / f)
    print(f"p13: report for {len(runs)} run(s) in {EVIDENCE} (copied to {pub.relative_to(ROOT)})")

def zones_or_rows(path):
    rows = []
    for line in open(path):
        s = line.strip()
        if s and not s.startswith("#") and not s.lower().startswith(("variables", "zone")):
            rows.append([float(v) for v in s.split()])
    return rows

def fmt(v, n=5):
    return "-" if v is None else (f"{v:.{n}g}" if isinstance(v, float) else str(v))

def write_markdown(doc, path):
    L = ["# P13 evidence report (generated by Validation/tools/p13_naca0012.py)", "",
         "| Run | Level | α | Cells | Iter. | relrms[P] | P13 convergence (section 4.2) | CL | CD | ΔCL vs CFL3D | ΔCD vs CFL3D (counts) | In 7-code range (CL, CD) |",
         "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        v = r.get("vs_cfl3d", {})
        band = r.get("in_band", {})
        pc = r["p13_convergence"]
        verdict = (("converged" if r["converged"] else "NOT converged") +
                   f" (worst residual {fmt(pc.get('band_worst_relrms_p'), 3)}; core: {r['verdict']}; "
                   f"core with default targets: {r['verdict_default_targets'] or '-'})")
        L.append(f"| {r['name']} | {r['level']} | {r['alpha']} ({r['variant']}) | {r['cells']} | {r['iterations']}/{r['limit']} | "
                 f"{fmt(r['relrms_p'], 3)} | {verdict} | "
                 f"{r['cl']:.5f} | {r['cd']:.5f} | {fmt(v.get('dcl'), 3)} | {fmt(v.get('dcd_counts'), 3)} | "
                 f"{fmt(band.get('cl'))}, {fmt(band.get('cd'))} |")
    L += ["", "Error figures are given for converged runs only. Cp self-check (integral and stagnation), y+, and Cp against CFL3D",
          "(x/c ≤ 0.99) and Gregory & O'Reilly:", "",
          "(ours minus the reference; \"max\" is the largest difference and the x/c where it lies; \"mean\" the signed mean over",
          "0.05 < x/c < 0.9):", "",
          "| Run | Cp self-check | Cp max (ours / CFL3D) | y+ max | y+ mean | Cp upper: RMS / max | Cp upper: mean | Cp lower: RMS / max | Cp min (ours / CFL3D) | vs Gregory: RMS / max | vs Gregory: mean |",
          "|---|---|---|---|---|---|---|---|---|---|---|"]
    rm = lambda e: "-" if not e else f"{fmt(e.get('rms'), 3)} / {fmt(e.get('max_abs'), 3)} at {fmt(e.get('x_at_max'), 3)}"
    mm = lambda e: "-" if not e else f"{e['mean_mid']:+.4f}" if e.get("mean_mid") is not None else "-"
    for r in doc["runs"]:
        c = r.get("cp_vs_cfl3d", {})
        s = r["cp_selfcheck"]
        L.append(f"| {r['name']} | {'pass' if s['pass'] else 'FAIL'} (integral {'ok' if s['integral_pass'] else 'off'}, stagnation {'ok' if s['stagnation_pass'] else 'off'}) | "
                 f"{fmt(s['cp_max'], 4)} / {fmt(r.get('cp_max_cfl3d'), 4)} | {fmt(r['yplus_max'], 3)} | {fmt(r['yplus_mean'], 3)} | "
                 f"{rm(c.get('upper'))} | {mm(c.get('upper'))} | {rm(c.get('lower'))} | "
                 f"{fmt(c.get('cp_min_ours'), 4)} / {fmt(c.get('cp_min_cfl3d'), 4)} | {rm(r.get('cp_vs_gregory_upper'))} | "
                 f"{mm(r.get('cp_vs_gregory_upper'))} |")
    L += ["", "Skin friction: the Cf self-check (SU2's wall Cf vectors, integrated along the wall, must reproduce its friction",
          "drag within 1 %; the friction part of CL also holds the wall-normal viscous stress, which Cf leaves out, so it is",
          "not tested) and the upper surface's signed Cf against CFL3D's (x/c ≤ 0.99; ours minus CFL3D; \"mean\" over 0.05 < x/c",
          "< 0.9, also in percent of CFL3D's mean there; Cf < 0 is reversed flow, looked for beyond x/c 0.5, the trailing-edge",
          "vertex left out), converged runs only for the comparison:", "",
          "| Run | Cf self-check: CD friction from Cf / SU2 | Cf upper: RMS / max | Cf upper: RMS from x/c 0.05 | Cf upper: mean | CFL3D's mean Cf, 0.05-0.9 | Cf < 0 from x/c (ours / CFL3D) |",
          "|---|---|---|---|---|---|---|"]
    # Cf's mean difference also as a percentage of CFL3D's mean Cf over the same band.
    cm = lambda e: ("-" if not e or e.get("mean_mid") is None else
                    f"{e['mean_mid']:+.2e} ({100 * e['mean_mid'] / e['cfl3d_mean_mid']:+.1f} %)")
    for r in doc["runs"]:
        s, c = r["cf_selfcheck"], r.get("cf_vs_cfl3d_upper")
        rev = (c or {}).get("reversed_from") or {}
        L.append(f"| {r['name']} | {'pass' if s['pass'] else 'FAIL'} ({s['cd_friction_from_cf']:.6f} / {s['cd_friction_su2']:.6f}) | "
                 f"{rm(c)} | {fmt((c or {}).get('rms_from_0.05'), 3)} | {cm(c)} | {fmt((c or {}).get('cfl3d_mean_mid'), 4)} | "
                 f"{fmt(rev.get('ours'), 4) if c else '-'} / {fmt(rev.get('cfl3d'), 4) if c else '-'} |")
    # Against the references, converged runs only (section 4.5).
    L += ["", "Against the references, converged runs only. CFL3D: SA on TMR's 897x257 grid; seven codes: TMR's SA range",
          "(no CL range at 0°); ΔCL in percent only where CL is not 0:", "",
          "| Run | α (variant) | CL | ΔCL vs CFL3D | ΔCL % | CD | ΔCD vs CFL3D (counts) | ΔCD % | Seven codes: CL | Seven codes: CD |",
          "|---|---|---|---|---|---|---|---|---|---|"]
    def rng(r, q):
        b = (r.get("band") or {}).get(q)
        return "-" if not b else f"{b[0]:.5g}-{b[1]:.5g}, {'inside' if r['in_band'][q] else 'outside'}"
    for r in doc["runs"]:
        v = r.get("vs_cfl3d")
        if v:
            L.append(f"| {r['name']} | {r['alpha']} ({r['variant']}) | {r['cl']:.5f} | {v['dcl']:+.5f} | "
                     f"{'-' if v['dcl_pct'] is None else format(v['dcl_pct'], '+.2f')} | {r['cd']:.6f} | {v['dcd_counts']:+.2f} | "
                     f"{v['dcd_pct']:+.2f} | {rng(r, 'cl')} | {rng(r, 'cd')} |")
    L += ["", "Ladson (NASA TM 4074; tripped, Re 6 million, M 0.15), interpolated to the run's α, converged runs only:", "",
          "| Run | α (variant) | Grit | Ladson CL | ΔCL | Ladson CD | ΔCD (counts) |", "|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        for grit, e in (r.get("vs_ladson") or {}).items():
            L.append(f"| {r['name']} | {r['alpha']} ({r['variant']}) | {grit} | {fmt(e['cl'], 4)} | "
                     f"{'-' if e['dcl'] is None else format(e['dcl'], '+.4f')} | {fmt(e['cd'], 4)} | "
                     f"{'-' if e['dcd_counts'] is None else format(e['dcd_counts'], '+.1f')} |")
    L += ["", "Force parts (SU2's forces_breakdown.dat, in wind axes):", "",
          "| Run | α (variant) | P13 | CL pressure | CL friction | CD pressure | CD friction |", "|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        b = r["breakdown"]
        L.append(f"| {r['name']} | {r['alpha']} ({r['variant']}) | {'converged' if r['converged'] else 'NOT converged'} | "
                 f"{b['CL']['pressure']:.6f} | {b['CL']['friction']:.6f} | {b['CD']['pressure']:.6f} | {b['CD']['friction']:.6f} |")
    L += ["", "CFL3D's parts: its Cp integrated round TMR's airfoil gives the pressure part (and must reproduce its CL); its",
          "friction part is the total minus that (a documented calculation):", "",
          "| α | CL total | CL from its Cp | CD total | CD pressure | CD friction |", "|---|---|---|---|---|---|"]
    for ka, p in sorted(doc.get("cfl3d_parts", {}).items(), key=lambda kv: int(kv[0])):
        L.append(f"| {ka} | {p['cl_total']:.5f} | {p['cl_from_cp']:.5f} | {p['cd_total']:.6f} | {p['cd_pressure']:.6f} | {p['cd_friction']:.6f} |")
    L += ["", "Convergence per run: P13's criterion (section 4.2) over the last 1,000 iterations, with the core's verdicts beside it",
          "(`status.json` with the run's own residual target; `status-default.json` with the app's default 4 orders):", "",
          "| Run | Iter./cap | Target (orders) | relrms[P] last | Worst, last 1,000 | CL span | CD span | CL drift left | CD drift left | ΔCL, last 100 | ΔCD, last 100 | P13 | Core | Core, default targets |",
          "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        pc = r["p13_convergence"]
        q = lambda k, f: fmt((pc.get(k) or {}).get(f), 3)
        L.append(f"| {r['name']} | {r['iterations']}/{r['limit']} | {fmt(r.get('residual_target'))} | {fmt(r['relrms_p'], 3)} | "
                 f"{fmt(pc.get('band_worst_relrms_p'), 3)} | {q('CL', 'span')} | {q('CD', 'span')} | "
                 f"{q('CL', 'remaining_extrapolated')} | {q('CD', 'remaining_extrapolated')} | {fmt(r['cl_window'], 3)} | "
                 f"{fmt(r['cd_window'], 3)} | {'converged' if r['converged'] else 'NOT converged'} | {r['verdict']} | "
                 f"{r['verdict_default_targets'] or '-'} |")
    L += ["", "Variants (D-031): (b) the airfoil fixed and the flow turned, as the app computes, is the main result; (a) the",
          "airfoil rotated in its own mesh (D-030) is the comparison; 0° is shared."]
    for var, label in (("b", "main, (b)"), ("a", "comparison, (a)")):
        ms = doc["mesh_study_alpha10"].get(var, {})
        if "void" in ms:
            L += ["", f"Mesh study at α = 10°, {label}: void, {ms['void']}."]
        elif ms:
            L += ["", f"Mesh study at α = 10°, {label} (refinement 1.5 per level; runs {ms['runs']}):", "",
                  "| | L1 | L2 | L3 | spread | monotone | order | Richardson |", "|---|---|---|---|---|---|---|---|"]
            for q in ("cl", "cd"):
                e = ms[q]
                L.append(f"| {q.upper()} | {e['L1']:.5f} | {e['L2']:.5f} | {e['L3']:.5f} | {e['spread']:.2g} | {e['monotone']} | {fmt(e.get('order'), 3)} | {fmt(e.get('richardson'), 5)} |")
    if doc["b_minus_a"]:
        L += ["", "(b) minus (a), converged pairs:", "", "| Level | α | ΔCL | ΔCD (counts) | SU2's CL in (b) |", "|---|---|---|---|---|"]
        for x in doc["b_minus_a"]:
            L.append(f"| {x['level']} | {x['alpha']} | {x['dcl']:.4f} | {x['dcd_counts']:.1f} | {x['b_su2_axes']} |")
    path.write_text("\n".join(L) + "\n")

def svg(path, title, xlabel, ylabel, series, invert_y=False, xr=None, yr=None):
    """A plain SVG line/point plot: series = [(label, points, colour, 'line'|'dots')]."""
    esc = lambda s: s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")   # text must be valid XML
    title, xlabel, ylabel = esc(title), esc(xlabel), esc(ylabel)
    series = [(esc(label), pts, colour, kind) for label, pts, colour, kind in series]
    W, H, l, r_, t, b = 640, 420, 70, 20, 40, 50
    xs = [p[0] for s in series for p in s[1]]; ys = [p[1] for s in series for p in s[1]]
    x0, x1 = xr or (min(xs), max(xs)); y0, y1 = yr or (min(ys), max(ys))
    if invert_y:
        y0, y1 = y1, y0
    X = lambda x: l + (x - x0) / (x1 - x0) * (W - l - r_)
    Y = lambda y: t + (y1 - y) / (y1 - y0) * (H - t - b)
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="Helvetica,Arial" font-size="12">',
           f'<rect width="{W}" height="{H}" fill="white"/>', f'<text x="{W/2}" y="20" text-anchor="middle" font-size="14">{title}</text>',
           f'<rect x="{l}" y="{t}" width="{W-l-r_}" height="{H-t-b}" fill="none" stroke="#444"/>']
    for k in range(6):
        xv = x0 + (x1 - x0) * k / 5; yv = y0 + (y1 - y0) * k / 5
        out.append(f'<text x="{X(xv):.1f}" y="{H-b+16}" text-anchor="middle">{xv:.3g}</text>')
        out.append(f'<text x="{l-6}" y="{Y(yv)+4:.1f}" text-anchor="end">{yv:.3g}</text>')
    out.append(f'<text x="{W/2}" y="{H-12}" text-anchor="middle">{xlabel}</text>')
    out.append(f'<text x="16" y="{H/2}" text-anchor="middle" transform="rotate(-90 16 {H/2})">{ylabel}</text>')
    for n, (label, pts, colour, kind) in enumerate(series):
        if kind == "line":
            out.append('<polyline fill="none" stroke="%s" stroke-width="1.5" points="%s"/>' % (colour, " ".join(f"{X(x):.1f},{Y(y):.1f}" for x, y in pts)))
        else:
            out += [f'<circle cx="{X(x):.1f}" cy="{Y(y):.1f}" r="2.5" fill="none" stroke="{colour}"/>' for x, y in pts]
        out.append(f'<text x="{W-r_-8}" y="{t+16+14*n}" text-anchor="end" fill="{colour}">{label}</text>')
    out.append("</svg>")
    path.write_text("\n".join(out) + "\n")

def plots(runs, cp_cfl3d, cp_greg, cfl3d, ladson, cf_cfl3d):
    # The main variant (b) on L2 (D-031): per angle the latest converged run; 0 deg is shared.
    for old in EVIDENCE.glob("*.svg"):   # no stale plot of a run that no longer qualifies
        old.unlink()
    main = {}
    for r in runs:
        if r["variant"] in ("b", "shared") and r["level"] == "L2" and r["converged"]:
            main[int(round(r["alpha"]))] = r
    for r in main.values():
        ka = int(round(r["alpha"]))
        w = r["_cp"]
        series = [("AEROTRACE (SU2, L2), upper", w["upper"], "#d62728", "line"), ("AEROTRACE, lower", w["lower"], "#ff9896", "line")]
        if ka in cp_cfl3d:
            series += [("CFL3D SA, upper", cp_cfl3d[ka][0], "#1f77b4", "line"), ("CFL3D SA, lower", cp_cfl3d[ka][1], "#aec7e8", "line")]
        if ka in cp_greg:
            series.append(("Gregory & O'Reilly (Re 2.88M)", cp_greg[ka], "#2ca02c", "dots"))
        svg(EVIDENCE / f"cp-alpha{ka}.svg", f"NACA 0012, alpha = {ka} deg: Cp", "x/c", "Cp", series, invert_y=True, xr=(0, 1))
        if ka in cf_cfl3d and w["cf_upper"]:
            # From x/c 0.02, so the nose's peak does not flatten the rest of the curve, to 0.99 as compared (CFL3D's
            # file flags its values very near the trailing edge; our trailing-edge vertex has no tangent).
            svg(EVIDENCE / f"cf-alpha{ka}.svg", f"NACA 0012, alpha = {ka} deg: Cf, upper surface (x/c 0.02 to 0.99)", "x/c", "Cf",
                [("AEROTRACE (SU2, L2)", [p for p in w["cf_upper"] if 0.02 <= p[0] <= 0.99], "#d62728", "line"),
                 ("CFL3D SA", [p for p in cf_cfl3d[ka] if 0.02 <= p[0] <= 0.99], "#1f77b4", "line")], xr=(0, 1))
    l2 = sorted((r["alpha"], r["cl"], r["cd"]) for r in main.values())
    if l2:
        exp = ladson.get("80 grit", [])
        svg(EVIDENCE / "cl-alpha.svg", "NACA 0012: CL against alpha", "alpha (deg)", "CL",
            [("AEROTRACE (SU2, L2)", [(a, c) for a, c, d in l2], "#d62728", "dots"),
             ("CFL3D SA", sorted((a, v["cl"]) for a, v in cfl3d.items()), "#1f77b4", "dots"),
             ("Ladson, 80 grit", [(x[0], x[1]) for x in exp], "#2ca02c", "dots")])
        svg(EVIDENCE / "cd-cl.svg", "NACA 0012: CD against CL", "CL", "CD",
            [("AEROTRACE (SU2, L2)", [(c, d) for a, c, d in l2], "#d62728", "dots"),
             ("CFL3D SA", sorted((v["cl"], v["cd"]) for v in cfl3d.values()), "#1f77b4", "dots"),
             ("Ladson, 80 grit", [(x[1], x[2]) for x in exp], "#2ca02c", "dots")])

# --------------------------------------------------------------------------------------------------------- main
def main(argv):
    if len(argv) >= 2 and argv[0] == "run":
        name, opts = argv[1], argv[2:]
        def opt(flag, default=None):
            return opts[opts.index(flag) + 1] if flag in opts else default
        lev = opt("--level"); alpha = opt("--alpha")
        if lev not in ("L1", "L2", "L3") or alpha is None:
            sys.exit(__doc__)
        run(name, lev, float(alpha), int(opt("--iterations", "30000")), opt("--limiter"), "--crosscheck" in opts,
            float(opt("--cfl")) if opt("--cfl") else None, "--cfl-fixed" in opts, float(opt("--target", "14")))
    elif argv[:1] == ["report"]:
        report()
    else:
        sys.exit(__doc__)

if __name__ == "__main__":
    main(sys.argv[1:])
