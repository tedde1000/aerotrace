# Gmsh repeatability tools (V-2)

- `mesh-once.sh`: mesh a prepared folder once with one changed setting; prints the md5 and cell count.
- `wallhash.py MESH.su2 ...`: hash of the `wall` triangles by coordinates, so two meshes with the same wall
  but different numbering compare equal.
- `noaslr.py PROGRAM ARGS...`: start a program with ASLR disabled (`posix_spawn` flag 0x100). Heap addresses
  still differ between runs on macOS 27, so it does not make Gmsh repeatable.

Solve a mesh with `Scripts/aerotrace.sh solve run --case CASE --mesh MESH --dir DIR --geometry STL`.
Results of session 11: `Documentation/VALIDATION.md`, V-2; raw outputs in `Validation/runs/gmsh-repeatability/`.
