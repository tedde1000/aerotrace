# wallhash.py MESH.su2 ...: hash of the wall triangles by coordinates (independent of node numbering)
import hashlib, sys
for path in sys.argv[1:]:
    lines = open(path).read().split("\n"); i = 0; pts = []; tris = []
    while i < len(lines):
        t = lines[i].strip()
        if t.startswith("NPOIN="):
            n = int(t.split("=")[1].split()[0])
            pts = [tuple(round(float(v), 9) for v in lines[i + 1 + k].split()[:3]) for k in range(n)]; i += n
        elif t.startswith("MARKER_TAG=") and t.split("=")[1].strip() == "wall":
            m = int(lines[i + 1].split("=")[1]); tris = [tuple(int(v) for v in lines[i + 2 + k].split()[1:4]) for k in range(m)]; i += m
        i += 1
    key = sorted(tuple(sorted(pts[v] for v in tri)) for tri in tris)
    print("%-12s wall triangles %6d hash %s" % (path.split("/")[-2], len(key), hashlib.md5(repr(key).encode()).hexdigest()[:12]))
