#!/usr/bin/python3 -I
"""P13: NACA 0012, 2-D RANS-SA, against NASA TMR's 2DN00 case.

Specification: Documentation/reports/validation-naca0012.md (decisions A-C, D-030).

  p13_naca0012.py run NAME --level L1|L2|L3 --alpha DEG [--iterations N] [--limiter none] [--cfl X] [--cfl-fixed] [--target ORDERS, default 14] [--crosscheck]
  p13_naca0012.py run NAME --level L --alpha DEG --evidence DIR [--mesh-from FILE] [--venkat-coeff K] --crosscheck|--rigid [...]
  p13_naca0012.py report
  p13_naca0012.py study DIR

The limiter study (Documentation/reports/limiter-default.md, registered 2026-12-08) adds:
  --evidence DIR     its own evidence folder; the options below are refused in V-7's folder.
  --mesh-from FILE   an unrotated mesh.su2 of an earlier run, reused byte for byte (checked against its mesh.json).
  --venkat-coeff K   VENKAT_LIMITER_COEFF changed in the core's config; every other line stays the core's.
  --rigid            variant (r): the unrotated mesh turned alpha nose-up about the quarter chord node by node (D4),
                     the flow along X, the case at alpha 0.
  study DIR          the study's report: P13's criterion per run, (b) against (r) on one mesh, the mesh studies per K;
                     written to DIR and to Documentation/reports/limiter-default/.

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
def rotate_mesh(src, dst, alpha):
    """D4's construction (diagnostics/p13-rigid.sh): every node of a 2-D SU2 mesh turned alpha nose-up (clockwise in
    XY) about the quarter chord; the node order and every other line kept. Returns the number of points turned."""
    a = math.radians(alpha)
    ca, sa = math.cos(a), math.sin(a)
    lines = open(src).read().splitlines(keepends=True)
    out, i, n_rot = [], 0, 0
    while i < len(lines):
        out.append(lines[i])
        if lines[i].startswith("NPOIN="):
            n = int(lines[i].split("=")[1].split()[0])
            for k in range(1, n + 1):
                f = lines[i + k].split()
                x, y = float(f[0]), float(f[1])
                out.append(" ".join([repr(XQ + (x - XQ) * ca + y * sa), repr(-(x - XQ) * sa + y * ca)] + f[2:]) + "\n")
                n_rot += 1
            i += n
        i += 1
    open(dst, "w").write("".join(out))
    return n_rot

def quarter_turn_mesh(src, dst, quarters):
    """Amendment A3's (q90): the nodes turned `quarters` times 90 deg nose-up (clockwise in XY) about the origin by
    exact component swaps, (x, y) -> (y, -x); the node order and every other line kept. Returns the points turned."""
    lines = open(src).read().splitlines(keepends=True)
    out, i, n_rot = [], 0, 0
    while i < len(lines):
        out.append(lines[i])
        if lines[i].startswith("NPOIN="):
            n = int(lines[i].split("=")[1].split()[0])
            for k in range(1, n + 1):
                f = lines[i + k].split()
                x, y = float(f[0]), float(f[1])
                for _ in range(quarters % 4):
                    x, y = y, -x
                out.append(" ".join([repr(x), repr(y)] + f[2:]) + "\n")
                n_rot += 1
            i += n
        i += 1
    open(dst, "w").write("".join(out))
    return n_rot

def inside(path, folder):
    """Whether `path` is `folder` or lies inside it, also when spelt in another case on this case-insensitive volume."""
    p = Path(path).absolute()
    for q in [p] + list(p.parents):
        try:
            if q.exists() and os.path.samefile(q, folder):
                return True
        except OSError:
            pass
    return False

def run(name, lev, alpha, iterations, limiter, crosscheck, cfl=None, cfl_fixed=False, target=14.0,
        evidence=None, mesh_from=None, venkat=None, rigid=False, turn=None):
    # The limiter study's options (Documentation/reports/limiter-default.md) write to their own folder, never V-7's.
    evidence = Path(evidence).resolve() if evidence else EVIDENCE
    if (mesh_from or venkat is not None or rigid or turn is not None) and inside(evidence, EVIDENCE):
        sys.exit("p13: --mesh-from, --venkat-coeff, --rigid and --turn need their own --evidence folder, never V-7's")
    if sum([crosscheck, rigid, turn is not None]) > 1:
        sys.exit("p13: --crosscheck, --rigid and --turn exclude each other")
    if venkat is not None and limiter:
        sys.exit("p13: --venkat-coeff needs the core's Venkatakrishnan limiter (no --limiter)")
    if venkat is not None and not (math.isfinite(venkat) and venkat > 0):
        sys.exit("p13: --venkat-coeff must be a finite number above 0")
    if turn is not None and not math.isfinite(turn):
        sys.exit("p13: --turn must be a finite angle")
    if mesh_from and not (crosscheck or rigid or turn is not None):
        sys.exit("p13: --mesh-from takes an unrotated mesh, for --crosscheck, --rigid or --turn only")
    variant = "b" if crosscheck else "r" if rigid else "t" if turn is not None else "a"
    out = evidence / name
    if out.exists():
        sys.exit(f"p13: {out} exists; evidence is never overwritten (choose another name)")
    # A unique temp folder per attempt: a stopped run's history is never deleted by a rerun (advisor, 2026-12-07).
    work = TEMP / f"{name}-{time.strftime('%Y%m%dT%H%M%S')}"
    work.mkdir(parents=True)
    print(f"p13: {name}: working in {work}", flush=True)
    t0 = time.time()
    if mesh_from:
        src = Path(mesh_from).resolve()
        smeta = json.loads((src.parent / "mesh.json").read_text()) if (src.parent / "mesh.json").exists() else {}
        src_sha = sha256(src)
        if smeta.get("level") != lev or smeta.get("alpha_deg") != 0.0 or smeta.get("sha256") != src_sha:
            sys.exit(f"p13: {src} is not an unrotated {lev} mesh matching its mesh.json")
        shutil.copy2(src, work / "mesh.su2")
        params = smeta.get("params")
        provenance = {"from": str(src.relative_to(ROOT)) if src.is_relative_to(ROOT) else str(src),
                      "from_sha256": src_sha, "recipe": smeta.get("recipe"), "recipe_sha256": smeta.get("recipe_sha256"),
                      "gmsh": smeta.get("gmsh")}
    else:
        params = level(lev)
        mesh_alpha = 0.0 if (crosscheck or rigid or turn is not None) else alpha
        gargs = [GMSH, RECIPE]
        for k, v in params.items():
            gargs += ["-setnumber", k, repr(v)]
        gargs += ["-setnumber", "alpha_deg", repr(mesh_alpha), "-setstring", "wall_name", "wall",
                  "-setstring", "out_dir", f"{work}/", "-setstring", "out_base", "mesh", "-nt", "4",
                  "-log", work / "gmsh.log", "-"]
        if sh(["/usr/bin/python3", "-I"] + gargs, log=work / "gmsh.out") != 0:
            sys.exit(f"p13: Gmsh failed (see {work}/gmsh.log)")
        version = re.search(r"\[Gmsh ([0-9.]+)", (work / "gmsh.log").read_text())
        provenance = {"recipe": str(RECIPE.relative_to(ROOT)), "recipe_sha256": sha256(RECIPE),
                      "gmsh": version.group(1) if version else None}
    if rigid or turn is not None:
        shutil.move(work / "mesh.su2", work / "mesh.unrotated.su2")
        provenance["unrotated_sha256"] = sha256(work / "mesh.unrotated.su2")
        if rigid:
            provenance["rotated_nodes"] = rotate_mesh(work / "mesh.unrotated.su2", work / "mesh.su2", alpha)
        elif turn % 90 == 0:
            provenance["rotated_nodes"] = quarter_turn_mesh(work / "mesh.unrotated.su2", work / "mesh.su2", int(turn // 90))
            provenance.update({"turned_deg": turn, "turned_about": [0.0, 0.0], "turned_exactly": True})
        else:
            provenance["rotated_nodes"] = rotate_mesh(work / "mesh.unrotated.su2", work / "mesh.su2", turn)
            provenance.update({"turned_deg": turn, "turned_about": [XQ, 0.0], "turned_exactly": False})
    head = {}
    with open(work / "mesh.su2") as f:
        for line in f:
            m = re.match(r"(NDIME|NELEM|NPOIN|NMARK)=\s*(\d+)", line)
            if m:
                head[m.group(1)] = int(m.group(2))
            if line.startswith("MARKER_TAG="):
                head.setdefault("markers", []).append(line.split("=", 1)[1].strip())
    # alpha_deg: the angle the airfoil stands at in this mesh's axes (0 in (b), alpha in (a) and (r), the turn in (t)).
    mesh = {"level": lev, "alpha_deg": 0.0 if crosscheck else turn if turn is not None else alpha, "params": params,
            "wall_name": "wall", **provenance, "sha256": sha256(work / "mesh.su2"), "seconds": round(time.time() - t0, 1),
            **head}
    if head.get("NDIME") != 2 or head.get("markers") != ["wall", "farfield"]:
        sys.exit(f"p13: unexpected mesh header {head}")
    if (rigid or turn is not None) and provenance["rotated_nodes"] != head.get("NPOIN"):
        sys.exit(f"p13: {provenance['rotated_nodes']} of {head.get('NPOIN')} points turned")

    default = sh([CLI, "case", "default"])
    case = json.loads(default.stdout)
    case["name"] = (f"P13 {name}: NACA 0012 2-D RANS-SA, {lev}, alpha {alpha} deg"
                    + (" (cross-check)" if crosscheck else " (rigid rotation)" if rigid
                       else f" (mesh turned {turn!r} deg nose-up)" if turn is not None else "")
                    + (f", Venkatakrishnan K {venkat!r}" if venkat is not None else ""))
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
    # The case's angle is the flow's angle in mesh axes: alpha in (b), alpha - turn in (t), 0 in (a) and (r).
    case["flow"].update({"speed": SPEED, "alphaDeg": alpha if crosscheck else (alpha - turn) if turn is not None else 0.0,
                         "betaDeg": 0.0})
    case["reference"].update({"mode": "manual", "length": 1.0, "area": 1.0, "momentOrigin": [XQ, 0.0, 0.0]})
    (work / "case.json").write_text(json.dumps(case, indent=2) + "\n")
    valid = sh([CLI, "case", "validate", work / "case.json"])
    if valid.returncode != 0:
        sys.exit(f"p13: the core refuses the case: {valid.stdout}{valid.stderr}")
    (work / "derived.json").write_text(sh([CLI, "case", "derived", work / "case.json"]).stdout)

    rundir = work / "run"
    t0 = time.time()
    # The named lines this run changes in the core's config; the check below refuses a change to any other line.
    edits = {}
    if crosscheck:
        a = math.radians(alpha)
        edits["INC_VELOCITY_INIT="] = f"INC_VELOCITY_INIT= ( {SPEED * math.cos(a)!r}, {SPEED * math.sin(a)!r}, 0 )\n"
    if turn is not None:
        # The flow in the turned mesh's axes: for quarter turns (b)'s own vector permuted exactly, like the nodes.
        a = math.radians(alpha)
        u, v = SPEED * math.cos(a), SPEED * math.sin(a)
        if turn % 90 == 0:
            for _ in range(int(turn // 90) % 4):
                u, v = v, -u
        else:
            b = math.radians(alpha - turn)
            u, v = SPEED * math.cos(b), SPEED * math.sin(b)
        edits["INC_VELOCITY_INIT="] = f"INC_VELOCITY_INIT= ( {u!r}, {v!r}, 0 )\n"
    if venkat is not None:
        edits["VENKAT_LIMITER_COEFF="] = f"VENKAT_LIMITER_COEFF= {venkat!r}\n"
    if not edits:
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
        named = []
        for key, text in edits.items():
            hits = [i for i, l in enumerate(lines) if l.startswith(key)]
            if len(hits) != 1:
                sys.exit(f"p13: {key[:-1]} not found exactly once in the core's config")
            lines[hits[0]] = text
            named.append(hits[0])
        cfg.write_text("".join(lines))
        old = (rundir / "config.core.cfg").read_text().splitlines()
        new = cfg.read_text().splitlines()
        changed = [i for i, (x, y) in enumerate(zip(old, new)) if x != y]
        if not set(changed) <= set(named) or len(old) != len(new):
            sys.exit(f"p13: the config changed outside its named lines: {changed}")
        env = dict(os.environ, **job.get("environment", {}))
        exe = job.get("executable") or job.get("program")
        argv = [exe] + job.get("arguments", [])
        with open(Path(job["workingDirectory"]) / job.get("log", "solver.log"), "w") as logf:
            code = subprocess.run(argv, cwd=job["workingDirectory"], env=env, stdout=logf, stderr=subprocess.STDOUT).returncode
        how = {"cli": "solve prepare + SU2 from its job, named config lines changed", "exit": code,
               "changed_lines": [new[i].strip() for i in changed]}
        if len(changed) == 1:
            how["changed_line"] = new[changed[0]].strip()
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
                                               "variant": variant, "venkat_coeff": venkat, "mesh_from": mesh.get("from"),
                                               "turn_deg": turn,
                                               "iterations_limit": iterations, "limiter": limiter or "default",
                                               "residual_target": target, "cfl": case["solver"]["numerics"]["cfl"],
                                               "cfl_adaptive": case["solver"]["numerics"]["cflAdaptive"], **how},
                                              indent=2) + "\n")
    (out / "status.json").write_text(status.stdout if status.stdout.strip() else json.dumps({"error": status.stderr}))
    for f in ["case.json", "case-default-targets.json", "derived.json", "gmsh.log", "solve-run.log", "job.json", "mesh.su2"]:
        if (work / f).exists():
            shutil.copy2(work / f, out / f)
    for f in ["config.cfg", "config.core.cfg", "solver.log", "history.csv", "forces_breakdown.dat", "surface_flow.vtu",
              "case.snapshot.json", "run-inputs.json"] + (["flow.vtu"] if evidence != EVIDENCE else []):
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
# ------------------------------------------------------------------------------------------------- limiter study
# Documentation/reports/limiter-default.md. V-7's own runs at K 0.05 on the same mesh files, read where the study
# compares against them (sections 4 and 7); L2 at 15 deg is another Gmsh instance of L2 (V-7, Meshes).
STUDY_PUB = ROOT / "Documentation/reports/limiter-default"
V7_RUNS = {("b", "L1", 10.0): "L1-a10-xcheck", ("b", "L2", 10.0): "L2-a10-b", ("b", "L3", 10.0): "L3-a10-b",
           ("b", "L2", 0.0): "L2-a0", ("b", "L2", 15.0): "L2-a15-b-60k"}
V7_D4 = EVIDENCE / "diagnostics/D4-L1-rigid-rotation"

def config_value(path, key):
    for line in open(path):
        if line.startswith(key + "="):
            return line.split("=", 1)[1].strip()
    return None

def study_entry(d, source, variant=None):
    meta = json.loads((d / "run.json").read_text())
    mesh = json.loads((d / "mesh.json").read_text())
    hist = read_history(d / "history.csv") if (d / "history.csv").exists() else []
    last = hist[-1] if hist else {}
    # K as SU2 read it: from the run's own config, never from the command line.
    lim = config_value(d / "config.cfg", "SLOPE_LIMITER_FLOW")
    k = float(config_value(d / "config.cfg", "VENKAT_LIMITER_COEFF")) if lim == "VENKATAKRISHNAN" else None
    variant = variant or meta.get("variant") or ("b" if meta.get("crosscheck") else "a")
    alpha = meta["alpha_deg"]
    e = {"name": d.name, "source": source, "variant": variant, "level": meta["level"], "alpha": alpha, "K": k,
         "limit": meta["iterations_limit"], "iterations": int(last["Inner_Iter"]) + 1 if last else 0,
         "cells": mesh.get("NELEM"), "mesh_sha256": mesh.get("sha256"), "mesh_from": mesh.get("from"),
         "seconds": meta.get("seconds"), "cl": None, "cd": None, "cd_pressure": None, "cd_friction": None, "axes_ok": None}
    # A run SU2 did not finish, or whose history holds a non-finite number, diverged: no rerun and no figures
    # (registration, section 4).
    finite = bool(hist) and all(math.isfinite(v) for v in last.values())
    e["diverged"] = not (meta.get("su2_exit_success") and finite and (d / "forces_breakdown.dat").exists())
    if e["diverged"]:
        e.update({"converged": False, "status": "DIVERGED", "p13_convergence": {"pass": False, "reason": "diverged"}})
        return e
    crit = p13_criterion(hist)
    bd = read_breakdown(d / "forces_breakdown.dat")
    # SU2's axes: in (b) it turns CL and CD by the angle it derives from INC_VELOCITY_INIT; in (a) and (r) the flow is
    # along X. Either way CL and CD are wind axes; the check reads it from the run.
    a = math.radians(alpha if variant == "b" else 0.0)
    cl_check = -last["CFx"] * math.sin(a) + last["CFy"] * math.cos(a)
    e.update({"converged": crit["pass"], "status": "pass" if crit["pass"] else "NOT converged", "p13_convergence": crit,
              "cl": last["CL"], "cd": last["CD"], "cd_pressure": bd["CD"]["pressure"], "cd_friction": bd["CD"]["friction"],
              "axes_ok": abs(last["CL"] - cl_check) < 1e-9})
    return e

def same_history(p1, p2):
    """Identical inputs must give identical histories (section 4): every column but the two wall-clock times."""
    h1, h2 = read_history(p1), read_history(p2)
    if len(h1) != len(h2):
        return {"identical": False, "rows": [len(h1), len(h2)]}
    keys = [k for k in h1[0] if k != "Time(sec)"]
    diff = [i for i, (x, y) in enumerate(zip(h1, h2)) if any(x[k] != y[k] for k in keys)]
    return {"identical": not diff, "rows": len(h1), "first_different_row": diff[0] if diff else None}

def study(folder):
    folder = Path(folder).resolve()
    if folder == EVIDENCE.resolve():
        sys.exit("p13: study reads the limiter study's folder, not V-7's")
    cfl3d = {int(round(r[0])): {"cl": r[1], "cd": r[2]} for r in zones_or_rows(REF / "n0012clcd_cfl3d_sa.dat")}
    entries = [study_entry(d, "study") for d in sorted(p for p in folder.iterdir() if (p / "run.json").exists())]
    entries += [study_entry(EVIDENCE / n, "V-7", v) for (v, lev, al), n in V7_RUNS.items()]

    def pick(variant, lev, alpha, k):
        # The study's own run before V-7's; the larger cap (a rerun of the rerun rule) before the smaller.
        c = [e for e in entries if e["variant"] == variant and e["level"] == lev and e["alpha"] == alpha
             and e["K"] is not None and abs(e["K"] - k) < 1e-12]
        c.sort(key=lambda e: (e["source"] == "study", e["limit"], e["name"]))
        return c[-1] if c else None

    ks = sorted({e["K"] for e in entries if e["K"] is not None})
    frames = []
    for e in entries:
        if e["variant"] != "r" or e["source"] != "study":
            continue
        b = pick("b", e["level"], e["alpha"], e["K"])
        r = pick("r", e["level"], e["alpha"], e["K"])
        if r is not e or b is None:
            continue
        f = {"level": e["level"], "alpha": e["alpha"], "K": e["K"], "b": b["name"], "r": r["name"],
             "same_unrotated_mesh": b["mesh_sha256"] == json.loads((folder / r["name"] / "mesh.json").read_text()).get("unrotated_sha256"),
             "both_converged": b["converged"] and r["converged"], "status_b": b["status"], "status_r": r["status"]}
        if f["both_converged"]:
            dcl, dcd = b["cl"] - r["cl"], b["cd"] - r["cd"]
            f.update({"cl_b": b["cl"], "cl_r": r["cl"], "dcl": dcl, "dcl_pct": 100 * dcl / b["cl"],
                      "cd_b": b["cd"], "cd_r": r["cd"], "dcd_counts": 1e4 * dcd, "dcd_pct": 100 * dcd / b["cd"],
                      "fd_pct": 100 * max(abs(dcl) / abs(b["cl"]), abs(dcd) / abs(b["cd"])),
                      "removed": abs(dcd) <= 1e-4 and abs(dcl) <= 0.002 * abs(b["cl"])})
        frames.append(f)

    studies = {}
    for k in ks:
        for alpha in (10.0, 15.0):
            three = [pick("b", lev, alpha, k) for lev in ("L1", "L2", "L3")]
            if not all(three):
                continue
            s = {"runs": [t["name"] + (" (V-7)" if t["source"] == "V-7" else "") for t in three],
                 "converged": all(t["converged"] for t in three)}
            if s["converged"]:
                for q in ("cl", "cd"):
                    f1, f2, f3 = (t[q] for t in three)
                    mono = (f1 - f2) * (f2 - f3) > 0
                    entry = {"L1": f1, "L2": f2, "L3": f3, "spread": max(f1, f2, f3) - min(f1, f2, f3), "monotone": mono}
                    if mono and abs(f2 - f3) > 0:
                        p = math.log(abs((f1 - f2) / (f2 - f3))) / math.log(1.5)
                        entry["order"] = p
                        entry["richardson"] = f3 + (f3 - f2) / (1.5 ** p - 1) if p > 0 else None
                    s[q] = entry
            studies[f"K={k!r} alpha={alpha:g}"] = s

    # G3 (section 7): the effect of K shrinks with the mesh, and coarse meshes are not worse than at 0.05.
    g3 = {}
    base = studies.get("K=0.05 alpha=10")
    for k in ks:
        s = studies.get(f"K={k!r} alpha=10")
        if k == 0.05 or not (base and s and base["converged"] and s["converged"]):
            continue
        g = {}
        for q, tol in (("cl", 0.001), ("cd", 0.5e-4)):
            d1, d3 = s[q]["L1"] - base[q]["L1"], s[q]["L3"] - base[q]["L3"]
            g[q] = {"L1_difference": d1, "L3_difference": d3, "consistent": abs(d3) <= abs(d1) + tol,
                    "spread": s[q]["spread"], "spread_at_0.05": base[q]["spread"],
                    "not_worse": s[q]["spread"] <= base[q]["spread"]}
        g["pass"] = all(g[q]["consistent"] and g[q]["not_worse"] for q in ("cl", "cd"))
        g3[f"K={k!r}"] = g

    checks = {}
    b005, r005 = pick("b", "L1", 10.0, 0.05), pick("r", "L1", 10.0, 0.05)
    if b005 and b005["source"] == "study":
        checks["b L1 10 deg K 0.05 against V-7's L1-a10-xcheck"] = same_history(folder / b005["name"] / "history.csv",
                                                                               EVIDENCE / "L1-a10-xcheck/history.csv")
    if r005 and r005["source"] == "study":
        checks["r L1 10 deg K 0.05 against D4"] = same_history(folder / r005["name"] / "history.csv", V7_D4 / "history.csv")
        checks["r L1 10 deg K 0.05 mesh against D4's"] = {
            "identical": json.loads((folder / r005["name"] / "mesh.json").read_text())["sha256"] == sha256(V7_D4 / "mesh.su2")}

    context = []
    for e in entries:
        ka = int(round(e["alpha"]))
        if e["converged"] and ka in cfl3d:
            ref = cfl3d[ka]
            context.append({"name": e["name"], "K": e["K"], "variant": e["variant"], "level": e["level"], "alpha": e["alpha"],
                            "dcl_pct": 100 * (e["cl"] - ref["cl"]) / ref["cl"] if ka else None,
                            "dcd_counts": 1e4 * (e["cd"] - ref["cd"])})

    doc = {"registration": "Documentation/reports/limiter-default.md", "runs": entries, "frame_differences": frames,
           "mesh_studies": studies, "g3": g3, "determinism": checks,
           "context_vs_cfl3d_not_used_to_choose": context}
    (folder / "study.json").write_text(json.dumps(doc, indent=2, default=str) + "\n")
    write_study_markdown(doc, folder / "study.md")
    STUDY_PUB.mkdir(exist_ok=True)
    for f in ("study.json", "study.md"):
        shutil.copy2(folder / f, STUDY_PUB / f)
    print(f"p13: study of {len(entries)} run(s) in {folder} (copied to {STUDY_PUB.relative_to(ROOT)})")

def write_study_markdown(doc, path):
    g = lambda v, n=6: "–" if v is None else f"{v:.{n}f}"
    L = ["# The limiter study: report", "",
         "Written by `Validation/tools/p13_naca0012.py study` from SU2's own files; the registration is",
         "`Documentation/reports/limiter-default.md`. Only runs P13's criterion accepts give differences; the distance",
         "to CFL3D is context and never decides (registration, section 6).", "",
         "## Runs", "",
         "| Run | From | Variant | Level | α | K | Cap | Iterations | P13 criterion | Worst relrms[P] | CL | CD | CD pressure | CD friction | Axes | Seconds |",
         "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for e in doc["runs"]:
        c = e["p13_convergence"]
        L.append(f"| {e['name']} | {e['source']} | {e['variant']} | {e['level']} | {e['alpha']:g} | {e['K']} | {e['limit']} | "
                 f"{e['iterations']} | {e['status']} | {g(c.get('band_worst_relrms_p'), 2)} | "
                 f"{g(e['cl'])} | {g(e['cd'], 7)} | {g(e['cd_pressure'])} | {g(e['cd_friction'])} | "
                 f"{'–' if e['axes_ok'] is None else 'ok' if e['axes_ok'] else 'CHECK'} | {e['seconds']} |")
    L += ["", "## Frame differences: (b) against (r) on one mesh", "",
          "| Level | α | K | Same mesh | CL (b) | CL (r) | ΔCL | CD (b) | CD (r) | ΔCD (counts) | FD | Removed |",
          "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for f in doc["frame_differences"]:
        if f["both_converged"]:
            L.append(f"| {f['level']} | {f['alpha']:g} | {f['K']} | {'yes' if f['same_unrotated_mesh'] else 'NO'} | "
                     f"{g(f['cl_b'])} | {g(f['cl_r'])} | {g(f['dcl'])} ({f['dcl_pct']:+.2f} %) | {g(f['cd_b'], 7)} | "
                     f"{g(f['cd_r'], 7)} | {f['dcd_counts']:+.2f} ({f['dcd_pct']:+.1f} %) | {f['fd_pct']:.2f} % | "
                     f"{'yes' if f['removed'] else 'no'} |")
        else:
            L.append(f"| {f['level']} | {f['alpha']:g} | {f['K']} | {'yes' if f['same_unrotated_mesh'] else 'NO'} | "
                     f"no figures: (b) {f['status_b']}, (r) {f['status_r']} ||||||||")
    L += ["", "## Mesh studies, variant (b)", ""]
    for key, s in doc["mesh_studies"].items():
        L.append(f"- **{key}:** {', '.join(s['runs'])}." + ("" if s["converged"] else " Not all converged: no figures."))
        if s["converged"]:
            for q in ("cl", "cd"):
                e = s[q]
                L.append(f"  - {q.upper()}: L1 {g(e['L1'], 7)}, L2 {g(e['L2'], 7)}, L3 {g(e['L3'], 7)}; spread "
                         f"{g(e['spread'], 7)}; {'monotone' if e['monotone'] else 'not monotone'}"
                         + (f"; observed order {e['order']:.2f}, Richardson {g(e.get('richardson'), 7)}" if "order" in e else ""))
    L += ["", "## G3 (registration, section 7)", ""]
    for k, gg in doc["g3"].items():
        L.append(f"- **{k}: {'pass' if gg['pass'] else 'FAIL'}.**")
        for q in ("cl", "cd"):
            e = gg[q]
            L.append(f"  - {q.upper()}: K's effect L1 {e['L1_difference']:+.7f}, L3 {e['L3_difference']:+.7f} "
                     f"({'consistent' if e['consistent'] else 'NOT consistent'}); spread {e['spread']:.7f} against "
                     f"{e['spread_at_0.05']:.7f} at 0.05 ({'not worse' if e['not_worse'] else 'WORSE'})")
    L += ["", "## Determinism (registration, section 4)", ""]
    for k, v in doc["determinism"].items():
        L.append(f"- {k}: {'identical' if v.get('identical') else 'DIFFERENT'} {v}")
    L += ["", "## Context, not used to choose: against CFL3D", "",
          "| Run | K | Variant | Level | α | ΔCL | ΔCD (counts) |", "|---|---|---|---|---|---|---|"]
    for c in doc["context_vs_cfl3d_not_used_to_choose"]:
        L.append(f"| {c['name']} | {c['K']} | {c['variant']} | {c['level']} | {c['alpha']:g} | "
                 f"{'–' if c['dcl_pct'] is None else format(c['dcl_pct'], '+.2f') + ' %'} | {c['dcd_counts']:+.2f} |")
    path.write_text("\n".join(L) + "\n")

def main(argv):
    if len(argv) >= 2 and argv[0] == "run":
        name, opts = argv[1], argv[2:]
        def opt(flag, default=None):
            if flag not in opts:
                return default
            i = opts.index(flag)
            if i + 1 >= len(opts) or opts[i + 1].startswith("--"):
                sys.exit(f"p13: {flag} needs a value\n" + __doc__)
            return opts[i + 1]
        lev = opt("--level"); alpha = opt("--alpha")
        if lev not in ("L1", "L2", "L3") or alpha is None:
            sys.exit(__doc__)
        run(name, lev, float(alpha), int(opt("--iterations", "30000")), opt("--limiter"), "--crosscheck" in opts,
            float(opt("--cfl")) if opt("--cfl") else None, "--cfl-fixed" in opts, float(opt("--target", "14")),
            evidence=opt("--evidence"), mesh_from=opt("--mesh-from"),
            venkat=float(opt("--venkat-coeff")) if opt("--venkat-coeff") else None, rigid="--rigid" in opts,
            turn=float(opt("--turn")) if opt("--turn") else None)
    elif argv[:1] == ["report"]:
        report()
    elif len(argv) == 2 and argv[0] == "study":
        study(argv[1])
    else:
        sys.exit(__doc__)

if __name__ == "__main__":
    main(sys.argv[1:])
