#!/usr/bin/python3 -I
"""AEROTRACE: inspect a Gmsh .msh volume mesh (runs inside /usr/bin/python3
with the SDK's gmsh.py, see gmsh-run.py for why).

Usage: gmsh-meshcheck.py mesh.msh [wall_name] [te_x]
Prints one "key: value" line per metric (machine-parsable):
  elements.<type>, wall.triangles, wall.area, wall.volume (divergence theorem
  over the wall triangles, normals as stored), wall.te_nodes (wall nodes with
  x >= te_x - 1e-7 and |z| < 1e-6), wall.edge_min/max/mean,
  quality.<measure>.min/p01/mean (Gmsh element qualities on all tets:
  minSICN, minSIGE, gamma), quality.<measure>.below_0.1
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "gmsh", "lib"))
import gmsh  # noqa: E402


def main():
    path = sys.argv[1]
    wall_name = sys.argv[2] if len(sys.argv) > 2 else "wall"
    te_x = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
    gmsh.initialize(readConfigFiles=False)
    gmsh.option.setNumber("General.Terminal", 0)
    gmsh.open(path)
    types, tags, _ = gmsh.model.mesh.getElements()
    for t, tg in zip(types, tags):
        name = gmsh.model.mesh.getElementProperties(t)[0]
        print("elements.%s: %d" % (name.replace(" ", "_"), len(tg)))
    ntag, coord, _ = gmsh.model.mesh.getNodes()
    xyz = {int(n): (coord[3 * i], coord[3 * i + 1], coord[3 * i + 2])
           for i, n in enumerate(ntag)}
    print("nodes: %d" % len(xyz))

    wall_tris = []
    for dim, ptag in gmsh.model.getPhysicalGroups(2):
        if gmsh.model.getPhysicalName(dim, ptag) != wall_name:
            continue
        for ent in gmsh.model.getEntitiesForPhysicalGroup(dim, ptag):
            et, _, en = gmsh.model.mesh.getElements(2, ent)
            for t, conn in zip(et, en):
                if t == 2:
                    c = [int(v) for v in conn]
                    wall_tris += [c[i:i + 3] for i in range(0, len(c), 3)]
    area = vol = 0.0
    edges = {}
    wall_nodes = set()
    for a, b, c in wall_tris:
        p, q, r = xyz[a], xyz[b], xyz[c]
        u = [q[i] - p[i] for i in range(3)]
        v = [r[i] - p[i] for i in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2],
             u[0] * v[1] - u[1] * v[0])
        area += 0.5 * (n[0] ** 2 + n[1] ** 2 + n[2] ** 2) ** 0.5
        vol += (p[0] * n[0] + p[1] * n[1] + p[2] * n[2]) / 6.0
        for e in ((a, b), (b, c), (c, a)):
            k = (min(e), max(e))
            if k not in edges:
                s, t2 = xyz[k[0]], xyz[k[1]]
                edges[k] = sum((s[i] - t2[i]) ** 2 for i in range(3)) ** 0.5
        wall_nodes.update((a, b, c))
    print("wall.triangles: %d" % len(wall_tris))
    print("wall.nodes: %d" % len(wall_nodes))
    print("wall.area: %.6f" % area)
    print("wall.volume: %.6f" % vol)
    te = [n for n in wall_nodes
          if xyz[n][0] >= te_x - 1e-7 and abs(xyz[n][2]) < 1e-6]
    print("wall.te_nodes: %d" % len(te))
    print("wall.xmax: %.9f" % max(xyz[n][0] for n in wall_nodes))
    el = sorted(edges.values())
    if el:
        print("wall.edge_min: %.5f" % el[0])
        print("wall.edge_mean: %.5f" % (sum(el) / len(el)))
        print("wall.edge_max: %.5f" % el[-1])

    _, tet_tags, _ = gmsh.model.mesh.getElements(3)
    tets = [int(t) for arr in tet_tags for t in arr]
    for q in ("minSICN", "minSIGE", "gamma"):
        vals = sorted(gmsh.model.mesh.getElementQualities(tets, q))
        if not vals:
            continue
        n = len(vals)
        print("quality.%s.min: %.4f" % (q, vals[0]))
        print("quality.%s.p01: %.4f" % (q, vals[n // 100]))
        print("quality.%s.mean: %.4f" % (q, sum(vals) / n))
        print("quality.%s.below_0.1: %d" % (q, sum(1 for x in vals if x < 0.1)))
        print("quality.%s.negative: %d" % (q, sum(1 for x in vals if x <= 0)))
    gmsh.finalize()


if __name__ == "__main__":
    main()
