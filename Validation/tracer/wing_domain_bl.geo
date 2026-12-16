// AEROTRACE EXPERIMENT: wing_domain.geo + prism boundary layer obtained by
// extruding the (remeshed) wing surfaces along their normals - the geo-kernel
// pattern of examples/api/aneurysm.py (gmsh.model.geo.extrudeBoundaryLayer).
// Run: gmsh wing_domain_bl.geo -nt 8 -log run.log -
// Status: see Documentation/research/gmsh.md (sharp TE is the problem).

If(!Exists(stl_file))  stl_file = "../runs/gmsh-dev/wing_split.stl"; EndIf
If(!Exists(out_dir))   out_dir  = "../runs/gmsh-dev/"; EndIf
If(!Exists(out_base))  out_base = "wing_bl";           EndIf
If(!Exists(nthreads))  nthreads = 8;     EndIf
If(!Exists(lc_wall))   lc_wall  = 0.03;  EndIf
If(!Exists(lc_far))    lc_far   = 2.0;   EndIf
If(!Exists(lc_wake))   lc_wake  = 0.12;  EndIf
If(!Exists(bl_first))  bl_first = 1e-4;  EndIf  // first layer height [m]
If(!Exists(bl_ratio))  bl_ratio = 1.25;  EndIf
If(!Exists(bl_n))      bl_n     = 10;    EndIf  // number of prism layers
If(!Exists(bl_sign))   bl_sign  = 1;     EndIf  // +1: along STL normals (out)

General.NumThreads = nthreads;
Mesh.MeshSizeFromPoints = 0;
Mesh.MeshSizeFromCurvature = 0;
Mesh.MeshSizeExtendFromBoundary = 0;
Mesh.MeshSizeMax = lc_far;
Mesh.Algorithm = 6;
If(!Exists(algo3d)) algo3d = 10; EndIf
Mesh.Algorithm3D = algo3d;
Mesh.Optimize = 1;
Mesh.MshFileVersion = 4.1;
Mesh.SaveAll = 0;

Merge StrCat(stl_file);
CreateTopology;
CreateGeometry;
wing[] = Surface{:};

// Boundary-layer extrusion of all wing surfaces at once (shared lateral
// faces are not returned, so the BL top surfaces form a closed shell).
Geometry.ExtrudeReturnLateralEntities = 0;
n[] = {}; h[] = {}; hs = 0; dh = bl_first;
For i In {1:bl_n}
  hs += dh; n[] += {1}; h[] += {bl_sign * hs}; dh *= bl_ratio;
EndFor
bl[] = Extrude{ Surface{wing[]}; Layers{n[], h[]}; Recombine; };
top[] = {}; blvol[] = {};
For i In {0:#wing[]-1}
  top[] += {bl[2*i]}; blvol[] += {bl[2*i+1]};
EndFor

xmin = -10; xmax = 21; ymin = -12; ymax = 12; zmin = -10; zmax = 10;
p = newp;
Point(p+0) = {xmin, ymin, zmin}; Point(p+1) = {xmax, ymin, zmin};
Point(p+2) = {xmax, ymax, zmin}; Point(p+3) = {xmin, ymax, zmin};
Point(p+4) = {xmin, ymin, zmax}; Point(p+5) = {xmax, ymin, zmax};
Point(p+6) = {xmax, ymax, zmax}; Point(p+7) = {xmin, ymax, zmax};
l = newl;
Line(l+0) = {p+0, p+1}; Line(l+1) = {p+1, p+2}; Line(l+2) = {p+2, p+3};
Line(l+3) = {p+3, p+0}; Line(l+4) = {p+4, p+5}; Line(l+5) = {p+5, p+6};
Line(l+6) = {p+6, p+7}; Line(l+7) = {p+7, p+4}; Line(l+8) = {p+0, p+4};
Line(l+9) = {p+1, p+5}; Line(l+10) = {p+2, p+6}; Line(l+11) = {p+3, p+7};
c = newcl;
Curve Loop(c+0) = {l+0, l+1, l+2, l+3};
Curve Loop(c+1) = {l+4, l+5, l+6, l+7};
Curve Loop(c+2) = {l+0, l+9, -(l+4), -(l+8)};
Curve Loop(c+3) = {l+2, l+11, -(l+6), -(l+10)};
Curve Loop(c+4) = {l+3, l+8, -(l+7), -(l+11)};
Curve Loop(c+5) = {l+1, l+10, -(l+5), -(l+9)};
s = news;
For i In {0:5}
  Plane Surface(s+i) = {c+i};
EndFor
box[] = {s:s+5};
sl = newsl;
Surface Loop(sl) = {box[]};
Surface Loop(sl+1) = {top[]};
v = newv;
Volume(v) = {sl, sl+1};

Physical Surface("wall", 1)     = {wing[]};
Physical Surface("farfield", 2) = {box[]};
Physical Volume("fluid", 3)     = {v, blvol[]};

Field[1] = Distance;  Field[1].SurfacesList = {wing[]}; Field[1].Sampling = 100;
Field[2] = Threshold; Field[2].InField = 1;
Field[2].SizeMin = lc_wall; Field[2].SizeMax = lc_far;
Field[2].DistMin = 0.02;    Field[2].DistMax = 6;
Field[3] = Box; Field[3].VIn = lc_wake; Field[3].VOut = lc_far;
Field[3].XMin = 0.8; Field[3].XMax = 8; Field[3].YMin = -2.3; Field[3].YMax = 2.3;
Field[3].ZMin = -0.6; Field[3].ZMax = 0.6; Field[3].Thickness = 1.5;
Field[4] = Min; Field[4].FieldsList = {2, 3};
Background Field = 4;

Mesh 3;
Save StrCat(out_dir, out_base, ".msh");
Save StrCat(out_dir, out_base, ".su2");
