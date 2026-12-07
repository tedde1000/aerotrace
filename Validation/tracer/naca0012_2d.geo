// AEROTRACE 2D validation recipe: NACA 0012 (closed TE) in a circular far
// field, quad boundary layer (BoundaryLayer field) + TE fan, triangles outside.
// XY plane: X downstream, Y up (= Z of the 3D wind axes); chord along +X,
// LE at (0,0). Angle of attack is applied to the freestream in the solver.
// Run:  gmsh naca0012_2d.geo -nt 4 -log run.log -      (script meshes + saves)
// Override any tunable: -setnumber bl_first 1e-5 -setstring out_dir "/abs/"

// ------------------------------------------------------------ tunables ---
If(!Exists(out_dir))   out_dir  = "../runs/gmsh-dev/"; EndIf
If(!Exists(out_base))  out_base = "naca0012_2d";       EndIf
If(!Exists(do_mesh))   do_mesh  = 1;     EndIf
If(!Exists(chord))     chord    = 1.0;   EndIf  // [m]
If(!Exists(thick))     thick    = 0.12;  EndIf  // NACA 00xx thickness/chord
If(!Exists(npts))      npts     = 200;   EndIf  // spline points per side
If(!Exists(r_far))     r_far    = 100;   EndIf  // far-field radius [chords]
If(!Exists(lc_af))     lc_af    = 0.005; EndIf  // airfoil size [chords]
If(!Exists(lc_edge))   lc_edge  = 0.001; EndIf  // size at LE and TE [chords]
If(!Exists(lc_far))    lc_far   = 10;    EndIf  // far-field size [chords]
If(!Exists(bl_first))  bl_first = 4e-6;  EndIf  // first cell height [chords]
If(!Exists(bl_ratio))  bl_ratio = 1.15;  EndIf  // growth ratio
If(!Exists(bl_thick))  bl_thick = 0.02;  EndIf  // BL region thickness [chords]
If(!Exists(fan_n))     fan_n    = 9;     EndIf  // fan elements at the TE
// P13 (D-030). The defaults reproduce the earlier recipe byte for byte.
If(!Exists(alpha_deg)) alpha_deg = 0;    EndIf  // airfoil rotated nose-up about (0.25 c, 0) [deg]
If(!Exists(profile))   profile  = 0;     EndIf  // 0: closed-TE 00xx (-0.1036 x^4); 1: TMR 2DN00's
                                                // scaled NACA 0012 (sharp TE at x = 1, t/c 11.894 %)
If(!Exists(wall_name)) wall_name = "airfoil"; EndIf  // wall marker (the core's SU2 config says "wall")

// -------------------------------------------------------------- options ---
Mesh.MeshSizeFromPoints = 0;
Mesh.MeshSizeFromCurvature = 0;
Mesh.MeshSizeExtendFromBoundary = 0;
Mesh.Algorithm = 6;                     // Frontal-Delaunay triangles outside
Mesh.BoundaryLayerFanElements = fan_n;
Mesh.MshFileVersion = 4.1;
Mesh.SaveAll = 0;

// ------------------------------------------------------------ geometry ---
// Closed-TE NACA 00xx thickness, cosine spacing; upper TE->LE, lower LE->TE.
// profile 1: TMR 2DN00's scaled NACA 0012 (TMR's revised formula; `thick` is not used).
// alpha_deg != 0: each point is turned clockwise in XY (X downstream, Y up) about
// (0.25 c, 0), i.e. nose up; alpha_deg = 0 keeps the original expression exactly.
c = chord;
ca = Cos(alpha_deg * Pi / 180); sa = Sin(alpha_deg * Pi / 180); xq = 0.25 * c;
up[] = {};
For i In {0:npts}
  xi = 0.5 * (1 + Cos(Pi * i / npts));  // i = 0: TE (x=1), i = npts: LE
  If(profile == 1)
    yt = 0.594689181 * (0.298222773 * Sqrt(xi) - 0.127125232 * xi - 0.357907906 * xi^2
                        + 0.291984971 * xi^3 - 0.105174606 * xi^4);
  Else
    yt = 5 * thick * (0.2969 * Sqrt(xi) - 0.1260 * xi - 0.3516 * xi^2
                      + 0.2843 * xi^3 - 0.1036 * xi^4);
  EndIf
  If(i == 0 || i == npts)
    yt = 0;
  EndIf
  p = newp;
  If(alpha_deg == 0)
    Point(p) = {xi * c, yt * c, 0};
  Else
    Point(p) = {xq + (xi * c - xq) * ca + yt * c * sa, -(xi * c - xq) * sa + yt * c * ca, 0};
  EndIf
  up[] += {p};
EndFor
p_te = up[0];
p_le = up[npts];
lo[] = {p_le};
For i In {npts-1:1:-1}
  xi = 0.5 * (1 + Cos(Pi * i / npts));
  If(profile == 1)
    yt = 0.594689181 * (0.298222773 * Sqrt(xi) - 0.127125232 * xi - 0.357907906 * xi^2
                        + 0.291984971 * xi^3 - 0.105174606 * xi^4);
  Else
    yt = 5 * thick * (0.2969 * Sqrt(xi) - 0.1260 * xi - 0.3516 * xi^2
                      + 0.2843 * xi^3 - 0.1036 * xi^4);
  EndIf
  p = newp;
  If(alpha_deg == 0)
    Point(p) = {xi * c, -yt * c, 0};
  Else
    Point(p) = {xq + (xi * c - xq) * ca - yt * c * sa, -(xi * c - xq) * sa - yt * c * ca, 0};
  EndIf
  lo[] += {p};
EndFor
lo[] += {p_te};
s_up = newc; Spline(s_up) = up[];
s_lo = newc; Spline(s_lo) = lo[];
af_loop = newcl; Curve Loop(af_loop) = {s_up, s_lo};

// Far field: circle of radius r_far chords centred at mid-chord
xc = 0.5 * c; R = r_far * c;
pc = newp; Point(pc) = {xc, 0, 0};
pe = newp; Point(pe)   = {xc + R, 0, 0};
Point(pe+1) = {xc, R, 0};
Point(pe+2) = {xc - R, 0, 0};
Point(pe+3) = {xc, -R, 0};
a = newc;
Circle(a)   = {pe,   pc, pe+1};
Circle(a+1) = {pe+1, pc, pe+2};
Circle(a+2) = {pe+2, pc, pe+3};
Circle(a+3) = {pe+3, pc, pe};
far_loop = newcl; Curve Loop(far_loop) = {a, a+1, a+2, a+3};
Plane Surface(1) = {far_loop, af_loop};

Physical Curve(StrCat(wall_name, ""), 1)  = {s_up, s_lo};
Physical Curve("farfield", 2) = {a, a+1, a+2, a+3};
Physical Surface("fluid", 3)  = {1};

// --------------------------------------------------------- size fields ---
Field[1] = Distance;  Field[1].CurvesList = {s_up, s_lo}; Field[1].Sampling = 2000;
Field[2] = Threshold; Field[2].InField = 1;
Field[2].SizeMin = lc_af * c;  Field[2].SizeMax = lc_far * c;
Field[2].DistMin = 0.02 * c;   Field[2].DistMax = 0.5 * R;
Field[3] = Distance;  Field[3].PointsList = {p_le, p_te};
Field[4] = Threshold; Field[4].InField = 3;
Field[4].SizeMin = lc_edge * c; Field[4].SizeMax = lc_far * c;
Field[4].DistMin = 0.005 * c;   Field[4].DistMax = 0.5 * R;
Field[5] = Min; Field[5].FieldsList = {2, 4};
Background Field = 5;

// Quad boundary layer as a meshing constraint (2D only)
Field[6] = BoundaryLayer;
Field[6].CurvesList = {s_up, s_lo};
Field[6].Size = bl_first * c;           // first cell height
Field[6].Ratio = bl_ratio;
Field[6].Thickness = bl_thick * c;
Field[6].SizeFar = lc_af * c;
Field[6].Quads = 1;
Field[6].FanPointsList = {p_te};        // fan of fan_n elements at the TE
BoundaryLayer Field = 6;

If(do_mesh)
  Mesh 2;
  Save StrCat(out_dir, out_base, ".msh");
  Save StrCat(out_dir, out_base, ".su2");
EndIf
