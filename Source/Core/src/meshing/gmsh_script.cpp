#include "meshing/gmsh_script.hpp"

#include <string>

#include "common/text.hpp"
#include "meshing/mesh_names.hpp"

namespace aero {
namespace {

/// Locale-independent shortest round-trip text; -0 is written as 0.
std::string num(double value) { return format_number(value == 0.0 ? 0.0 : value); }

std::string quoted(const char* text) { return std::string("\"") + text + "\""; }

std::string range(double low, double high) { return num(low) + " .. " + num(high); }

} // namespace

std::string gmsh_script(const MeshPlan& plan) {
    std::string out;
    const auto line = [&out](const std::string& text) {
        out += text;
        out += '\n';
    };
    const std::string far = num(plan.farSize);
    const Vec3 lo = plan.boxMin;
    const Vec3 hi = plan.boxMax;

    line("// AEROTRACE: air domain around the body, for Gmsh 4.15. Written by AeroCore for every");
    line("// mesh; edits are lost. Recipe: Validation/tracer/wing_domain.geo (tested), with every");
    line("// number computed from the case. Metres, wind axes (x downstream, z up).");
    line("");
    line("General.AbortOnError = 3;            // the first error ends the run with a non-zero exit code");
    line("General.NumThreads = " + std::to_string(plan.threads) + ";");
    line("Geometry.Tolerance = 1e-9;");
    line("Mesh.MeshSizeFromPoints = 0;         // sizes come from the fields only");
    line("Mesh.MeshSizeFromCurvature = 0;");
    line("Mesh.MeshSizeExtendFromBoundary = 0;");
    line("Mesh.MeshSizeMax = " + far + ";");
    line("Mesh.Algorithm = 6;                  // 2D: Frontal-Delaunay");
    line("Mesh.Algorithm3D = 10;               // 3D: HXT (parallel Delaunay)");
    line(std::string("Mesh.Optimize = ") + (plan.optimize ? "1" : "0") + ";");
    line("Mesh.OptimizeThreshold = 0.3;");
    line("Mesh.MshFileVersion = 4.1;");
    line("Mesh.Binary = 0;");
    line("Mesh.SaveAll = 0;                    // only the physical groups are written");
    line("");
    line("// Body surface.");
    if (plan.remeshSurface) {
        line("// ASCII STL with one solid per feature patch: the patch borders become curves, so");
        line("// sharp edges stay sharp, and every patch is remeshed at the wall size.");
        line("Merge " + quoted(mesh_files::kSurface) + ";");
        line("CreateTopology;");
        line("CreateGeometry;");
    } else {
        line("// The exported triangles are kept as the wall mesh (no reparametrisation).");
        line("// Not yet validated: one manual Gmsh run (tracer wing) meshed, but the cells next");
        line("// to the wall inherit the shape of the exported triangles (1.7 % below quality 0.1).");
        line("Merge " + quoted(mesh_files::kSurface) + ";");
    }
    line("body[] = Surface{:};");
    line("");
    line("// Far-field box: x " + range(lo.x, hi.x) + ", y " + range(lo.y, hi.y) + ", z " + range(lo.z, hi.z) + ".");
    line("p = newp;");
    const Vec3 corners[8] = {{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {hi.x, hi.y, lo.z}, {lo.x, hi.y, lo.z},
                             {lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {hi.x, hi.y, hi.z}, {lo.x, hi.y, hi.z}};
    for (int i = 0; i < 8; ++i) {
        const Vec3& c = corners[i];
        line("Point(p+" + std::to_string(i) + ") = {" + num(c.x) + ", " + num(c.y) + ", " + num(c.z) + ", " + far +
             "};");
    }
    line("l = newl;");
    line("Line(l+0) = {p+0, p+1}; Line(l+1) = {p+1, p+2}; Line(l+2) = {p+2, p+3};");
    line("Line(l+3) = {p+3, p+0}; Line(l+4) = {p+4, p+5}; Line(l+5) = {p+5, p+6};");
    line("Line(l+6) = {p+6, p+7}; Line(l+7) = {p+7, p+4}; Line(l+8) = {p+0, p+4};");
    line("Line(l+9) = {p+1, p+5}; Line(l+10) = {p+2, p+6}; Line(l+11) = {p+3, p+7};");
    line("c = newcl;");
    line("Curve Loop(c+0) = {l+0, l+1, l+2, l+3};         // z = zmin");
    line("Curve Loop(c+1) = {l+4, l+5, l+6, l+7};         // z = zmax");
    line("Curve Loop(c+2) = {l+0, l+9, -(l+4), -(l+8)};   // y = ymin");
    line("Curve Loop(c+3) = {l+2, l+11, -(l+6), -(l+10)}; // y = ymax");
    line("Curve Loop(c+4) = {l+3, l+8, -(l+7), -(l+11)};  // x = xmin (inlet side)");
    line("Curve Loop(c+5) = {l+1, l+10, -(l+5), -(l+9)};  // x = xmax (outlet side)");
    line("s = news;");
    line("For i In {0:5}");
    line("  Plane Surface(s+i) = {c+i};");
    line("EndFor");
    line("box[] = {s:s+5};");
    line("sl = newsl;");
    line("Surface Loop(sl) = {box[]};");
    line("Surface Loop(sl+1) = {body[]};");
    line("Volume(1) = {sl, sl+1};              // the fluid: the box minus the body");
    line("Physical Surface(" + quoted(mesh_groups::kWall) + ", 1) = {body[]};");
    line("Physical Surface(" + quoted(mesh_groups::kFarfield) + ", 2) = {box[]};");
    line("Physical Volume(" + quoted(mesh_groups::kFluid) + ", 3) = {1};");
    line("");
    line("// Sizes: the wall size up to DistMin from the body, growing linearly to the far-field");
    line("// size at DistMax.");
    line("Field[1] = Distance;");
    line("Field[1].SurfacesList = {body[]};");
    line("Field[1].Sampling = 100;");
    line("Field[2] = Threshold;");
    line("Field[2].InField = 1;");
    line("Field[2].SizeMin = " + num(plan.wallSize) + ";");
    line("Field[2].SizeMax = " + far + ";");
    line("Field[2].DistMin = " + num(plan.distMin) + ";");
    line("Field[2].DistMax = " + num(plan.distMax) + ";");
    line("Field[2].Sigmoid = 0;");
    if (plan.wake.enabled) {
        const WakeBox& w = plan.wake;
        line("// Wake refinement behind the body.");
        line("Field[3] = Box;");
        line("Field[3].VIn = " + num(w.size) + ";");
        line("Field[3].VOut = " + far + ";");
        line("Field[3].XMin = " + num(w.min.x) + "; Field[3].XMax = " + num(w.max.x) + ";");
        line("Field[3].YMin = " + num(w.min.y) + "; Field[3].YMax = " + num(w.max.y) + ";");
        line("Field[3].ZMin = " + num(w.min.z) + "; Field[3].ZMax = " + num(w.max.z) + ";");
        line("Field[3].Thickness = " + num(w.thickness) + ";");
        line("Field[4] = Min;");
        line("Field[4].FieldsList = {2, 3};");
        line("Background Field = 4;");
    } else {
        line("// No wake refinement (case.mesh.wake.enabled is false).");
        line("Background Field = 2;");
    }
    line("");
    line("Mesh 3;");
    line("Save " + quoted(mesh_files::kMesh) + ";");
    return out;
}

} // namespace aero
