#!/usr/bin/env python3
"""Closed, watertight, outward-oriented triangulated rectangular wing (STL).

AEROTRACE validation geometry. Python 3.9, standard library only.

Axes (SI, metres): chord along +X with the leading edge at x = 0, span along Y
from -span/2 to +span/2, thickness along Z (up).
Section: NACA 4-digit with a closed trailing edge (last thickness
coefficient -0.1036), cosine chordwise spacing, flat closed tip caps.
Every vertex is stored once and referenced by index, so a vertex shared by
neighbouring triangles is written with bit-identical coordinates.

Example:
  python3 make_wing_stl.py --naca 0012 --chord 1.0 --span 4.0 \
      --points 80 --stations 40 --out wing.stl [--binary]

Checks: every undirected edge must be used by exactly two triangles with
opposite directions (closed, consistently oriented 2-manifold) and the enclosed
volume (divergence theorem) must be positive (outward normals). Exit 1 if a
check fails (the file is still written so it can be inspected), 2 on bad input.

Test hooks for negative tests (they make the output deliberately invalid):
  --drop-triangles N   remove N triangles from the middle of the upper skin
  --intersect-copy DX  append a second copy of the wing shifted by DX along X
                       and 0.3*thickness along Z (watertight but
                       self-intersecting)
"""
import argparse
import math
import struct
import sys

TE_COEFF_CLOSED = -0.1036


def naca4(code, n):
    """Closed section loop (x, z) for a unit chord: TE, upper TE->LE, LE,
    lower LE->TE. n = number of chordwise intervals per surface."""
    if len(code) != 4 or not code.isdigit():
        raise ValueError("NACA code must be 4 digits, got %r" % code)
    m = int(code[0]) / 100.0
    p = int(code[1]) / 10.0
    t = int(code[2:]) / 100.0
    if t <= 0.0:
        raise ValueError("thickness must be > 0")
    if m > 0.0 and not (0.0 < p < 1.0):
        raise ValueError("camber position must be 1..9 when camber > 0")

    def thickness(x):
        return 5.0 * t * (0.2969 * math.sqrt(x) - 0.1260 * x - 0.3516 * x * x
                          + 0.2843 * x ** 3 + TE_COEFF_CLOSED * x ** 4)

    def camber(x):
        if m == 0.0:
            return 0.0, 0.0
        if x < p:
            return (m / (p * p) * (2 * p * x - x * x),
                    2 * m / (p * p) * (p - x))
        return (m / ((1 - p) ** 2) * ((1 - 2 * p) + 2 * p * x - x * x),
                2 * m / ((1 - p) ** 2) * (p - x))

    xs = [0.5 * (1.0 - math.cos(math.pi * i / n)) for i in range(n + 1)]
    upper, lower = [], []
    for x in xs[1:-1]:
        yt = thickness(x)
        yc, dyc = camber(x)
        th = math.atan(dyc)
        upper.append((x - yt * math.sin(th), yc + yt * math.cos(th)))
        lower.append((x + yt * math.sin(th), yc - yt * math.cos(th)))
    # Exact closed TE and LE points (thickness and camber vanish there).
    te, le = (1.0, 0.0), (0.0, 0.0)
    loop = [te] + upper[::-1] + [le] + lower
    return loop, len(upper)


def build_wing(code, chord, span, n, stations):
    loop, nu = naca4(code, n)
    M = len(loop)
    verts = []
    for j in range(stations + 1):
        y = -0.5 * span + span * j / stations
        if j == stations:
            y = 0.5 * span
        for (x, z) in loop:
            verts.append((x * chord, y, z * chord))

    def vid(j, k):
        return j * M + (k % M)

    tris, tags = [], []
    # Side skin: for ring j -> j+1; order chosen so normals point outward.
    for j in range(stations):
        for k in range(M):
            a, b = vid(j, k), vid(j, k + 1)
            c, d = vid(j + 1, k + 1), vid(j + 1, k)
            tris.append((a, d, c))
            tris.append((a, c, b))
            tags += ["upper" if k <= nu else "lower"] * 2

    # Tip caps: ladder triangulation pairing upper and lower points of the
    # same chordwise station. Loop indices: 0 = TE, 1..nu = upper (TE->LE),
    # nu+1 = LE, nu+2..2nu+1 = lower (LE->TE).
    le_k = nu + 1

    def up(i):    # i = 1..nu counted from the LE
        return le_k - i

    def lo(i):
        return le_k + i

    cap_local = [(le_k, up(1), lo(1))]
    for i in range(1, nu):
        cap_local.append((up(i), up(i + 1), lo(i + 1)))
        cap_local.append((up(i), lo(i + 1), lo(i)))
    cap_local.append((up(nu), 0, lo(nu)))
    for j, ny, tg in ((0, -1.0, "tip_ymin"), (stations, 1.0, "tip_ymax")):
        for (p, q, r) in cap_local:
            t = (vid(j, p), vid(j, q), vid(j, r))
            if tri_normal(verts, t)[1] * ny < 0.0:
                t = (t[0], t[2], t[1])
            tris.append(t)
            tags.append(tg)
    return verts, tris, tags


def tri_normal(verts, t):
    (x0, y0, z0), (x1, y1, z1), (x2, y2, z2) = (verts[i] for i in t)
    ux, uy, uz = x1 - x0, y1 - y0, z1 - z0
    vx, vy, vz = x2 - x0, y2 - y0, z2 - z0
    return (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)


def check_watertight(tris):
    """Return list of problems (empty if closed and consistently oriented)."""
    directed = {}
    for t in tris:
        for e in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            directed[e] = directed.get(e, 0) + 1
    problems = []
    for (a, b), cnt in directed.items():
        if cnt != 1:
            problems.append("edge %d->%d used %d times in the same direction"
                            % (a, b, cnt))
        elif (b, a) not in directed:
            problems.append("edge %d-%d is a boundary edge (one triangle)"
                            % (a, b))
    for t in tris:
        if len(set(t)) != 3:
            problems.append("degenerate triangle %r" % (t,))
    return problems


def stats(verts, tris):
    vol = 0.0
    proj = 0.0
    zero_area = 0
    for t in tris:
        p0, p1, p2 = (verts[i] for i in t)
        vol += (p0[0] * (p1[1] * p2[2] - p1[2] * p2[1])
                - p0[1] * (p1[0] * p2[2] - p1[2] * p2[0])
                + p0[2] * (p1[0] * p2[1] - p1[1] * p2[0]))
        nx, ny, nz = tri_normal(verts, t)
        if nx * nx + ny * ny + nz * nz == 0.0:
            zero_area += 1
        proj += abs(nz) * 0.5
    used = sorted({i for t in tris for i in t})
    lo = [min(verts[i][a] for i in used) for a in range(3)]
    hi = [max(verts[i][a] for i in used) for a in range(3)]
    # Upper + lower skins both project onto the planform: divide by two.
    return vol / 6.0, 0.5 * proj, lo, hi, zero_area


def write_stl(path, verts, tris, binary, name="aerotrace_wing", tags=None):
    if tags is not None and not binary:
        # One "solid" block per patch (upper, lower, tip_ymin, tip_ymax).
        # Gmsh reads each block as its own discrete surface, so the patch
        # borders (sharp TE, tip edges) survive ClassifySurfaces.
        fmt = ["%.17g %.17g %.17g" % v for v in verts]
        order = []
        for tg in tags:
            if tg not in order:
                order.append(tg)
        with open(path, "w") as f:
            for tg in order:
                f.write("solid %s\n" % tg)
                for t, g in zip(tris, tags):
                    if g != tg:
                        continue
                    n = tri_normal(verts, t)
                    ln = math.sqrt(sum(c * c for c in n)) or 1.0
                    f.write("  facet normal %.9g %.9g %.9g\n    outer loop\n"
                            % tuple(c / ln for c in n))
                    for i in t:
                        f.write("      vertex %s\n" % fmt[i])
                    f.write("    endloop\n  endfacet\n")
                f.write("endsolid %s\n" % tg)
        return
    if binary:
        with open(path, "wb") as f:
            f.write(name.encode("ascii")[:80].ljust(80, b" "))
            f.write(struct.pack("<I", len(tris)))
            for t in tris:
                n = tri_normal(verts, t)
                ln = math.sqrt(sum(c * c for c in n)) or 1.0
                f.write(struct.pack("<3f", *(c / ln for c in n)))
                for i in t:
                    f.write(struct.pack("<3f", *verts[i]))
                f.write(b"\0\0")
    else:
        fmt = ["%.17g %.17g %.17g" % v for v in verts]
        with open(path, "w") as f:
            f.write("solid %s\n" % name)
            for t in tris:
                n = tri_normal(verts, t)
                ln = math.sqrt(sum(c * c for c in n)) or 1.0
                f.write("  facet normal %.9g %.9g %.9g\n    outer loop\n"
                        % tuple(c / ln for c in n))
                for i in t:
                    f.write("      vertex %s\n" % fmt[i])
                f.write("    endloop\n  endfacet\n")
            f.write("endsolid %s\n" % name)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--naca", default="0012")
    ap.add_argument("--chord", type=float, default=1.0)
    ap.add_argument("--span", type=float, default=4.0)
    ap.add_argument("--points", type=int, default=80,
                    help="chordwise intervals per surface (cosine spacing)")
    ap.add_argument("--stations", type=int, default=40,
                    help="spanwise intervals")
    ap.add_argument("--out", required=True)
    ap.add_argument("--binary", action="store_true")
    ap.add_argument("--split-solids", action="store_true",
                    help="ASCII only: write upper/lower/tip_ymin/tip_ymax as "
                         "separate solid blocks (keeps the sharp TE as a "
                         "patch border in Gmsh)")
    ap.add_argument("--drop-triangles", type=int, default=0,
                    help="TEST HOOK: remove N triangles (makes it leak)")
    ap.add_argument("--intersect-copy", type=float, default=None,
                    help="TEST HOOK: add a copy shifted by DX (intersects)")
    a = ap.parse_args(argv)
    if a.chord <= 0 or a.span <= 0 or a.points < 4 or a.stations < 1:
        print("error: need chord>0, span>0, points>=4, stations>=1",
              file=sys.stderr)
        return 2
    try:
        verts, tris, tags = build_wing(a.naca, a.chord, a.span, a.points,
                                 a.stations)
    except ValueError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2

    if a.intersect_copy is not None:
        nv = len(verts)
        t_max = max(v[2] for v in verts)
        verts += [(x + a.intersect_copy, y, z + 0.3 * t_max)
                  for (x, y, z) in verts]
        tris += [(p + nv, q + nv, r + nv) for (p, q, r) in tris]
        tags += [g + "_copy" for g in tags]
    if a.drop_triangles > 0:
        mid = len(tris) // 4  # middle of the side skin, upper surface region
        del tris[mid:mid + a.drop_triangles]
        del tags[mid:mid + a.drop_triangles]
    if a.split_solids and a.binary:
        print("error: --split-solids needs ASCII output", file=sys.stderr)
        return 2

    write_stl(a.out, verts, tris, a.binary,
              tags=tags if a.split_solids else None)
    vol, planform, lo, hi, zero_area = stats(verts, tris)
    problems = check_watertight(tris)
    print("file            : %s (%s)" % (a.out, "binary" if a.binary
                                          else "ascii"))
    print("section         : NACA %s, closed TE, %d intervals per surface"
          % (a.naca, a.points))
    print("triangles       : %d" % len(tris))
    print("vertices        : %d" % len({i for t in tris for i in t}))
    print("bbox min        : %.6f %.6f %.6f" % tuple(lo))
    print("bbox max        : %.6f %.6f %.6f" % tuple(hi))
    print("planform area   : %.6f m^2 (chord*span = %.6f)"
          % (planform, a.chord * a.span))
    print("enclosed volume : %.6f m^3 (positive = outward normals)" % vol)
    print("zero-area tris  : %d" % zero_area)
    ok = not problems and vol > 0.0 and zero_area == 0
    if problems:
        print("watertight      : FAIL (%d problems), e.g.:" % len(problems))
        for p in problems[:5]:
            print("    " + p)
    else:
        print("watertight      : OK (every edge shared by exactly 2 "
              "triangles, opposite directions)")
    if vol <= 0.0:
        print("orientation     : FAIL (volume not positive)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
