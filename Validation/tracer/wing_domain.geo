// AEROTRACE external-aero meshing recipe: wing STL -> box air domain -> tets
// Gmsh 4.15 .geo script (built-in kernel + discrete STL surfaces).
// Axes: X downstream, Y spanwise, Z up; SI metres. Wing chord 1 m, span 4 m,
// leading edge at x = 0 (see Validation/tools/make_wing_stl.py).
//
// Run (script does meshing and writing; "-" = parse, then exit):
//   gmsh wing_domain.geo -nt 8 -log run.log -
// Every tunable below can be overridden from the command line, e.g.
//   -setnumber lc_wall 0.03 -setstring out_dir "/abs/path/"
// CLI-driven variant (script only builds the model):
//   gmsh wing_domain.geo -setnumber do_mesh 0 -3 -nt 8 -o wing.su2
// Relative paths are resolved from the directory of this .geo file.

// ------------------------------------------------------------ tunables ---
If(!Exists(stl_file))  stl_file = "../runs/gmsh-dev/wing_split.stl"; EndIf
If(!Exists(out_dir))   out_dir  = "../runs/gmsh-dev/";        EndIf
If(!Exists(out_base))  out_base = "wing";                      EndIf
If(!Exists(do_mesh))   do_mesh  = 1;   EndIf  // 1: Mesh 3 + Save here
If(!Exists(nthreads))  nthreads = 8;   EndIf
If(!Exists(analyse))   analyse  = 1;   EndIf  // print quality statistics

// Body reference (used for the box extents)
If(!Exists(chord))     chord = 1.0;    EndIf
If(!Exists(x_le))      x_le  = 0.0;    EndIf
If(!Exists(half_span)) half_span = 2.0; EndIf

// Outer box in chords: upstream of LE, downstream of TE, beyond each tip,
// above and below
If(!Exists(n_up))      n_up   = 10;    EndIf
If(!Exists(n_down))    n_down = 20;    EndIf
If(!Exists(n_side))    n_side = 10;    EndIf
If(!Exists(n_vert))    n_vert = 10;    EndIf

// Mesh sizes [m]
If(!Exists(lc_wall))   lc_wall  = 0.03;  EndIf // wing surface size
If(!Exists(lc_far))    lc_far   = 2.0;   EndIf // far-field size
If(!Exists(dist_min))  dist_min = 0.02;  EndIf // keep lc_wall up to here
If(!Exists(dist_max))  dist_max = 6.0;   EndIf // reach lc_far here
// Wake refinement box
If(!Exists(lc_wake))   lc_wake   = 0.12;  EndIf
If(!Exists(wake_x0))   wake_x0   = 0.8;   EndIf
If(!Exists(wake_x1))   wake_x1   = 8.0;   EndIf
If(!Exists(wake_hy))   wake_hy   = 2.3;   EndIf // half width in Y
If(!Exists(wake_hz))   wake_hz   = 0.6;   EndIf // half height in Z
If(!Exists(wake_th))   wake_th   = 1.5;   EndIf // transition thickness

// STL surface handling
//  classify = 0: the STL already has one "solid" block per patch (upper,
//    lower, tips: make_wing_stl.py --split-solids). CreateTopology turns the
//    patch borders into curves, so the sharp TE and tip edges are kept.
//  classify = 1: single-solid STL from anywhere. ClassifySurfaces splits by
//    feature angle. CAUTION: a feature edge that does not separate two
//    regions (the TE of a wing whose skin wraps round a smooth LE) is
//    dropped, so the TE is not a curve and gets remeshed across.
If(!Exists(classify))      classify      = 0;   EndIf
If(!Exists(feature_angle)) feature_angle = 40;  EndIf // deg
If(!Exists(curve_angle))   curve_angle   = 180; EndIf // deg (no curve split)

// -------------------------------------------------------------- options ---
General.NumThreads = nthreads;
Geometry.Tolerance = 1e-9;
Mesh.MeshSizeFromPoints = 0;         // sizes come from the fields only
Mesh.MeshSizeFromCurvature = 0;
Mesh.MeshSizeExtendFromBoundary = 0;
Mesh.MeshSizeMax = lc_far;
Mesh.Algorithm = 6;                  // 2D: Frontal-Delaunay (remesh STL)
Mesh.Algorithm3D = 10;               // 3D: HXT (parallel Delaunay)
Mesh.Optimize = 1;                   // tet quality optimisation (Gmsh)
Mesh.OptimizeThreshold = 0.3;
Mesh.MshFileVersion = 4.1;
Mesh.Binary = 0;
Mesh.SaveAll = 0;                    // only physical groups are written

// ------------------------------------------------------------ geometry ---
Merge StrCat(stl_file);
// angle, boundary inclusion, forced reparametrisation, curve angle
If(classify)
  ClassifySurfaces{feature_angle * Pi/180, 1, 1, curve_angle * Pi/180};
Else
  CreateTopology;
EndIf
CreateGeometry;
wing[] = Surface{:};

xmin = x_le - n_up * chord;   xmax = x_le + chord + n_down * chord;
ymin = -half_span - n_side * chord; ymax = half_span + n_side * chord;
zmin = -n_vert * chord;       zmax = n_vert * chord;

p = newp;
Point(p+0) = {xmin, ymin, zmin, lc_far}; Point(p+1) = {xmax, ymin, zmin, lc_far};
Point(p+2) = {xmax, ymax, zmin, lc_far}; Point(p+3) = {xmin, ymax, zmin, lc_far};
Point(p+4) = {xmin, ymin, zmax, lc_far}; Point(p+5) = {xmax, ymin, zmax, lc_far};
Point(p+6) = {xmax, ymax, zmax, lc_far}; Point(p+7) = {xmin, ymax, zmax, lc_far};
l = newl;
Line(l+0) = {p+0, p+1}; Line(l+1) = {p+1, p+2}; Line(l+2) = {p+2, p+3};
Line(l+3) = {p+3, p+0}; Line(l+4) = {p+4, p+5}; Line(l+5) = {p+5, p+6};
Line(l+6) = {p+6, p+7}; Line(l+7) = {p+7, p+4}; Line(l+8) = {p+0, p+4};
Line(l+9) = {p+1, p+5}; Line(l+10) = {p+2, p+6}; Line(l+11) = {p+3, p+7};
c = newcl;
Curve Loop(c+0) = {l+0, l+1, l+2, l+3};       // z = zmin
Curve Loop(c+1) = {l+4, l+5, l+6, l+7};       // z = zmax
Curve Loop(c+2) = {l+0, l+9, -(l+4), -(l+8)}; // y = ymin
Curve Loop(c+3) = {l+2, l+11, -(l+6), -(l+10)}; // y = ymax
Curve Loop(c+4) = {l+3, l+8, -(l+7), -(l+11)}; // x = xmin (inlet side)
Curve Loop(c+5) = {l+1, l+10, -(l+5), -(l+9)}; // x = xmax (outlet side)
s = news;
For i In {0:5}
  Plane Surface(s+i) = {c+i};
EndFor
box[] = {s:s+5};

sl = newsl;
Surface Loop(sl)   = {box[]};
Surface Loop(sl+1) = {wing[]};
Volume(1) = {sl, sl+1};               // fluid = box minus wing

Physical Surface("wall", 1)     = {wing[]};
Physical Surface("farfield", 2) = {box[]};
Physical Volume("fluid", 3)     = {1};

// --------------------------------------------------------- size fields ---
Field[1] = Distance;
Field[1].SurfacesList = {wing[]};
Field[1].Sampling = 100;
Field[2] = Threshold;
Field[2].InField = 1;
Field[2].SizeMin = lc_wall;
Field[2].SizeMax = lc_far;
Field[2].DistMin = dist_min;
Field[2].DistMax = dist_max;
Field[2].Sigmoid = 0;                 // linear growth between DistMin/Max
Field[3] = Box;
Field[3].VIn = lc_wake;
Field[3].VOut = lc_far;
Field[3].XMin = wake_x0; Field[3].XMax = wake_x1;
Field[3].YMin = -wake_hy; Field[3].YMax = wake_hy;
Field[3].ZMin = -wake_hz; Field[3].ZMax = wake_hz;
Field[3].Thickness = wake_th;
Field[4] = Min;
Field[4].FieldsList = {2, 3};
Background Field = 4;

// ------------------------------------------------------- mesh & write ---
If(do_mesh)
  Mesh 3;
  If(analyse)
    // Prints "minJ/maxJ", "ICN" and "IGE" min/avg/max lines for the tets
    Plugin(AnalyseMeshQuality).JacobianDeterminant = 1;
    Plugin(AnalyseMeshQuality).IGEMeasure = 1;
    Plugin(AnalyseMeshQuality).ICNMeasure = 1;
    Plugin(AnalyseMeshQuality).DimensionOfElements = 3;
    Plugin(AnalyseMeshQuality).CreateView = 0;
    Plugin(AnalyseMeshQuality).Run;
  EndIf
  Save StrCat(out_dir, out_base, ".msh");
  Save StrCat(out_dir, out_base, ".su2");
  Save StrCat(out_dir, out_base, ".vtk");
EndIf
