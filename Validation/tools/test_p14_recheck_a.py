#!/usr/bin/python3 -I
"""Tests of Validation/tools/p14_recheck_a.py (P14 Part A's independent recomputation).

  test_p14_recheck_a.py SCRATCH_DIR

1. Blasius against the literature, the tool's registered beta, a halved step and the momentum integral.
2. The VTU reader on real SU2 output: the core's test files Source/Core/tests/data/su2-tiny/{surface_flow,flow}.vtu.
3. The plate's stations, window and beyond-window node counts against the specification and the report.
4. Richardson on an exact second-order sequence and on a non-monotone one.
5. A fabricated evidence folder (seven runs, SU2's layout and VTU format, Cf a known factor times Blasius, the profile
   a known factor times f'): every recomputed figure against the factor put in, then `evidence` end to end against the
   real report.json (its comparisons disagree, as they should on fabricated data; it must run through).
6. The convergence test on made-up histories (the advisor's review, 2026-12-14): a CD chattering by +-3e-9 passes the
   cap branch at every phase (window means); fewer than 3n rows fail it; the 1e-7 waiver and the extrapolated drift;
   a run at -10 without SU2's sentence stays on the cap branch, with `target_by_rows` set.
Standard library only; exits 1 on the first failure. Nothing in the repository is written.
"""
import importlib.util, json, math, struct, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("p14r", ROOT / "Validation/tools/p14_recheck_a.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
TINY = ROOT / "Source/Core/tests/data/su2-tiny"
FAILS = []


def check(cond, what):
    print(("ok   " if cond else "FAIL ") + what)
    if not cond:
        FAILS.append(what)


def f32(v):
    return struct.unpack("<f", struct.pack("<f", v))[0]


def write_vtu(path, points, cells, types, pdata):
    """A VTU in SU2's layout: appended raw, UInt64 headers, little-endian, Float32 points and data."""
    blocks, offset, decl = [], 0, {}

    def add(fmt, values):
        nonlocal offset
        body = struct.pack("<%d%s" % (len(values), fmt), *values)
        blob = struct.pack("<Q", len(body)) + body
        blocks.append(blob)
        start = offset
        offset += len(blob)
        return start

    decl["points"] = add("f", [c for p in points for c in p])
    conn = [k for c in cells for k in c]
    offs, s = [], 0
    for c in cells:
        s += len(c)
        offs.append(s)
    decl["conn"], decl["offs"], decl["types"] = add("i", conn), add("i", offs), add("B", types)
    pd = []
    for name, (ncomp, values) in pdata.items():
        pd.append('<DataArray type="Float32" Name="%s" NumberOfComponents= "%d" offset="%d" format="appended"/>'
                  % (name, ncomp, add("f", values)))
    head = ['<VTKFile type="UnstructuredGrid" version="1.0" byte_order="LittleEndian" header_type="UInt64">',
            "<UnstructuredGrid>", '<Piece NumberOfPoints="%d" NumberOfCells="%d">' % (len(points), len(cells)),
            "<Points>",
            '<DataArray type="Float32" Name="" NumberOfComponents= "3" offset="%d" format="appended"/>' % decl["points"],
            "</Points>", "<Cells>",
            '<DataArray type="Int32" Name="connectivity" NumberOfComponents= "1" offset="%d" format="appended"/>'
            % decl["conn"],
            '<DataArray type="Int32" Name="offsets" NumberOfComponents= "1" offset="%d" format="appended"/>'
            % decl["offs"],
            '<DataArray type="UInt8" Name="types" NumberOfComponents= "1" offset="%d" format="appended"/>'
            % decl["types"], "</Cells>", "<PointData>", *pd, "</PointData>", "</Piece>", "</UnstructuredGrid>",
            '<AppendedData encoding="raw">', "_"]
    Path(path).write_bytes(("\n".join(head)).encode() + b"".join(blocks) + b"\n</AppendedData>\n</VTKFile>\n")


EPS = {"A-L1": 0.0040, "A-L2": 0.0035, "A-L3": 0.00325, "N-L1": 0.0020, "N-L2": 0.0025, "N-L3": 0.0026,
       "D-L2": 0.0036}
DELTA = 0.001


def fabricate(folder, name, bl):
    level, limiter, dom2 = name.split("-")[1], ("none" if name[0] == "N" else "default"), name[0] == "D"
    d = folder / name
    d.mkdir(parents=True)
    n = m.N_L1 * m.REFINE[level]
    xs = m.plate_x(level)
    cf = [0.0] + [bl.cf(xs[j]) * (1 + EPS[name]) for j in range(1, n)] + [0.0]
    pts, cfv, cpv = [], [], []
    upper_idx = list(range(n + 1))
    for j in range(n + 1):
        pts.append((xs[j], 0.0, 0.0))
        cfv += [cf[j], 0.0, 0.0]
        cpv.append(0.01 * math.sin(j))
    lower_idx = {}
    for j in range(1, n):
        lower_idx[j] = len(pts)
        pts.append((xs[j], -0.0, 0.0))
        cfv += [cf[j], 0.0, 0.0]
        cpv.append(0.01 * math.sin(j))
    cells = [(upper_idx[j], upper_idx[j + 1]) for j in range(n)]
    low = [upper_idx[0]] + [lower_idx[j] for j in range(1, n)] + [upper_idx[n]]
    cells += [(low[j], low[j + 1]) for j in range(n)]
    write_vtu(d / "surface_flow.vtu", pts, cells, [3] * len(cells),
              {"Pressure_Coefficient": (1, cpv), "Skin_Friction_Coefficient": (3, cfv)})
    # the history's CD is the quadrature of the Float32 Cf, printed as SU2 prints it
    dl = [0.0] * (n + 1)
    for j in range(1, n):
        dl[j] = 0.5 * (xs[j + 1] - xs[j - 1])
    cd = 2 * sum(f32(cf[j]) * dl[j] for j in range(1, n))
    rows = 2500 if level == "L1" else 3200
    lines = ['"Inner_Iter",     "rms[P]"     ,       "CD"       ,       "CL"       ,    "relrms[P]"   ']
    for k in range(rows):
        rel = -10.6 * (k + 1) / rows
        lines.append("%11d, %17.10g, %17.10g, %17.10g, %17.10g" % (k, rel - 3, cd if k > 50 else cd * 1.1, 0.0, rel))
    (d / "history.csv").write_text("\n".join(lines) + "\n")
    (d / "solver.log").write_text("All convergence criteria satisfied.\nExit Success (SU2_CFD)\n" if level == "L1"
                                  else "Maximum number of iterations reached (ITER = %d).\nExit Success (SU2_CFD)\n" % rows)
    (d / "run.json").write_text(json.dumps({"name": name, "level": level, "limiter": limiter, "domain2": dom2,
                                            "cap": rows, "re_per_m": 1e5, "plate_length": 3.0, "speed": 30.0}))
    # the volume: the upstream boundary and the column at station 68
    x68 = xs[m.PROFILE_STATION * m.REFINE[level]]
    vpts, vel = [], []
    xup = -20.0 if dom2 else -10.0
    for y in (-10.0, -1.0, 0.0, 1.0, 10.0):
        vpts.append((xup, y, 0.0))
        vel += [30.0 * (1 - 1e-4 * abs(y)), 0.0, 0.0]
    ny = 48 * m.REFINE[level]
    q = 1.2330  # any growth will do here
    ys = [1e-4 * (q ** (48 * k / ny) - 1) / (q - 1) for k in range(ny + 1)]
    for y in ys:
        eta = f32(y) * math.sqrt(m.RE_M / x68)
        f, fp = bl.f(eta)
        vpts.append((x68, y, 0.0))
        vel += [30.0 * fp * (1 + DELTA), 30.0 * 0.5 * (eta * fp - f) / math.sqrt(m.RE_M * x68), 0.0]
    vpts.append((x68, -0.0, 0.0))
    vel += [0.0, 0.0, 0.0]
    vpts.append((x68 + 0.01, 0.003, 0.0))
    vel += [12.0, 0.1, 0.0]
    write_vtu(d / "flow.vtu", vpts, [(k,) for k in range(len(vpts))], [1] * len(vpts),
              {"Pressure": (1, [0.0] * len(vpts)), "Velocity": (3, vel)})
    return ys, x68


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    scratch = Path(sys.argv[1])
    scratch.mkdir(parents=True, exist_ok=True)

    # 1. Blasius
    bl = m.Blasius()
    c = bl.checks()
    check(abs(c["kappa"] - m.KAPPA_LIT) < 2e-15, "Blasius f''(0) = %.17g matches Boyd 2008 within 2e-15" % c["kappa"])
    check(abs(c["beta"] - 1.7207876575207486) < 1e-11, "beta %.13g matches the tool's registered 1.7207876575" % c["beta"])
    check(c["step_halving_diff"] < 1e-14, "halving the step changes f''(0) by %.1e" % c["step_halving_diff"])
    check(abs(c["momentum_minus_2kappa"]) < 1e-10, "momentum integral equals 2 f''(0) within 1e-10")
    f, fp = bl.f(5.0)
    check(abs(fp - 0.99155) < 1e-5, "f'(5) = %.6f (tables: 0.99155)" % fp)

    # 2. the VTU reader on real SU2 output
    s = m.VTU(TINY / "surface_flow.vtu")
    check((s.n_points, s.n_cells) == (741, 1478), "su2-tiny surface: 741 points, 1478 cells")
    p = s.points()
    check(len(p) == 3 * 741 and all(math.isfinite(v) for v in p), "surface points decode, all finite")
    cells, types = s.cells()
    check(all(t == 5 for t in types) and all(len(cc) == 3 for cc in cells), "surface cells are triangles (type 5)")
    check(all(0 <= k < 741 for cc in cells for k in cc), "connectivity within the point range")
    check(set(s.point_names()) == {"Pressure", "Velocity", "Pressure_Coefficient", "Density"},
          "surface point arrays: %s" % s.point_names())
    vel, nc = s.point_array("Velocity")
    check(nc == 3 and len(vel) == 3 * 741, "Velocity has 3 components per point")
    v = m.VTU(TINY / "flow.vtu")
    vp = v.points()
    check(len(vp) == 3 * v.n_points and all(math.isfinite(x) for x in vp), "volume points decode (%d)" % v.n_points)
    vc, vt = v.cells()
    check(all(t == 10 for t in vt) and all(len(cc) == 4 for cc in vc), "volume cells are tetrahedra (type 10)")
    # the wall nodes of the volume carry the same coordinates as the surface file's nodes
    surf = {(p[3 * k], p[3 * k + 1], p[3 * k + 2]) for k in range(s.n_points)}
    vol = {(vp[3 * k], vp[3 * k + 1], vp[3 * k + 2]) for k in range(v.n_points)}
    check(surf <= vol, "every surface node is a volume node (the two files decode consistently)")

    # 3. stations, window, beyond
    x1 = m.plate_x("L1")
    want = {49: 0.1519, 60: 0.3095, 68: 0.5152, 74: 0.7529}
    check(all(abs(x1[i] - want[i]) < 5e-5 for i in want), "station positions as the specification states them")
    check([len(m.window_nodes(m.plate_x(lv))) for lv in m.LEVELS] == [32, 64, 129], "window nodes 32, 64, 129")
    check([sum(1 for x in m.plate_x(lv) if 0.8 < x <= 2.0) for lv in m.LEVELS] == [15, 30, 59],
          "beyond-window nodes 15, 30, 59")
    x2, x3 = m.plate_x("L2"), m.plate_x("L3")
    check(all(abs(x1[j] - x3[4 * j]) < 1e-15 and abs(x1[j] - x2[2 * j]) < 1e-15 for j in range(97)),
          "L1's nodes are L2's and L3's nodes")
    check(all(m.plate_index(x3[j], 384) == j for j in range(385)), "the inverse mapping finds every L3 node")

    # 4. Richardson
    r = m.richardson(1 + 0.04, 1 + 0.01, 1 + 0.0025)
    check(abs(r["p"] - 2) < 1e-9 and abs(r["extrapolated"] - 1) < 1e-12 and r["valid"], "exact second order")
    r = m.richardson(1.0, 1.01, 1.005)
    check(not r["monotone"] and not r["valid"], "non-monotone sequence is not valid")

    # 5. fabricated evidence
    ev = scratch / "evidence"
    if ev.exists():
        sys.exit(f"{ev} exists; give an empty scratch folder")
    ev.mkdir()
    made = {name: fabricate(ev, name, bl) for name in m.RUNS}
    for name in m.RUNS:
        res = m.evaluate_run(ev / name, bl)
        sc = res["self_checks"]
        check(sc["pass"], f"{name}: self-checks pass {sc['sides']}, quadrature rel {sc['quadrature_rel']:.1e}")
        check(res["state"] == "converged", f"{name}: converged by the {res['criterion']['branch']} branch")
        w = res["cf_window"]
        check(abs(w["rms"] - EPS[name]) < 2e-7 and abs(w["mean"] - EPS[name]) < 2e-7,
              f"{name}: window RMS {w['rms']:.7f} equals the factor put in, {EPS[name]}")
        check(all(abs(st["err"] - EPS[name]) < 2e-7 for st in res["stations"].values()), f"{name}: station errors")
        pr = res["profile"]
        ys, x68 = made[name]
        n_in = sum(1 for y in ys if f32(y) * math.sqrt(m.RE_M / x68) <= 8.0)
        check(pr["nodes_eta_le_8"] == n_in, f"{name}: {n_in} profile nodes with eta <= 8")
        fp_top = max(bl.f(f32(y) * math.sqrt(m.RE_M / x68))[1] for y in ys if f32(y) * math.sqrt(m.RE_M / x68) <= 8)
        check(abs(pr["max_abs_u_error"] - DELTA * fp_top) < 1e-6, f"{name}: profile error {pr['max_abs_u_error']:.6f}")
        check(abs(pr["v_edge"]["v_sqrtRex"] - pr["v_edge"]["blasius"]) < 1e-5, f"{name}: v at the edge as put in")
        check(pr["velocity_scale"] == 30.0, f"{name}: velocity read as dimensional")
    studies = m.station_study({lv: {i: m.evaluate_run(ev / ("A-" + lv), bl)["stations"][i]["cf"] for i in m.STATIONS}
                               for lv in m.LEVELS}, bl.kappa)
    st = studies[49]
    check(abs(st["p"] - 1.0) < 1e-3 and st["valid"], f"A stations: order {st['p']:.4f} (the factors give 1)")
    ok, result, table = m.evidence(ev, m.PUB / "report.json", scratch / "out")
    check(len(table.rows) > 400, f"evidence mode ran end to end: {len(table.rows)} comparisons")
    check(abs(result["domain"]["rms_rel"] - (1.0036 / 1.0035 - 1)) < 2e-7, "domain check RMS as put in")
    pk = result["limiter"]["per_level"]["L3"]["P_K_pct"]
    check(abs(pk - 100 * (EPS["A-L3"] - EPS["N-L3"])) < 2e-5, f"P_K on L3 {pk:.5f} % as put in")

    # 6. the convergence test on made-up histories
    def hist(cd, rel=-9.6):
        cols = {"Inner_Iter": 0, "CL": 1, "CD": 2, "relrms[P]": 3}
        return cols, [[float(k), 0.0, v, rel if not callable(rel) else rel(k)] for k, v in enumerate(cd)]

    cap_log = "Maximum number of iterations reached (ITER = 40000).\nExit Success (SU2_CFD)\n"
    passes = []
    for deg in range(0, 360, 30):
        ph = math.radians(deg)
        cd = [0.0146 + 3e-9 * math.sin(2 * math.pi * k / 37 + ph) for k in range(40000)]
        c = m.convergence(*hist(cd), cap_log)
        passes.append(c["branch"] == "cap" and c["pass"] and c["p13"]["CD"]["last_window_change"] < 1e-11)
    check(all(passes), f"a CD chattering by +-3e-9 passes the cap branch at every phase (window means): {passes}")
    c = m.convergence(*hist([0.0146] * 2999), cap_log)
    check(not c["pass"] and "note" in c["p13"], "2,999 rows: fewer than 3n, the cap branch fails")
    c = m.convergence(*hist([0.0146] * 3000), cap_log)
    check(c["pass"] and c["p13"]["CD"]["remaining_extrapolated"] == 0.0, "3,000 steady rows pass")

    def steps(d0, d1):
        """Three 1000-row windows whose means step by d0, then d1 (spans stay 0 in the last window)."""
        return [0.0146] * 1000 + [0.0146 + d0] * 1000 + [0.0146 + d0 + d1] * 1000

    c = m.convergence(*hist(steps(2e-7, 1.5e-7)), cap_log)["p13"]["CD"]
    check(abs(c.get("ratio", 0) - 0.75) < 1e-6 and abs(c["remaining_extrapolated"] - 4.5e-7) < 1e-12 and not c["pass"],
          f"d_last 1.5e-7 at ratio 0.75: drift {c['remaining_extrapolated']:.3g} > 1e-8 fails")
    c = m.convergence(*hist(steps(2e-7, 0.9e-7)), cap_log)["p13"]["CD"]
    check(c["remaining_extrapolated"] == 0.0 and c["pass"], "d_last 9e-8 < 1e-7: no drift left (the waiver, any ratio)")
    c = m.convergence(*hist(steps(1e-7, 2e-7)), cap_log)["p13"]["CD"]
    check(c["remaining_extrapolated"] == math.inf and not c["pass"], "a growing change (ratio 2) fails")
    c = m.convergence(*hist([0.0146] * 3000, rel=lambda k: -10.01 if k >= 2998 else -9.6), cap_log)
    check(c["branch"] == "cap" and c["target_by_rows"] and c["target_branch_pass"],
          "the last two rows at -10 without SU2's sentence: the cap branch by the log, target_by_rows recorded")
    c = m.convergence(*hist([0.0146] * 3000, rel=lambda k: -10.002 if k == 2998 else (-9.97 if k == 2999 else -9.6)),
                      "All convergence criteria satisfied.\nExit Success (SU2_CFD)\n")
    check(c["branch"] == "target reached" and c["pass"], "SU2's sentence, -10.002 then -9.97: the target branch passes")
    print(f"{len(FAILS)} failures")
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
