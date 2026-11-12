# Independent reference values for tiny.su2 used by the volmesh tests (volmesh_test_support.hpp).
# Run: /usr/bin/python3 -I reference_values.py ../data/su2-tiny/tiny.su2
# Different formulas from the C++ code: circumcentre by Cramer's rule, faces counted in a
# dictionary, wall volume from the file's own face orientation.
import math, sys
from collections import Counter

def read(path):
    lines = [l.strip() for l in open(path)]
    i = 0
    def val(l): return l.split('=', 1)[1].strip()
    while not lines[i].startswith('NDIME'): i += 1
    nd = int(val(lines[i])); i += 1
    while not lines[i].startswith('NELEM'): i += 1
    ne = int(val(lines[i])); cells = [list(map(int, l.split()))[:-1] for l in lines[i+1:i+1+ne]]; i += 1 + ne
    while not lines[i].startswith('NPOIN'): i += 1
    npn = int(val(lines[i])); pts = [tuple(map(float, l.split()[:nd])) for l in lines[i+1:i+1+npn]]; i += 1 + npn
    while not lines[i].startswith('NMARK'): i += 1
    nm = int(val(lines[i])); i += 1
    markers = {}
    for _ in range(nm):
        name = val(lines[i]); k = int(val(lines[i+1]))
        markers[name] = [list(map(int, l.split())) for l in lines[i+2:i+2+k]]
        i += 2 + k
    return nd, cells, pts, markers

def sub(a, b): return tuple(x - y for x, y in zip(a, b))
def dot(a, b): return sum(x * y for x, y in zip(a, b))
def cross(a, b): return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])
def det3(m): return dot(m[0], cross(m[1], m[2]))

def radius_ratio(P):
    a, b, c = sub(P[1], P[0]), sub(P[2], P[0]), sub(P[3], P[0])
    six = det3((a, b, c))
    if six <= 0: return 0.0
    faces = [(0,1,2),(0,1,3),(0,2,3),(1,2,3)]
    area = sum(0.5 * math.sqrt(dot(n, n)) for n in (cross(sub(P[j], P[i]), sub(P[k], P[i])) for i, j, k in faces))
    r = (six / 6.0) * 3.0 / area
    # circumcenter x solves 2 e.x = |e|^2 for e in (a, b, c): Cramer's rule
    rhs = (dot(a, a) / 2, dot(b, b) / 2, dot(c, c) / 2)
    D = det3((a, b, c))
    def col(m, j, v): return tuple(tuple(v[i] if jj == j else m[i][jj] for jj in range(3)) for i in range(3))
    M = (a, b, c)
    x = tuple(det3(col(M, j, rhs)) / D for j in range(3))
    R = math.sqrt(dot(x, x))
    return min(1.0, 3.0 * r / R)

nd, cells, pts, markers = read(sys.argv[1])
P = lambda idx: [pts[k] for k in idx]
q = [radius_ratio(P(c[1:5])) for c in cells]
n = len(q)
s = sorted(q)
rank = max(1, (n + 99) // 100)
hist = [0]*20
for v in q: hist[min(19, int(v * 20))] += 1
print("cells", n, "nodes", len(pts), "markers", {k: len(v) for k, v in markers.items()})
print("quality min %.17g mean %.17g max %.17g p1 %.17g" % (s[0], sum(q)/n, s[-1], s[rank-1]))
print("poor", sum(1 for v in q if v < 0.1), "hist", hist)
# faces
fc = Counter()
tet_faces = [(0,2,1),(0,1,3),(1,2,3),(0,3,2)]
for c in cells:
    nodes = c[1:5]
    for f in tet_faces: fc[tuple(sorted(nodes[i] for i in f))] += 1
bnd = {k for k, v in fc.items() if v == 1}
marked = set()
for faces in markers.values():
    for f in faces: marked.add(tuple(sorted(f[1:4])))
print("boundary faces", len(bnd), "unmarked", len(bnd - marked), "marker faces not on boundary", len(marked - bnd), "nonmanifold", sum(1 for v in fc.values() if v > 2))
# wall volume from the file's own face orientation
wall = markers['wall']
vol = sum(det3(tuple(pts[k] for k in f[1:4])) for f in wall) / 6.0
print("wall volume (file orientation) %.17g" % vol, "wall nodes", len({k for f in wall for k in f[1:4]}))
# slice x = 0.5, normal +x
crossed = [c for c in cells if min(pts[k][0] - 0.5 for k in c[1:5]) <= 0 < max(pts[k][0] - 0.5 for k in c[1:5])]
sc = Counter()
for c in crossed:
    for f in tet_faces: sc[tuple(sorted(c[1:5][i] for i in f))] += 1
outer = sum(1 for v in sc.values() if v == 1)
print("slice cells", len(crossed), "outer faces", outer)
