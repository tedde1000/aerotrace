#!/usr/bin/python3 -I
"""P14 Part A, the independent recomputation (NEXT_SESSION.md section 7, P14, step 1).

Written on 2026-12-10, in a cloud session, from Documentation/reports/validation-p14.md sections 3.1-3.7 alone. The
computing code of Validation/tools/p14_validation.py was not read: only the names of the files its `run` copies into
each evidence folder and the docstring of its convergence test were looked up. Where the specification leaves a
choice, the method here differs from the tool's on purpose:
- Blasius by Toepfer's scaling (one integration from g''(0) = 1, no shooting), with a Taylor-series integrator of
  order 30, checked against the literature, a halved step and the momentum-integral identity;
- the plate's node positions from the specification's mapping (3.2), in double precision; mesh.su2 is not read;
- SU2's VTU files by a reader written from VTK's XML format (appended raw data and inline ASCII only; anything else
  is refused), tested on the core's own SU2 test output (Source/Core/tests/data/su2-tiny).

  p14_recheck_a.py blasius
  p14_recheck_a.py derived [--report PATH] [--out DIR]
      Recomputes every figure that report.json's tabulated values determine: Blasius, the stations' positions and
      references, the station errors, Richardson, GCI and validity, the verdict's rules, the limiter rule's arithmetic
      and the total-drag reference. Runs anywhere. Writes recheck-derived.json and .md.
  p14_recheck_a.py evidence [--dir DIR] [--report PATH] [--out DIR]
      Recomputes Part A from SU2's own files in the evidence folders (on the T7: Validation/runs/p14-2026-12-09) and
      compares every figure with report.json. Writes recheck.json and .md.

Output goes to Documentation/reports/validation-p14/ unless --out is given. Standard library only; Python 3.9
(Apple's /usr/bin/python3) or later. Exit 0 when every compared figure agrees within its tolerance, 1 otherwise.
"""
from __future__ import annotations

import argparse, json, math, re, struct, sys
from array import array
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EVIDENCE = ROOT / "Validation/runs/p14-2026-12-09"
PUB = ROOT / "Documentation/reports/validation-p14"

# ------------------------------------------------------------------ the case, as the specification states it (3.1-3.6)
U = 30.0                        # m/s
RE_M = 1.0e5                    # Reynolds number per metre
LP = 3.0                        # plate length, m
C_PLATE = 6.0                   # x = LP (e^{c s} - 1) / (e^c - 1)
N_L1 = 96                       # plate cells on L1
LEVELS = ("L1", "L2", "L3")
REFINE = {"L1": 1, "L2": 2, "L3": 4}
W_LO, W_HI = 0.1, 0.8           # the judged window (3.6)
STATIONS = (49, 60, 68, 74)     # L1 node numbers (3.6)
PROFILE_STATION = 68
ETA_MAX = 8.0
BEYOND = (0.8, 2.0)
KAPPA_LIT = 0.33205733621519630  # Boyd 2008, SIAM Review 50(4):791-804
RUNS = ("A-L1", "A-L2", "A-L3", "N-L1", "N-L2", "N-L3", "D-L2")
SPREAD_NOTE = ("Found on 2026-12-10: the specification (3.6 item 2) does not say what a station's L1-L3 spread is "
               "relative to. The report divides by Blasius' Cf; this recheck first divided by L3's Cf, and the eight "
               "spreads then differed by about 0.3 % of themselves. Both are kept (`spread_L1_L3_rel_blasius`, "
               "`spread_L1_L3_rel_to_L3`) and the report's is compared with the first. No rule reads the spread.")


# ---------------------------------------------------------------------------------------------------- Blasius (3.3)
def _series(g, gp, gpp, order):
    """Taylor coefficients c_k of g(x0 + t) for g''' = -g g''/2, from g, g', g'' at x0."""
    c = [0.0] * (order + 1)
    c[0], c[1], c[2] = g, gp, gpp / 2.0
    for k in range(order - 2):
        s = 0.0
        for j in range(k + 1):
            m = k - j
            s += c[j] * (m + 2) * (m + 1) * c[m + 2]
        c[k + 3] = -0.5 * s / ((k + 1) * (k + 2) * (k + 3))
    return c


def _evaluate(c, t):
    """g, g', g'' of the series c at t (Horner)."""
    n = len(c) - 1
    g = c[n]
    for k in range(n - 1, -1, -1):
        g = g * t + c[k]
    gp = n * c[n]
    for k in range(n - 1, 0, -1):
        gp = gp * t + k * c[k]
    gpp = n * (n - 1) * c[n]
    for k in range(n - 1, 1, -1):
        gpp = gpp * t + k * (k - 1) * c[k]
    return g, gp, gpp


class Blasius:
    """f''' + f f''/2 = 0, f(0) = f'(0) = 0, f'(inf) = 1, by Toepfer's scaling: g with g''(0) = 1 is integrated once;
    then f(eta) = a g(a eta) with a = g'(inf)^(-1/2), so f''(0) = a^3 and beta = lim (eta - f) = a lim (g'(inf) xi - g)."""

    def __init__(self, h=0.02, xi_max=30.0, order=30):
        self.h, self.order = h, order
        g, gp, gpp = 0.0, 0.0, 1.0
        self.grid = [(g, gp, gpp)]
        n = int(round(xi_max / h))
        for _ in range(n):
            g, gp, gpp = _evaluate(_series(g, gp, gpp, order), h)
            self.grid.append((g, gp, gpp))
        self.xi_max = n * h
        self.ginf = gp
        self.a = gp ** -0.5
        self.kappa = gp ** -1.5
        self.beta = self.a * (gp * self.xi_max - g)
        self.g2_end = gpp

    def f(self, eta):
        """f(eta), f'(eta)."""
        xi = self.a * eta
        if xi >= self.xi_max:
            return eta - self.beta, 1.0
        i = min(int(xi / self.h), len(self.grid) - 2)
        g, gp, _ = _evaluate(_series(*self.grid[i], self.order), xi - i * self.h)
        return self.a * g, self.a * self.a * gp

    def cf(self, x):
        return 2.0 * self.kappa / math.sqrt(RE_M * x)

    def checks(self):
        """The step halved, the literature, f'(20) = 1, and the momentum integral: int f'(1 - f') d eta = 2 f''(0)."""
        half = Blasius(self.h / 2.0, self.xi_max, self.order)
        # Simpson on eta in [0, 20] with 4000 intervals
        n, top = 4000, 20.0
        s = 0.0
        for i in range(n + 1):
            _, fp = self.f(top * i / n)
            w = 1 if i in (0, n) else (4 if i % 2 else 2)
            s += w * fp * (1.0 - fp)
        momentum = s * (top / n) / 3.0
        _, fp20 = self.f(20.0)
        return {
            "kappa": self.kappa, "beta": self.beta, "cf_coeff": 2 * self.kappa, "cd_side_coeff": 4 * self.kappa,
            "kappa_step_halved": half.kappa, "step_halving_diff": abs(half.kappa - self.kappa),
            "kappa_literature": KAPPA_LIT, "literature_diff": abs(self.kappa - KAPPA_LIT),
            "agrees_9_digits": abs(self.kappa - KAPPA_LIT) < 5e-10,
            "fp_20_minus_1": fp20 - 1.0, "g2_at_end": self.g2_end,
            "momentum_integral": momentum, "momentum_minus_2kappa": momentum - 2 * self.kappa,
            "method": "Toepfer scaling, Taylor series order %d, step %g in xi, to xi %g" % (self.order, self.h,
                                                                                            self.xi_max),
        }


# ---------------------------------------------------------------------------------------------- the plate (3.2, 3.6)
def plate_x(level):
    """The plate's node positions on a level, j = 0..N, in double precision, from the specification's mapping."""
    n = N_L1 * REFINE[level]
    e = math.exp(C_PLATE) - 1.0
    return [LP * (math.exp(C_PLATE * j / n) - 1.0) / e for j in range(n + 1)]


def plate_index(x, n):
    """The nearest node number j of a level with n cells for a wall position x (inverse of the mapping)."""
    s = math.log1p(x * (math.exp(C_PLATE) - 1.0) / LP) / C_PLATE
    return max(0, min(n, int(round(s * n))))


def window_nodes(xs):
    return [j for j, x in enumerate(xs) if W_LO <= x <= W_HI]


def richardson(f1, f2, f3, r=2.0):
    """3.6 item 2 for one station: order, extrapolated value, fine-grid GCI, validity and the L1-L3 spread."""
    d12, d23 = f1 - f2, f2 - f3
    out = {"cf": [f1, f2, f3], "spread_L1_L3_rel_to_L3": abs(f1 - f3) / abs(f3),
           "range_rel": (max(f1, f2, f3) - min(f1, f2, f3)) / abs(f3),
           "monotone": d12 != 0 and d23 != 0 and (d12 > 0) == (d23 > 0),
           "mesh_converged": abs(d23) / abs(f3) < 1e-4}
    out["p"] = math.log(abs(d12 / d23)) / math.log(r) if d12 != 0 and d23 != 0 else None
    out["valid"] = bool(out["monotone"] and out["p"] is not None and 0.5 <= out["p"] <= 4.0)
    if out["valid"]:
        q = r ** out["p"] - 1.0
        out["extrapolated"] = f3 + (f3 - f2) / q
        out["gci_fine"] = 1.25 * abs(f3 - f2) / q / abs(f3)
    return out


def station_study(cf_by_level, kappa):
    """Richardson at every station from {level: {station: Cf}}; the error against Blasius of the value each station
    is judged by (the extrapolated value if valid, else L3's if mesh-converged)."""
    x1 = plate_x("L1")
    out = {}
    for i in STATIONS:
        f = [cf_by_level[lv][i] for lv in LEVELS]
        st = richardson(*f)
        st["x"] = x1[i]
        st["blasius"] = 2.0 * kappa / math.sqrt(RE_M * x1[i])
        # the specification does not say what the spread is relative to; the tool divides by Blasius (found by this
        # recheck on 2026-12-10), so both are kept; nothing is judged on it
        st["spread_L1_L3_rel_blasius"] = abs(f[0] - f[2]) / st["blasius"]
        if st["valid"]:
            st["err_judged"] = st["extrapolated"] / st["blasius"] - 1.0
        elif st["mesh_converged"]:
            st["err_judged"] = f[2] / st["blasius"] - 1.0
        out[i] = st
    return out


def verdict(self_checks_pass, a_converged, l3_rms, l3_max, stations, l3_profile):
    """3.6's verdict; the first rule that applies decides."""
    ok = [i for i, s in stations.items() if s["valid"] or s["mesh_converged"]]
    cond = {"L3_rms_le_1pct": l3_rms <= 0.01, "L3_max_le_2pct": l3_max <= 0.02,
            "3_of_4_stations_valid": len(ok) >= 3,
            "valid_stations_within_1pct": all(abs(stations[i]["err_judged"]) <= 0.01 for i in ok),
            "L3_profile_le_0.01": l3_profile <= 0.01}
    if not self_checks_pass:
        v = "❌ not evaluated"
    elif not all(a_converged) or l3_rms > 0.03:
        v = "❌"
    elif all(cond.values()):
        v = "✅"
    else:
        v = "⚠️"
    return {"verdict": v, "conditions": cond, "stations_counted": ok}


def limiter_rule(per_level):
    """3.7: P_K on the finest level where A and N both converge; costs accuracy above 0.5 %; fading if it falls by
    at least 1.5 per level."""
    both = [lv for lv in LEVELS if per_level[lv]["A"] == "converged" and per_level[lv]["N"] == "converged"]
    out = {"level": both[-1] if both else None}
    if both:
        out["P_K_pct"] = per_level[both[-1]]["P_K_pct"]
        out["costs_accuracy"] = out["P_K_pct"] > 0.5
    ratios = {}
    for a, b in (("L1", "L2"), ("L2", "L3")):
        if a in both and b in both and per_level[b]["P_K_pct"]:
            ratios[a + "/" + b] = per_level[a]["P_K_pct"] / per_level[b]["P_K_pct"]
    out["ratios"] = ratios
    out["fading"] = bool(ratios) and all(r >= 1.5 for r in ratios.values())
    return out


def blasius_both_sides(kappa):
    """2 sides x 4 f''(0) L_p / sqrt(Re_Lp), on the 1 m^2 reference area (3.6 item 4)."""
    return 2.0 * 4.0 * kappa * LP / math.sqrt(RE_M * LP)


# ------------------------------------------------------------------------------------------------- SU2's VTU files
_TYPES = {"Float32": "f", "Float64": "d", "Int8": "b", "UInt8": "B", "Int16": "h", "UInt16": "H",
          "Int32": "i", "UInt32": "I", "Int64": "q", "UInt64": "Q"}
_ATTR = re.compile(r'([A-Za-z_][\w.-]*)\s*=\s*"([^"]*)"')


class VTU:
    """An unstructured-grid VTU file: appended raw data (as SU2 writes it) or inline ASCII; nothing else."""

    def __init__(self, path):
        self.path = Path(path)
        raw = self.path.read_bytes()
        cut = raw.find(b"<AppendedData")
        text = raw[: cut if cut >= 0 else len(raw)].decode("latin-1")
        head = re.search(r"<VTKFile\b([^>]*)>", text)
        if not head:
            raise ValueError(f"{path}: not a VTK XML file")
        top = dict(_ATTR.findall(head.group(1)))
        if top.get("type") != "UnstructuredGrid":
            raise ValueError(f"{path}: type {top.get('type')!r}, not UnstructuredGrid")
        if "compressor" in top:
            raise ValueError(f"{path}: compressed data is not supported by this reader")
        self.order = "<" if top.get("byte_order", "LittleEndian") == "LittleEndian" else ">"
        self.header = "Q" if top.get("header_type", "UInt32") == "UInt64" else "I"
        piece = re.search(r"<Piece\b([^>]*)>", text)
        pa = dict(_ATTR.findall(piece.group(1)))
        self.n_points, self.n_cells = int(pa["NumberOfPoints"]), int(pa["NumberOfCells"])
        self.arrays = {}
        section = None
        for m in re.finditer(r"<(/?)(Points|Cells|PointData|CellData|DataArray)\b([^>]*?)(/?)>", text):
            closing, tag, attrs, selfclose = m.groups()
            if tag != "DataArray":
                section = None if closing else tag
                continue
            if closing:
                continue
            a = dict(_ATTR.findall(attrs))
            a["section"] = section
            if not selfclose:
                end = text.find("</DataArray>", m.end())
                a["inline"] = text[m.end():end]
            name = a.get("Name", "")
            key = (section, name if name or section != "Points" else "Points")
            self.arrays[key] = a
        self.raw = raw
        self.base = None
        if cut >= 0:
            m = re.match(rb"<AppendedData\b([^>]*)>", raw[cut:])
            enc = dict((k.decode(), v.decode()) for k, v in re.findall(rb'([A-Za-z_]\w*)\s*=\s*"([^"]*)"', m.group(1)))
            if enc.get("encoding") != "raw":
                raise ValueError(f"{path}: appended encoding {enc.get('encoding')!r} is not supported")
            self.base = raw.index(b"_", cut + m.end()) + 1

    def _decode(self, a):
        code = _TYPES[a["type"]]
        fmt = a.get("format", "ascii")
        if fmt == "appended":
            pos = self.base + int(a["offset"])
            nbytes = struct.unpack_from(self.order + self.header, self.raw, pos)[0]
            start = pos + struct.calcsize(self.header)
            out = array(code)
            if nbytes % out.itemsize:
                raise ValueError(f"{self.path}: {a.get('Name')}: {nbytes} bytes is not a whole number of items")
            out.frombytes(self.raw[start:start + nbytes])
            if (self.order == "<") != (sys.byteorder == "little"):
                out.byteswap()
            return out
        if fmt == "ascii":
            conv = float if code in "fd" else int
            return array("d" if code in "fd" else "q", [conv(t) for t in a["inline"].split()])
        raise ValueError(f"{self.path}: format {fmt!r} is not supported by this reader")

    def points(self):
        a = self._decode(self.arrays[("Points", "Points")])
        if len(a) != 3 * self.n_points:
            raise ValueError(f"{self.path}: {len(a)} coordinates for {self.n_points} points")
        return a

    def cells(self):
        conn = self._decode(self.arrays[("Cells", "connectivity")])
        offs = self._decode(self.arrays[("Cells", "offsets")])
        types = self._decode(self.arrays[("Cells", "types")])
        if len(offs) != self.n_cells or len(types) != self.n_cells:
            raise ValueError(f"{self.path}: cell arrays do not match {self.n_cells} cells")
        out, start = [], 0
        for k in range(self.n_cells):
            out.append(tuple(conn[start:offs[k]]))
            start = offs[k]
        return out, list(types)

    def point_names(self):
        return [name for (sec, name) in self.arrays if sec == "PointData"]

    def point_array(self, name):
        a = self.arrays[("PointData", name)]
        ncomp = int(a.get("NumberOfComponents", "1"))
        data = self._decode(a)
        if len(data) != ncomp * self.n_points:
            raise ValueError(f"{self.path}: {name}: {len(data)} values for {self.n_points} points x {ncomp}")
        return data, ncomp


# --------------------------------------------------------------------------------------------- SU2's history and log
def read_history(path):
    lines = [ln for ln in Path(path).read_text(errors="replace").splitlines() if ln.strip()]
    names = [t.strip().strip('"').strip() for t in lines[0].split(",")]
    cols = {}
    for k, nm in enumerate(names):
        cols.setdefault(nm, k)
    rows = []
    for ln in lines[1:]:
        parts = ln.split(",")
        if len(parts) < len(names):
            continue
        rows.append([float(p) for p in parts[: len(names)]])
    return cols, rows


def column(cols, rows, name):
    k = cols[name]
    return [r[k] for r in rows]


def convergence(cols, rows, log_text, n=1000):
    """3.5 with section 9 item 10, as this recheck reads them.

    Branch: the target branch when SU2's log says it met its criteria ("All convergence criteria satisfied"), else the
    cap branch. The tool (`p14_validation.criterion`) also takes the target branch when either of the last two rows
    is at relrms[P] <= -10 without that sentence; this recheck goes by the log alone and records `target_by_rows`
    beside it, so a run where the two part shows as a disagreement on `branch` (none on the plate's evidence: the L1
    runs have the sentence, and the capped runs end at -9.53 to -9.89).

    Target branch: the lower relrms[P] of the last two rows is <= -10, and CD spans <= 1e-9 over the last 100 rows.

    Cap branch: P13's criterion as `p13_criterion` computes it (3.5 names that function; validation-naca0012.md 4.2),
    with n rows: at least 3n rows; the worst relrms[P] over the last n rows <= -4; spans over the last n rows CL <= 1e-5
    and CD <= 1e-8 (3.5's tightening); the drift extrapolated from the means m0, m1, m2 of the last three n-row windows,
    d_prev = |m1 - m0| and d_last = |m2 - m1|: 0 when d_last < 1e-7, d_last r/(1 - r) when r = d_last/d_prev < 1,
    otherwise infinite; CL <= 1e-4 and CD <= 1e-8.
    Two readings taken on purpose (the advisor's review, 2026-12-14). Window means, not end points: end points sample
    an oscillation's phase (a CD chattering by +-3e-9 with a 37-row period failed by end points at one phase and
    passes by means at every phase). The 1e-7 waiver for any ratio, as the function has it, where 4.2's words put it
    on ratios of 1 or more only: under 3.5's CD drift limit of 1e-8 the waiver decides every CD change below 1e-7. On
    the plate's evidence CD's last-window change is 0 on six runs and 3.65e-12 on N-L1, so both readings agree."""
    rel = column(cols, rows, "relrms[P]")
    cd = column(cols, rows, "CD")
    cl = column(cols, rows, "CL")
    out = {"rows": len(rows), "last_relrms_p": rel[-1], "last_two_min_relrms_p": min(rel[-2:]),
           "su2_stopped_at_target": "All convergence criteria satisfied" in log_text,
           "cd_span_last_100": max(cd[-100:]) - min(cd[-100:]), "cd_last": cd[-1], "cl_last": cl[-1]}
    out["target_by_rows"] = out["last_two_min_relrms_p"] <= -10.0
    out["target_branch_pass"] = out["target_by_rows"] and out["cd_span_last_100"] <= 1e-9
    band = slice(max(0, len(rows) - n), len(rows))
    enough = len(rows) >= 3 * n
    p13 = {"window": n, "band_worst_relrms_p": max(rel[band])}
    if not enough:
        p13["note"] = f"fewer than {3 * n} rows: no drift estimate"
    for name, series, span_lim, drift_lim in (("CL", cl, 1e-5, 1e-4), ("CD", cd, 1e-8, 1e-8)):
        part = series[band]
        e = {"span": max(part) - min(part)}
        if enough:
            m0, m1, m2 = (sum(series[len(series) - k * n:len(series) - (k - 1) * n]) / n for k in (3, 2, 1))
            d_prev, d_last = abs(m1 - m0), abs(m2 - m1)
            e["window_means"] = [m0, m1, m2]
            e["last_window_change"] = d_last
            if d_last < 1e-7:
                e["remaining_extrapolated"] = 0.0
            elif d_prev > 0 and d_last / d_prev < 1.0:
                r = d_last / d_prev
                e["ratio"] = r
                e["remaining_extrapolated"] = d_last * r / (1.0 - r)
            else:
                e["ratio"] = d_last / d_prev if d_prev > 0 else None
                e["remaining_extrapolated"] = math.inf
            drift_ok = e["remaining_extrapolated"] <= drift_lim
        else:
            e["remaining_extrapolated"], drift_ok = None, False
        e["pass"] = e["span"] <= span_lim and drift_ok
        p13[name] = e
    p13["pass"] = enough and p13["band_worst_relrms_p"] <= -4.0 and p13["CL"]["pass"] and p13["CD"]["pass"]
    out["p13"] = p13
    out["cap_branch_pass"] = p13["pass"]
    out["branch"] = "target reached" if out["su2_stopped_at_target"] else "cap"
    out["pass"] = out["target_branch_pass"] if out["su2_stopped_at_target"] else out["cap_branch_pass"]
    return out


# ------------------------------------------------------------------------------------------------ one run's figures
def evaluate_run(folder, bl):
    folder = Path(folder)
    meta = json.loads((folder / "run.json").read_text())
    level, limiter, domain2 = meta["level"], meta["limiter"], bool(meta.get("domain2"))
    n = N_L1 * REFINE[level]
    xs = plate_x(level)
    res = {"run": folder.name, "level": level, "limiter": limiter, "domain2": domain2,
           "run_json": {k: meta.get(k) for k in ("re_per_m", "plate_length", "speed", "cap", "solve_run_exit",
                                                 "su2_exit_success", "seconds")}}
    res["case_constants_agree"] = (meta.get("re_per_m") in (None, RE_M) and meta.get("plate_length") in (None, LP)
                                   and meta.get("speed") in (None, U))
    cols, rows = read_history(folder / "history.csv")
    log = (folder / "solver.log").read_text(errors="replace") if (folder / "solver.log").exists() else ""
    res["criterion"] = convergence(cols, rows, log)
    res["state"] = "converged" if res["criterion"]["pass"] else "not converged"
    cd_hist = res["criterion"]["cd_last"]

    # the wall: sides, cells, symmetry, quadrature (3.6 self-checks)
    surf = VTU(folder / "surface_flow.vtu")
    pts = surf.points()
    cfv, ncomp = surf.point_array("Skin_Friction_Coefficient")
    cpv, _ = surf.point_array("Pressure_Coefficient")
    upper, lower, worst_dx = {}, {}, 0.0
    duplicates = 0
    for k in range(surf.n_points):
        x, y = pts[3 * k], pts[3 * k + 1]
        j = plate_index(x, n)
        worst_dx = max(worst_dx, abs(x - xs[j]))
        side = upper if math.copysign(1.0, y) > 0 else lower
        if j in side:
            duplicates += 1
        side[j] = k
    cf = {"upper": {j: cfv[ncomp * k] for j, k in upper.items()},
          "lower": {j: cfv[ncomp * k] for j, k in lower.items()}}
    nonzero_y = sum(1 for k in range(surf.n_points) if pts[3 * k + 1] != 0.0)
    sides = {"upper_count": len(upper) == n + 1 and set(upper) == set(range(n + 1)),
             "lower_count": len(lower) == n - 1 and set(lower) == set(range(1, n)),
             "two_end_nodes": 0 in upper and n in upper and 0 not in lower and n not in lower,
             "no_duplicates": duplicates == 0, "all_on_y0": nonzero_y == 0}
    cells, types = surf.cells()
    side_of = {}
    for j, k in upper.items():
        side_of[k] = "end" if j in (0, n) else "upper"
    for j, k in lower.items():
        side_of[k] = "lower"
    bad = 0
    for c in cells:
        s = {side_of.get(k) for k in c} - {"end"}
        if len(c) != 2 or len(s) > 1 or None in s:
            bad += 1
    sides["cells_one_side"] = bad == 0 and len(cells) == 2 * n and all(t == 3 for t in types)
    win = window_nodes(xs)
    sym = [abs(cf["upper"][j] - cf["lower"][j]) / abs(cf["upper"][j]) for j in win]
    dl = [0.0] * (n + 1)
    for j in range(1, n):
        dl[j] = 0.5 * (xs[j + 1] - xs[j - 1])
    dl[0], dl[n] = xs[1] - xs[0], xs[n] - xs[n - 1]
    quad = sum(cf["upper"][j] * dl[j] for j in upper) + sum(cf["lower"][j] * dl[j] for j in lower)
    sc = {"sides": sides, "sides_pass": all(sides.values()),
          "symmetry_max_rel": max(sym), "symmetry_pairs": len(sym), "symmetry_pass": max(sym) <= 1e-4,
          "cf_end_nodes": [cf["upper"].get(0), cf["upper"].get(n)],
          "cf_quadrature_cd": quad, "cd_history": cd_hist, "quadrature_rel": abs(quad - cd_hist) / abs(cd_hist),
          "node_match_max_dx": worst_dx}
    sc["quadrature_pass"] = sc["quadrature_rel"] <= 1e-5
    sc["pass"] = sc["sides_pass"] and sc["symmetry_pass"] and sc["quadrature_pass"]
    res["self_checks"] = sc

    # Cf against Blasius (3.6 items 1, 6)
    e = {j: cf["upper"][j] / bl.cf(xs[j]) - 1.0 for j in upper if xs[j] > 0}
    ew = [e[j] for j in win]
    jmax = max(win, key=lambda j: abs(e[j]))
    res["cf_window"] = {"nodes": len(ew), "rms": math.sqrt(sum(v * v for v in ew) / len(ew)),
                        "max_abs": abs(e[jmax]), "max_at_x": xs[jmax], "mean": sum(ew) / len(ew)}
    beyond = [j for j in sorted(upper) if BEYOND[0] < xs[j] <= BEYOND[1]]
    res["cf_beyond"] = {"nodes": len(beyond), "mean": sum(e[j] for j in beyond) / len(beyond)}
    res["stations"] = {}
    for i in STATIONS:
        j = i * REFINE[level]
        res["stations"][i] = {"x": xs[j], "cf": cf["upper"][j], "cf_blasius": bl.cf(xs[j]), "err": e[j]}
    res["cp_range_plate"] = [min(cpv), max(cpv)]
    res["cd_history"] = cd_hist
    res["cd_total_vs_blasius"] = {"cd": cd_hist, "blasius_both_sides": blasius_both_sides(bl.kappa),
                                  "ratio": cd_hist / blasius_both_sides(bl.kappa)}
    res["_cf_upper"] = cf["upper"]

    # the profile at station 68 (3.6 item 3)
    vol = VTU(folder / "flow.vtu")
    vp = vol.points()
    vel, vc = vol.point_array("Velocity")
    x68 = xs[PROFILE_STATION * REFINE[level]]
    xmin = min(vp[3 * k] for k in range(vol.n_points))
    up_u = [vel[vc * k] for k in range(vol.n_points) if vp[3 * k] <= xmin + 1e-6]
    scale = U if sorted(up_u)[len(up_u) // 2] > 0.5 * U else 1.0
    col = []
    for k in range(vol.n_points):
        if abs(vp[3 * k] - x68) <= 1e-6 and math.copysign(1.0, vp[3 * k + 1]) > 0:
            y = vp[3 * k + 1]
            col.append((y * math.sqrt(RE_M / x68), vel[vc * k] / scale, vel[vc * k + 1] / scale))
    col.sort()
    inside = [c for c in col if c[0] <= ETA_MAX]
    errs = [(abs(u - bl.f(eta)[1]), eta) for eta, u, _ in inside]
    worst = max(errs)
    edge = min(col, key=lambda c: abs(c[0] - ETA_MAX))
    fe, fpe = bl.f(edge[0])
    res["profile"] = {"x": x68, "nodes_eta_le_8": len(inside), "max_abs_u_error": worst[0], "at_eta": worst[1],
                      "v_edge": {"eta": edge[0], "v_sqrtRex": edge[2] * math.sqrt(RE_M * x68),
                                 "blasius": 0.5 * (edge[0] * fpe - fe)},
                      "u_on_upstream_boundary": [min(up_u) / scale, max(up_u) / scale],
                      "velocity_scale": scale, "column_nodes": len(col)}
    return res


# --------------------------------------------------------------------------------------------------- comparisons
class Table:
    def __init__(self):
        self.rows = []

    def add(self, name, report, mine, rtol=0.0, atol=0.0):
        if isinstance(report, (list, tuple)) and isinstance(mine, (list, tuple)):
            if len(report) != len(mine):
                agree, diff = False, None
            else:
                diffs = [abs(float(a) - float(b)) for a, b in zip(report, mine)]
                diff = max(diffs) if diffs else 0.0
                agree = all(d <= atol + rtol * abs(float(a)) for d, a in zip(diffs, report))
        elif isinstance(report, bool) or isinstance(mine, bool) or isinstance(report, str) or isinstance(mine, str):
            agree, diff = report == mine, None
        elif report is None or mine is None:
            agree, diff = report is None and mine is None, None
        else:
            diff = abs(float(report) - float(mine))
            agree = diff <= atol + rtol * abs(float(report))
        self.rows.append({"quantity": name, "report": report, "recheck": mine, "abs_diff": diff,
                          "rtol": rtol, "atol": atol, "agree": bool(agree)})

    def disagreements(self):
        return [r for r in self.rows if not r["agree"]]


def _fmt(v):
    if isinstance(v, float):
        return f"{v:.10g}"
    return str(v)


def write_outputs(out_dir, stem, title, intro, result, table):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    result["comparisons"] = table.rows
    result["agreeing"] = sum(1 for r in table.rows if r["agree"])
    result["compared"] = len(table.rows)
    (out_dir / f"{stem}.json").write_text(json.dumps(result, indent=1, default=str) + "\n")
    bad = table.disagreements()
    md = [f"# {title}", "", *intro, "",
          f"**{result['agreeing']} of {result['compared']} compared figures agree** within their tolerances.", ""]
    if bad:
        md += ["## Disagreements", "", "| Quantity | report.json | recheck | abs diff | tolerance |",
               "|---|---|---|---|---|"]
        md += [f"| {r['quantity']} | {_fmt(r['report'])} | {_fmt(r['recheck'])} | {_fmt(r['abs_diff'])} | "
               f"rtol {r['rtol']:g}, atol {r['atol']:g} |" for r in bad]
        md.append("")
    md += ["## Every comparison", "", "| Quantity | report.json | recheck | agrees |", "|---|---|---|---|"]
    md += [f"| {r['quantity']} | {_fmt(r['report'])} | {_fmt(r['recheck'])} | {'yes' if r['agree'] else '**no**'} |"
           for r in table.rows]
    (out_dir / f"{stem}.md").write_text("\n".join(md) + "\n")
    return not bad


def compare_blasius(t, rep, bc):
    for k in ("kappa", "beta", "cf_coeff", "cd_side_coeff"):
        t.add(f"Blasius {k}", rep["blasius"][k], bc[k], rtol=1e-11)
    t.add("Blasius agrees with the literature to 9 digits", rep["blasius_literature"]["agrees_9_digits"],
          bc["agrees_9_digits"])


def compare_studies(t, rep, studies, prefix):
    for setting, st in studies.items():
        for i in STATIONS:
            r = rep["studies"][setting]["stations"][str(i)]
            m = st[i]
            tag = f"{prefix}{setting} station {i}"
            t.add(f"{tag} x", r["x"], m["x"], rtol=1e-12)
            t.add(f"{tag} Blasius Cf", r["blasius"], m["blasius"], rtol=1e-9)
            for lv in range(3):
                t.add(f"{tag} Cf {LEVELS[lv]}", r["cf"][lv], m["cf"][lv], rtol=1e-12)
            t.add(f"{tag} order p", r["p"], m["p"], rtol=1e-9, atol=1e-12)
            t.add(f"{tag} valid", r["valid"], m["valid"])
            t.add(f"{tag} L1-L3 spread (relative to Blasius)", r["spread_L1_L3_rel"], m["spread_L1_L3_rel_blasius"],
                  rtol=1e-9)
            if r["valid"] or m["valid"]:
                t.add(f"{tag} extrapolated", r.get("extrapolated"), m.get("extrapolated"), rtol=1e-9)
                t.add(f"{tag} GCI fine", r.get("gci_fine"), m.get("gci_fine"), rtol=1e-9)
                t.add(f"{tag} error of the extrapolated value", r.get("err_extrapolated"), m.get("err_judged"),
                      rtol=1e-7, atol=1e-12)
            if "mesh_converged" in r:
                t.add(f"{tag} mesh-converged", r["mesh_converged"], m["mesh_converged"])


def compare_verdict_and_limiter(t, rep, ver, lim):
    t.add("verdict", rep["verdict"]["verdict"], ver["verdict"])
    for k, v in rep["verdict"]["conditions"].items():
        t.add(f"verdict condition {k}", v, ver["conditions"].get(k))
    for lv in LEVELS:
        r = rep["limiter"]["per_level"][lv]
        m = lim["per_level"][lv]
        for k in ("A", "N"):
            t.add(f"limiter {lv} {k} state", r[k], m[k])
        for k in ("P_K_pct", "delta_K_pp", "rms_A_pct", "rms_N_pct"):
            if k in r or k in m:
                t.add(f"limiter {lv} {k}", r.get(k), m.get(k), rtol=1e-7, atol=1e-12)
    rr = rep["limiter"]["rule"]
    t.add("limiter rule level", rr["level"], lim["rule"]["level"])
    t.add("limiter rule P_K %", rr["P_K_pct"], lim["rule"].get("P_K_pct"), rtol=1e-7)
    t.add("limiter costs accuracy", rr["costs_accuracy"], lim["rule"].get("costs_accuracy"))
    t.add("limiter fading", rr["fading"], lim["rule"]["fading"])
    for k, v in rr["ratios"].items():
        t.add(f"limiter ratio {k}", v, lim["rule"]["ratios"].get(k), rtol=1e-7)


# ----------------------------------------------------------------------------------------------------- derived mode
def derived(report_path, out_dir):
    rep = json.loads(Path(report_path).read_text())
    bl = Blasius()
    bc = bl.checks()
    t = Table()
    compare_blasius(t, rep, bc)
    runs = {r["run"]: r for r in rep["runs"]}
    for name, r in runs.items():
        xs = plate_x(r["level"])
        for i in STATIONS:
            s = r["stations"][str(i)]
            x = xs[i * REFINE[r["level"]]]
            t.add(f"{name} station {i} x", s["x"], x, rtol=1e-12)
            t.add(f"{name} station {i} node x (Float32) near x", True, abs(s["x_node"] - x) <= 1e-6 * max(1.0, x))
            t.add(f"{name} station {i} Blasius Cf", s["cf_blasius"], bl.cf(x), rtol=1e-9)
            t.add(f"{name} station {i} error", s["err"], s["cf"] / bl.cf(x) - 1.0, rtol=1e-7, atol=1e-12)
        tot = r["cd_total_vs_blasius"]
        t.add(f"{name} total drag reference", tot["blasius_both_sides"], blasius_both_sides(bl.kappa), rtol=1e-10)
        t.add(f"{name} total drag ratio", tot["ratio"], tot["cd"] / blasius_both_sides(bl.kappa), rtol=1e-10)
        t.add(f"{name} CD in the table equals the history's", r["cd_history"], tot["cd"], rtol=0.0)
        n = N_L1 * REFINE[r["level"]]
        t.add(f"{name} window nodes", r["cf_window"]["nodes"], len(window_nodes(xs)))
        t.add(f"{name} beyond-window nodes", r["cf_beyond"]["nodes"],
              sum(1 for x in xs if BEYOND[0] < x <= BEYOND[1]))
        t.add(f"{name} symmetry pairs", r["self_checks"]["symmetry_pairs"], len(window_nodes(xs)))
        t.add(f"{name} quadrature rel", r["self_checks"]["quadrature_rel"],
              abs(r["self_checks"]["cf_quadrature_cd"] - r["self_checks"]["cd_history"]) / r["self_checks"]["cd_history"],
              rtol=1e-6)
        t.add(f"{name} plate nodes on the level", n + 1, len(xs))
    studies = {"default": station_study({lv: {i: runs["A-" + lv]["stations"][str(i)]["cf"] for i in STATIONS}
                                         for lv in LEVELS}, bl.kappa),
               "none": station_study({lv: {i: runs["N-" + lv]["stations"][str(i)]["cf"] for i in STATIONS}
                                      for lv in LEVELS}, bl.kappa)}
    compare_studies(t, rep, studies, "")
    for setting, pre in (("default", "A-"), ("none", "N-")):
        t.add(f"{setting} RMS by level equals the runs'", rep["studies"][setting]["rms_by_level"],
              [runs[pre + lv]["cf_window"]["rms"] for lv in LEVELS])
    a3 = runs["A-L3"]
    ver = verdict(all(runs[n]["self_checks"]["pass"] for n in runs),
                  [runs["A-" + lv]["state"] == "converged" for lv in LEVELS],
                  a3["cf_window"]["rms"], a3["cf_window"]["max_abs"], studies["default"], a3["profile"]["max_abs_u_error"])
    per = {}
    for lv in LEVELS:
        a, nn = runs["A-" + lv], runs["N-" + lv]
        p = {"A": a["state"], "N": nn["state"], "rms_A_pct": 100 * a["cf_window"]["rms"],
             "rms_N_pct": 100 * nn["cf_window"]["rms"]}
        p["delta_K_pp"] = p["rms_A_pct"] - p["rms_N_pct"]
        # P_K needs every window node's Cf: not in report.json, so the reported value is carried for the rule's
        # arithmetic and marked as not recomputed
        p["P_K_pct"] = rep["limiter"]["per_level"][lv]["P_K_pct"]
        per[lv] = p
    lim = {"per_level": per, "rule": limiter_rule(per)}
    compare_verdict_and_limiter(t, rep, ver, lim)
    result = {"mode": "derived", "report": str(report_path), "blasius": bc, "studies": studies, "verdict": ver,
              "limiter": lim, "not_recomputed_here": [
                  "every window node's Cf (RMS, largest error, mean), the sides, symmetry and quadrature checks, "
                  "P_K, the domain check, the profile and convergence: they need SU2's files (the evidence mode)"]}
    intro = ["Written by `Validation/tools/p14_recheck_a.py derived` from the tracked `report.json` alone: every figure "
             "that the report's own tabulated values determine is recomputed with code written from the specification "
             "(sections 3.3-3.7), not from the tool. P_K is carried from the report into the rule's arithmetic (its "
             "inputs are not in report.json). The figures that need SU2's files wait for `evidence` on the T7.",
             "", f"Blasius here: {bc['method']}; f''(0) = {bc['kappa']:.17g} (literature {KAPPA_LIT:.17g}, "
             f"difference {bc['literature_diff']:.1e}; step halved: {bc['step_halving_diff']:.1e}); beta = "
             f"{bc['beta']:.12g}; momentum integral minus 2 f''(0): {bc['momentum_minus_2kappa']:.1e}.",
             "", f"Verdict recomputed: **{ver['verdict']}** (stations counted: {ver['stations_counted']}); limiter "
             f"rule: level {lim['rule']['level']}, costs accuracy {lim['rule'].get('costs_accuracy')}, fading "
             f"{lim['rule']['fading']}.", "", SPREAD_NOTE]
    ok = write_outputs(out_dir, "recheck-derived", "P14 Part A: independent recheck of report.json's derived figures",
                       intro, result, t)
    return ok, result, t


# ---------------------------------------------------------------------------------------------------- evidence mode
def evidence(ev_dir, report_path, out_dir):
    rep = json.loads(Path(report_path).read_text())
    bl = Blasius()
    bc = bl.checks()
    t = Table()
    compare_blasius(t, rep, bc)
    found = {p.name: p for p in sorted(Path(ev_dir).iterdir()) if (p / "run.json").exists()}
    missing = [r for r in RUNS if r not in found]
    if missing:
        sys.exit(f"p14-recheck: evidence folders missing in {ev_dir}: {missing}")
    runs = {name: evaluate_run(found[name], bl) for name in RUNS}
    reps = {r["run"]: r for r in rep["runs"]}
    for name, m in runs.items():
        r = reps[name]
        t.add(f"{name} level", r["level"], m["level"])
        t.add(f"{name} limiter", r["limiter"], m["limiter"])
        t.add(f"{name} doubled domain", r["domain2"], m["domain2"])
        t.add(f"{name} case constants as specified", True, m["case_constants_agree"])
        t.add(f"{name} history rows", r["rows"], m["criterion"]["rows"])
        t.add(f"{name} state", r["state"], m["state"])
        c, mc = r["criterion"], m["criterion"]
        t.add(f"{name} branch", c["branch"], mc["branch"])
        t.add(f"{name} last relrms[P]", c["last_relrms_p"], mc["last_relrms_p"], rtol=1e-12)
        t.add(f"{name} target branch passes", c["target_branch_pass"], mc["target_branch_pass"])
        t.add(f"{name} cap branch passes", c["cap_branch_pass"], mc["cap_branch_pass"])
        t.add(f"{name} band worst relrms[P]", c["p13"]["band_worst_relrms_p"], mc["p13"]["band_worst_relrms_p"],
              rtol=1e-12)
        for k in ("CL", "CD"):
            t.add(f"{name} {k} span over the band", c["p13"][k]["span"], mc["p13"][k]["span"], rtol=1e-6, atol=1e-15)
        t.add(f"{name} CD (history)", r["cd_history"], m["cd_history"], rtol=0.0)
        s, ms = r["self_checks"], m["self_checks"]
        for k in ("upper_count", "lower_count", "cells_one_side", "two_end_nodes"):
            t.add(f"{name} sides {k}", s["sides"][k], ms["sides"][k])
        t.add(f"{name} sides: no duplicates, every wall node on y = 0", True,
              ms["sides"]["no_duplicates"] and ms["sides"]["all_on_y0"])
        t.add(f"{name} symmetry pairs", s["symmetry_pairs"], ms["symmetry_pairs"])
        t.add(f"{name} symmetry max rel", s["symmetry_max_rel"], ms["symmetry_max_rel"], atol=1e-12)
        t.add(f"{name} Cf quadrature", s["cf_quadrature_cd"], ms["cf_quadrature_cd"], rtol=1e-9)
        t.add(f"{name} quadrature passes", s["quadrature_pass"], ms["quadrature_pass"])
        t.add(f"{name} self-checks pass", s["pass"], ms["pass"])
        w, mw = r["cf_window"], m["cf_window"]
        t.add(f"{name} window nodes", w["nodes"], mw["nodes"])
        for k in ("rms", "max_abs", "mean"):
            t.add(f"{name} Cf error {k}", w[k], mw[k], rtol=1e-6, atol=1e-12)
        t.add(f"{name} Cf largest error at x", w["max_at_x"], mw["max_at_x"], atol=1e-6)
        t.add(f"{name} beyond-window nodes", r["cf_beyond"]["nodes"], m["cf_beyond"]["nodes"])
        t.add(f"{name} beyond-window mean", r["cf_beyond"]["mean"], m["cf_beyond"]["mean"], rtol=1e-6, atol=1e-12)
        for i in STATIONS:
            a, b = r["stations"][str(i)], m["stations"][i]
            t.add(f"{name} station {i} Cf", a["cf"], b["cf"], rtol=1e-12)
            t.add(f"{name} station {i} error", a["err"], b["err"], rtol=1e-6, atol=1e-12)
        t.add(f"{name} Cp range on the plate", r["cp_range_plate"], m["cp_range_plate"])
        p, mp = r["profile"], m["profile"]
        t.add(f"{name} profile nodes eta <= 8", p["nodes_eta_le_8"], mp["nodes_eta_le_8"])
        t.add(f"{name} profile largest |u/U - f'|", p["max_abs_u_error"], mp["max_abs_u_error"], atol=1e-6)
        t.add(f"{name} profile at eta", p["at_eta"], mp["at_eta"], atol=1e-6)
        for k in ("eta", "v_sqrtRex", "blasius"):
            t.add(f"{name} edge {k}", p["v_edge"][k], mp["v_edge"][k], atol=1e-6)
        for k in range(2):
            t.add(f"{name} u/U on the upstream boundary [{k}]", p["u_on_upstream_boundary"][k],
                  mp["u_on_upstream_boundary"][k], atol=1e-6)
        t.add(f"{name} total drag ratio", r["cd_total_vs_blasius"]["ratio"], m["cd_total_vs_blasius"]["ratio"],
              rtol=1e-10)
    studies = {}
    for setting, pre in (("default", "A-"), ("none", "N-")):
        studies[setting] = station_study({lv: {i: runs[pre + lv]["stations"][i]["cf"] for i in STATIONS}
                                          for lv in LEVELS}, bl.kappa)
    compare_studies(t, rep, studies, "")
    # P_K and the domain check from every window node
    per = {}
    for lv in LEVELS:
        a, nn = runs["A-" + lv], runs["N-" + lv]
        p = {"A": a["state"], "N": nn["state"], "rms_A_pct": 100 * a["cf_window"]["rms"],
             "rms_N_pct": 100 * nn["cf_window"]["rms"]}
        p["delta_K_pp"] = p["rms_A_pct"] - p["rms_N_pct"]
        if p["A"] == "converged" and p["N"] == "converged":
            xs = plate_x(lv)
            d = [(a["_cf_upper"][j] - nn["_cf_upper"][j]) / bl.cf(xs[j]) for j in window_nodes(xs)]
            p["P_K_pct"] = 100 * math.sqrt(sum(v * v for v in d) / len(d))
        per[lv] = p
    lim = {"per_level": per, "rule": limiter_rule(per)}
    xs2 = plate_x("L2")
    dd = [runs["D-L2"]["_cf_upper"][j] / runs["A-L2"]["_cf_upper"][j] - 1.0 for j in window_nodes(xs2)]
    domain = {"rms_rel": math.sqrt(sum(v * v for v in dd) / len(dd)), "nodes": len(dd)}
    t.add("domain check RMS", rep["domain"]["rms_rel"], domain["rms_rel"], rtol=1e-6, atol=1e-12)
    t.add("domain check nodes", rep["domain"]["nodes"], domain["nodes"])
    a3 = runs["A-L3"]
    ver = verdict(all(runs[n]["self_checks"]["pass"] for n in runs),
                  [runs["A-" + lv]["state"] == "converged" for lv in LEVELS],
                  a3["cf_window"]["rms"], a3["cf_window"]["max_abs"], studies["default"], a3["profile"]["max_abs_u_error"])
    compare_verdict_and_limiter(t, rep, ver, lim)
    for m in runs.values():
        m.pop("_cf_upper", None)
    result = {"mode": "evidence", "evidence": str(ev_dir), "report": str(report_path), "blasius": bc, "runs": runs,
              "studies": studies, "domain": domain, "verdict": ver, "limiter": lim}
    intro = ["Written by `Validation/tools/p14_recheck_a.py evidence` from SU2's own files in each evidence folder "
             "(`surface_flow.vtu`, `flow.vtu`, `history.csv`, `solver.log`, `run.json`), with code written from the "
             "specification (sections 3.1-3.7), not from the tool, and compared with every figure in `report.json`.",
             "", f"Blasius here: {bc['method']}; f''(0) = {bc['kappa']:.17g} (literature difference "
             f"{bc['literature_diff']:.1e}); beta = {bc['beta']:.12g}.",
             "", f"Verdict recomputed: **{ver['verdict']}** (stations counted: {ver['stations_counted']}); limiter rule: "
             f"level {lim['rule']['level']}, P_K {lim['rule'].get('P_K_pct')} %, costs accuracy "
             f"{lim['rule'].get('costs_accuracy')}, fading {lim['rule']['fading']}; domain check RMS "
             f"{100 * domain['rms_rel']:.4f} %.", "", SPREAD_NOTE]
    ok = write_outputs(out_dir, "recheck", "P14 Part A: independent recomputation from SU2's files", intro, result, t)
    return ok, result, t


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("blasius")
    d = sub.add_parser("derived")
    d.add_argument("--report", default=str(PUB / "report.json"))
    d.add_argument("--out", default=str(PUB))
    e = sub.add_parser("evidence")
    e.add_argument("--dir", default=str(EVIDENCE))
    e.add_argument("--report", default=str(PUB / "report.json"))
    e.add_argument("--out", default=str(PUB))
    a = ap.parse_args(argv)
    if a.cmd == "blasius":
        print(json.dumps(Blasius().checks(), indent=1))
        return 0
    ok, result, table = derived(a.report, a.out) if a.cmd == "derived" else evidence(a.dir, a.report, a.out)
    bad = table.disagreements()
    print(f"p14-recheck {a.cmd}: {len(table.rows) - len(bad)} of {len(table.rows)} figures agree; verdict "
          f"{result['verdict']['verdict']}; written to {a.out}")
    for r in bad:
        print(f"  DISAGREES: {r['quantity']}: report {_fmt(r['report'])}, recheck {_fmt(r['recheck'])}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
