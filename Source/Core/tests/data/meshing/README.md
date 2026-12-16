# Test data: meshing

Real Gmsh 4.15.2 logs from the negative tests of `Documentation/research/gmsh.md` section 5,
copied unchanged from `Logs/`. Both runs used `Validation/tracer/wing_domain.geo` with
`classify = 1`.

| File | Copied from | Input | What it shows |
|---|---|---|---|
| `gmsh-leaky-surface.log` | `Logs/gmsh-neg-leaky-kg0.log` | wing STL with 3 triangles dropped, wrapper default (abort on error) | no `Error` line; `Model has 0 non manifold mesh edges and 5 boundary mesh edges`; `Warning : 58 elements remain invalid in surface 12`; Gmsh still wrote a (wrong) mesh |
| `gmsh-self-intersecting.log` | `Logs/gmsh-neg-selfint-kg1.log` | two overlapping wings, keep-going mode (`AEROTRACE_GMSH_KEEPGOING=1`) | `Error   : HXT 3D mesh failed`, then `Warning : No elements in volume 1` and `Done meshing 3D` |

The successful run's log is `../su2-tiny/gmsh.log`.
