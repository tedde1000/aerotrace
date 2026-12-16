/*
 * AeroCore — the computational core of AEROTRACE.
 *
 * Plain C interface. This header is the contract between the core and its hosts
 * (the macOS application, the `aerotrace` command-line tool, a future Windows
 * application). Nothing behind it is visible: no C++ types, no VTK types, no
 * exceptions.
 *
 * Rules
 *   - Every function that can fail returns an aero_status. On failure,
 *     aero_last_error() describes what went wrong (thread-local).
 *   - Structured data crosses the boundary as UTF-8 JSON. Strings returned through
 *     a `char** out_*` parameter are owned by the caller and must be released with
 *     aero_string_free(). Keys are camelCase.
 *   - Bulk data is exposed as pointers into memory owned by a handle. The pointers
 *     stay valid until that handle is released.
 *   - Handles are not thread-safe: use one handle from one thread at a time.
 *     Different handles may be used concurrently.
 *   - SI units. Wind axes: X downstream, Y spanwise (starboard), Z up; right-handed.
 *     Angle of attack rotates the freestream in the X-Z plane, sideslip in X-Y.
 *   - Paths are UTF-8 and may contain spaces.
 *
 * The case description (`case_json`) is documented in
 * Documentation/ARCHITECTURE.md and by aero_case_default_json().
 */
#ifndef AEROCORE_H
#define AEROCORE_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#  if defined(AEROCORE_BUILD)
#    define AERO_API __declspec(dllexport)
#  else
#    define AERO_API __declspec(dllimport)
#  endif
#else
#  define AERO_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ status */

typedef enum aero_status {
    AERO_OK = 0,
    AERO_ERR_INVALID_ARGUMENT = 1, /* null pointer, bad index, bad option value            */
    AERO_ERR_INVALID_JSON = 2,     /* text is not valid JSON                               */
    AERO_ERR_INVALID_CASE = 3,     /* JSON is valid but is not a valid case / options      */
    AERO_ERR_IO = 4,               /* file missing, unreadable, unwritable                 */
    AERO_ERR_FORMAT = 5,           /* file content is malformed or of an unsupported kind  */
    AERO_ERR_UNSUPPORTED = 6,      /* a valid request the core cannot fulfil yet           */
    AERO_ERR_GEOMETRY = 7,         /* geometry cannot be used for the requested operation  */
    AERO_ERR_NOT_FOUND = 8,        /* named field / marker / item does not exist           */
    AERO_ERR_OUT_OF_MEMORY = 9,
    AERO_ERR_INTERNAL = 99
} aero_status;

/* ----------------------------------------------------------------- library */

/* Semantic version of the core, e.g. "0.1.0". Static storage. */
AERO_API const char* aero_version(void);

/* {"version","compiler","vtk","modules":[...]}: what this build contains. */
AERO_API aero_status aero_build_info_json(char** out_json);

/* What the core actually supports: geometry formats, physics models, time modes,
 * domain kinds, mesh presets with their numeric values. Hosts build their option
 * lists from this so that unsupported options are never shown. */
AERO_API aero_status aero_capabilities_json(char** out_json);

/* Message for the most recent failure on the calling thread. Never NULL. */
AERO_API const char* aero_last_error(void);

/* Releases a string returned by the core. NULL is allowed. */
AERO_API void aero_string_free(char* string);

/* ------------------------------------------------------------ render meshes */

typedef enum aero_primitive {
    AERO_PRIMITIVE_TRIANGLES = 0, /* 3 indices per element */
    AERO_PRIMITIVE_LINES = 1      /* 2 indices per element */
} aero_primitive;

/* Geometry ready for a renderer. All pointers belong to the render mesh. */
typedef struct aero_mesh_view {
    const float*    positions;    /* 3 * vertex_count: x, y, z                          */
    const float*    normals;      /* 3 * vertex_count unit normals; NULL for line meshes */
    uint64_t        vertex_count;
    const uint32_t* indices;
    uint64_t        index_count;
    aero_primitive  primitive;
    double          bounds[6];    /* xmin, xmax, ymin, ymax, zmin, zmax                 */
} aero_mesh_view;

/* One named scalar per vertex. Vector quantities are exposed as separate scalar
 * fields (magnitude and components). */
typedef struct aero_field_view {
    const char*  name;            /* stable identifier, e.g. "pressure"                 */
    const float* values;
    uint64_t     count;           /* equals the mesh's vertex_count                     */
    double       minimum;         /* over finite values                                 */
    double       maximum;
} aero_field_view;

typedef struct aero_render_mesh aero_render_mesh;

AERO_API void        aero_render_mesh_release(aero_render_mesh* mesh);
AERO_API aero_status aero_render_mesh_get_view(const aero_render_mesh* mesh, aero_mesh_view* out_view);
AERO_API int32_t     aero_render_mesh_field_count(const aero_render_mesh* mesh);
AERO_API aero_status aero_render_mesh_get_field(const aero_render_mesh* mesh, int32_t index,
                                                aero_field_view* out_field);
AERO_API aero_status aero_render_mesh_find_field(const aero_render_mesh* mesh, const char* name,
                                                 aero_field_view* out_field);

/* Nearest intersection of a ray with a triangle mesh. *out_hit is 1 or 0.
 * On a hit: distance along the (normalised) direction, the three vertex indices
 * of the triangle and the barycentric weights of the hit point, so the host can
 * report either the nearest nodal value or the interpolated one. */
AERO_API aero_status aero_render_mesh_raycast(const aero_render_mesh* mesh,
                                              const double origin[3], const double direction[3],
                                              int32_t* out_hit, double* out_distance,
                                              uint32_t out_vertices[3], double out_weights[3]);

/* -------------------------------------------------------------------- case */

/* A complete case with default values; the reference for the schema. */
AERO_API aero_status aero_case_default_json(char** out_json);

/* Fills in defaults, applies mesh presets and returns the fully explicit case.
 * Fails with AERO_ERR_INVALID_CASE on wrong types or unknown enum values. */
AERO_API aero_status aero_case_normalize_json(const char* case_json, char** out_json);

/* {"ok":bool,"errors":n,"warnings":n,"issues":[{"severity","code","path","message"}]}.
 * "ok" is false when at least one issue has severity "error". */
AERO_API aero_status aero_case_validate_json(const char* case_json, char** out_json);

/* Quantities that follow from the case: resolved fluid state, freestream velocity
 * vector, drag/lift/side directions, Mach, Reynolds, dynamic pressure. */
AERO_API aero_status aero_case_derived_json(const char* case_json, char** out_json);

/* Column-major 4x4 matrix taking file coordinates to wind axes in metres:
 * unit scale and model scale, axis mapping (forward/up), extra rotation,
 * translation. The host uses the same matrix to preview the model.
 * The rotation is the model's attitude to the wind and is computed as a flow angle
 * (D-032): the core meshes the model without it (the model frame) and turns the free
 * stream instead, so a rotation computes like alpha and beta. */
AERO_API aero_status aero_case_placement_matrix(const char* case_json, double out_matrix[16]);

/* Column-major 4x4 matrix W taking the mesh frame to wind axes: the rotation about the
 * translation (D-032). Hosts draw a kept mesh's previews (aero_volume_mesh_*, which
 * stay in the mesh frame) with it, as they draw the surface with
 * aero_case_placement_matrix. The identity without a rotation, and when mesh_dir's
 * mesh-inputs.json lacks "meshFrame" and its case had a rotation: such a mesh, made
 * before D-032, holds the body as placed. With mesh_dir NULL or without a readable
 * mesh-inputs.json it is the case's W, as aero_solver_prepare treats such a mesh. */
AERO_API aero_status aero_case_mesh_to_wind_matrix(const char* case_json, const char* mesh_dir,
                                                   double out_matrix[16]);

/* International Standard Atmosphere (1976) at a geometric altitude in metres with
 * an optional temperature offset in kelvin. Returns temperature, pressure,
 * density, dynamicViscosity (Sutherland), kinematicViscosity, speedOfSound. */
AERO_API aero_status aero_atmosphere_json(double altitude_m, double temperature_offset_k,
                                          char** out_json);

/* ---------------------------------------------------------------- geometry */

typedef struct aero_geometry aero_geometry;

/* Reads STL (ASCII/binary), OBJ, PLY, glTF or GLB, triangulates and welds
 * coincident vertices. options_json may be NULL; keys: "weldTolerance" (absolute,
 * file units; 0 = automatic). The geometry keeps file coordinates and file units. */
AERO_API aero_status aero_geometry_load(const char* path, const char* options_json,
                                        aero_geometry** out_geometry);
AERO_API void        aero_geometry_release(aero_geometry* geometry);

/* {"format","path","vertices","triangles","bounds":{"min":[],"max":[]},"size":[],
 *  "surfaceArea","components","weld":{"tolerance","mergedWithinTolerance"}} in file
 * units. Area and components count the non-degenerate, de-duplicated triangles;
 * "weld" gives the tolerance applied and how many distinct positions were moved
 * onto another vertex within it (identical positions always merge);
 * "readerWarnings" lists the file reader's warnings (also info issues
 * "reader_warning" in the validation report). */
AERO_API aero_status aero_geometry_info_json(const aero_geometry* geometry, char** out_json);

/* Validation report:
 * {"watertight":bool,"meshable":bool,"orientation":"outward|inward|inconsistent|open",
 *  "openEdges","nonManifoldEdges","inconsistentEdges","degenerateTriangles",
 *  "duplicateTriangles","components","enclosedVolume","surfaceArea",
 *  "selfIntersections":null,"issues":[{"severity","code","path","message"}]}.
 * "meshable" is the core's verdict on whether a volume mesh can be attempted.
 * Self-intersections are not detected (always null; an info issue says so). */
AERO_API aero_status aero_geometry_validate_json(const aero_geometry* geometry, char** out_json);

/* The surface as triangles with smooth-where-appropriate normals, in file
 * coordinates (apply aero_case_placement_matrix to place it). */
AERO_API aero_status aero_geometry_render_mesh(const aero_geometry* geometry,
                                               aero_render_mesh** out_mesh);

/* Line segments marking defects, in file coordinates. Field "defectKind":
 * 1 = open edge, 2 = non-manifold edge, 3 = inconsistently oriented edge. */
AERO_API aero_status aero_geometry_defect_edges(const aero_geometry* geometry,
                                                aero_render_mesh** out_mesh);

/* Bounds of the geometry after placement (wind axes, metres). */
AERO_API aero_status aero_geometry_placed_bounds(const aero_geometry* geometry,
                                                 const char* case_json, double out_bounds[6]);

/* Writes the placed surface (wind axes, metres, the rotation applied as in
 * aero_case_placement_matrix) as STL. A mesh made from it holds the body as placed, so
 * it fits only a case at zero rotation: AeroTrace meshes in the model frame
 * (aero_meshing_prepare, D-032), and aero_solver_prepare takes a mesh without
 * mesh-inputs.json as the model frame. Degenerate
 * and duplicate triangles removed, orientation made outward. When the case asks
 * for surface re-meshing (mesh.remeshSurface) it is an ASCII STL with one solid per
 * patch ("patch_1" the largest), patches being bounded by edges sharper than 40
 * degrees so that the mesher keeps them; otherwise an ASCII STL with the single
 * solid "surface". Coordinates are written at full precision in both cases.
 * Fails with AERO_ERR_GEOMETRY if the surface is not closed and consistent. */
AERO_API aero_status aero_geometry_export_stl(const aero_geometry* geometry, const char* case_json,
                                              const char* path);

/* ------------------------------------------------------------------ domain */

/* {"body":{"min","max","size","largestExtent"},"box":{"min","max","size"},
 *  "reference":{"length","area","areaKind","momentOrigin","momentOriginModel"},
 *  "frontalArea","planformArea","blockage"[,"meshToWind"]}.
 * Body, box and areas are in the model frame, the placement without its rotation
 * (D-032; wind axes at zero rotation): the frame the body is meshed in. "momentOrigin"
 * is in wind axes (the value hosts copy), "momentOriginModel" the same point in the
 * model frame. "meshToWind" ({"rotationDeg","about","matrix"}, W column-major) is
 * present only with a rotation.
 * The box extends the body's bounds by case.domain's distances times largestExtent.
 * "reference" holds the values in effect: when case.reference.mode is "auto" the
 * ones the core derives (x extent, planform or frontal area, moment origin at a
 * quarter of the x extent), which hosts copy into the case before preparing the
 * solver (aero_solver_prepare refuses a case that does not hold them, D-025); when
 * "manual" the case's own. Mesh sizes are relative to its length.
 * blockage = frontalArea / (box y size * box z size). */
AERO_API aero_status aero_domain_json(const aero_geometry* geometry, const char* case_json,
                                      char** out_json);

/* The domain box edges as line segments in wind axes: with a rotation the model-frame
 * box mapped by W, drawn tilted around the tilted body (D-032). */
AERO_API aero_status aero_domain_render_mesh(const aero_geometry* geometry, const char* case_json,
                                             aero_render_mesh** out_mesh);

/* ----------------------------------------------------------------- meshing */

/* A job spec tells the host how to run an external engine:
 * {"tool":"gmsh","executable":"/abs/path","arguments":[...],
 *  "workingDirectory":"/abs/dir","environment":{"NAME":"value"},
 *  "log":"gmsh.log","outputs":{"mesh":"mesh.su2", ...}}
 * Relative names are relative to workingDirectory. The host starts the process,
 * captures stdout+stderr into "log" and reports the exit code.
 *
 * tools_json: {"gmsh":"/abs/path/gmsh","su2":"/abs/path/SU2_CFD","threads":8}. */

/* Predicted cost before meshing: {"surfaceTriangles","cells","nodes","memoryMB",
 * "meshSeconds","solveSecondsPerIteration","confidence":"rough"}. Rules of thumb
 * measured on one wing with the tested recipe's box and wake: the estimate follows
 * the surface size, far-field size and wetted area, not the wake settings or the
 * domain distances (Documentation/reports/core-meshing.md). */
AERO_API aero_status aero_meshing_estimate_json(const aero_geometry* geometry,
                                                const char* case_json, char** out_json);

/* Writes surface.stl, domain.geo and mesh-inputs.json ({"meshFrame":"model","case",
 * "surface","domain","plan","previousOutputsRemoved"}) into work_dir (created if needed),
 * the body placed in the model frame (without its rotation, D-032), and returns
 * the job spec that produces mesh.su2 there. The job's "log" (the host's capture of
 * stdout and stderr) is gmsh-output.log; Gmsh writes its own gmsh.log, which
 * aero_meshing_report_json reads. The mesh.su2, gmsh.log and gmsh-output.log of an
 * earlier run are removed first; if work_dir has such files but no
 * mesh-inputs.json, it fails with AERO_ERR_IO before changing anything. Fails
 * with AERO_ERR_INVALID_CASE (first validation error) and, before writing
 * anything, with AERO_ERR_INVALID_ARGUMENT when no Gmsh command is configured.
 * The script sets General.AbortOnError = 3, so a Gmsh error ends the run; hosts
 * still treat "error" events from aero_meshing_parse_output as failure. */
AERO_API aero_status aero_meshing_prepare(const aero_geometry* geometry, const char* case_json,
                                          const char* work_dir, const char* tools_json,
                                          char** out_job_json);

/* Interprets mesher output (the log so far, or a chunk of whole lines):
 * {"events":[{"kind":"progress|info|warning|error","message","fraction"}]}.
 * Progress: "Meshing 1D/2D/3D..." 0.1/0.3/0.6, "Done meshing 1D/2D/3D" 0.3/0.6/0.9;
 * "fraction" is null for the other kinds. "Error" lines and a surface with open or
 * non-manifold edges are errors; "Warning" lines warnings; other lines are dropped. */
AERO_API aero_status aero_meshing_parse_output(const char* text, char** out_json);

/* After the mesher finished: reads work_dir/mesh.su2 (and, when present,
 * mesh-inputs.json and gmsh.log there) and reports
 * {"ok":bool,"dimension","nodes","cells","cellTypes":{"tetrahedron":n,...},
 *  "markers":[{"name","faces"}],"quality":{"measure","minimum","mean","maximum",
 *  "percentile1","histogram":{"edges":[21],"counts":[20]},"poorCells","poorThreshold",
 *  "invertedCells"},
 *  "boundary":{"faces","unmarkedFaces","markerFacesNotOnBoundary","duplicateMarkerFaces",
 *              "nonManifoldFaces"},
 *  "wall":{"enclosedVolume","expectedVolume","relativeDifference"},
 *  "verdict":"good|acceptable|poor|unusable",
 *  "issues":[{"severity","code","path","message"}]}.
 * "ok" is false only for "unusable". AERO_ERR_IO when there is no mesh.su2,
 * AERO_ERR_FORMAT when it is malformed. */
AERO_API aero_status aero_meshing_report_json(const char* work_dir, char** out_json);

typedef struct aero_volume_mesh aero_volume_mesh;

/* The volume mesh calls work in the mesh frame (D-032): hosts draw their output with
 * aero_case_mesh_to_wind_matrix.
 * Opens an SU2-format mesh, the file the solver will read. AERO_ERR_IO when it
 * cannot be read, AERO_ERR_FORMAT (naming the line) when it is malformed. */
AERO_API aero_status aero_volume_mesh_open(const char* su2_mesh_path, aero_volume_mesh** out_mesh);
AERO_API void        aero_volume_mesh_release(aero_volume_mesh* mesh);

/* Boundary faces of one marker (NULL = all markers) as triangles, or as line
 * segments for a 2D mesh. AERO_ERR_NOT_FOUND for an unknown marker. */
AERO_API aero_status aero_volume_mesh_boundary(const aero_volume_mesh* mesh, const char* marker,
                                               aero_render_mesh** out_mesh);

/* The cells crossed by a plane, shown whole ("crinkle cut"), as triangles with the
 * per-vertex field "quality": vertices are not shared between cells, so each cell
 * shows its own value. 3D meshes only (AERO_ERR_UNSUPPORTED); a zero or non-finite
 * normal or a non-finite origin is AERO_ERR_INVALID_ARGUMENT. */
AERO_API aero_status aero_volume_mesh_slice(const aero_volume_mesh* mesh, const double origin[3],
                                            const double normal[3], aero_render_mesh** out_mesh);

/* ------------------------------------------------------------------ solver */

/* Writes the solver configuration and a snapshot of the case into run_dir
 * (created if needed) and returns the job spec. mesh_path is the SU2 mesh.
 * D-032: with a rotation SU2 gets the free stream turned into the mesh frame, its
 * angles and the moment origin there (in "auto" mode the record's model-frame value),
 * and run-inputs.json gets "meshToWind" ({"rotationDeg","about","matrix"}); without
 * one nothing changes. Whenever mesh-inputs.json can be read beside the mesh, a record
 * without "meshFrame":"model" whose case had a rotation is refused
 * (AERO_ERR_INVALID_CASE: mesh again); in "manual" mode a missing or unreadable record
 * counts as none. A mesh without a record (a foreign file) is the caller's
 * responsibility: it is taken as the model frame.
 * When case.reference.mode is "auto", the case's reference length, area and moment
 * origin must equal what aero_meshing_prepare recorded in mesh-inputs.json beside the
 * mesh (aero_domain_json's "reference"; the area by the case's current areaKind),
 * within 1e-9 x max(|a|, |b|, length): otherwise, and for a mesh without that file or
 * made in manual mode, AERO_ERR_INVALID_CASE; a malformed file is AERO_ERR_FORMAT.
 * Nothing is written then. "manual" values are not checked (D-025). */
AERO_API aero_status aero_solver_prepare(const char* case_json, const char* mesh_path,
                                         const char* run_dir, const char* tools_json,
                                         char** out_job_json);

/* Convergence history from row `from_row` on (0 = everything), for live plots:
 * {"rows":total,"from":from_row,"columns":["iteration","rmsPressure",...],
 *  "series":{"iteration":[...],"rmsPressure":[...],"cl":[...],"cd":[...], ...}}.
 * Safe to call while the solver is running. Coefficients are on the case's wind axes
 * (D-032): SU2's pass through bit for bit when run-inputs.json has no "meshToWind" and
 * the run's alpha or beta (case.snapshot.json) is exactly 0; otherwise cfx-cfz and
 * cmx-cmz are turned by R and cl, cd, csf and liftToDrag projected from them. Residuals
 * stay in the mesh frame. */
AERO_API aero_status aero_solver_history_json(const char* run_dir, int64_t from_row,
                                              char** out_json);

/* {"state":"notStarted|running|converged|diverged|maxIterations|failed",
 *  "iterations","residualDrop","coefficients":{"cl","cd","cmy",...},
 *  "message"}: the core's verdict on a run from its history. Results from runs
 * that are not "converged" must be labelled as such by hosts. The iteration limit is
 * the run's (case.snapshot.json, else case_json's); the convergence targets are
 * case_json's, so a run can be judged again by other targets (D-037). Coefficients on
 * the case's wind axes, as aero_solver_history_json (the run's snapshot, else
 * case_json, gives the angles). */
AERO_API aero_status aero_solver_status_json(const char* case_json, const char* run_dir,
                                             char** out_json);

/* Forces and coefficients with pressure and friction contributions and the
 * reference values used, on the case's wind axes by the rule of
 * aero_solver_history_json (each part turned; liftToDrag the ratio of the new CL and
 * CD; a note says so whenever the core recomputes):
 * {"coefficients":{"cl":{"total","pressure","friction","momentum"},"cd":{...},
 *  "csf":{...},"cmx":{...},"cmy":{...},"cmz":{...},"cfx":{...},"cfy":{...},"cfz":{...}},
 *  "forces":{"lift","drag","side"},"liftToDrag",
 *  "reference":{"area","length","momentOrigin","dynamicPressure"},
 *  "source":"solver|history","notes":[...]}.
 * 3D runs only: a finished two-dimensional run, whose forces_breakdown.dat has no CSF,
 * CMx, CMy and CFz totals, is AERO_ERR_UNSUPPORTED (an incomplete file AERO_ERR_FORMAT). */
AERO_API aero_status aero_solver_forces_json(const char* case_json, const char* run_dir,
                                             char** out_json);

/* ----------------------------------------------------------------- results */

typedef struct aero_results aero_results;

/* Opens the volume and surface solution files of a run. With a "meshToWind" record in
 * run-inputs.json (D-032) every point is mapped by W and Velocity, Vorticity,
 * Skin_Friction_Coefficient and Normal are turned by R, so every result is in wind
 * axes; any other point array with more than one component is AERO_ERR_UNSUPPORTED. */
AERO_API aero_status aero_results_open(const char* run_dir, aero_results** out_results);
AERO_API void        aero_results_release(aero_results* results);

/* {"points","cells","bounds":{"min","max"},
 *  "fields":[{"id","label","unit","kind":"scalar|vectorComponent|magnitude",
 *             "group":"pressure|velocity|vorticity|turbulence|surface|mesh|solver",
 *             "range":[min,max],"onVolume":bool,"onSurface":bool,
 *             "source":"solver|derived","definition":"..."}]}.
 * "source" and "definition" say whether a field was written by the solver or
 * computed by the core, and how. */
AERO_API aero_status aero_results_info_json(const aero_results* results, char** out_json);

/* The body surface with every surface field. */
AERO_API aero_status aero_results_surface(aero_results* results, aero_render_mesh** out_mesh);

/* A planar cut through the volume with every volume field interpolated onto it. */
AERO_API aero_status aero_results_slice(aero_results* results, const double origin[3],
                                        const double normal[3], aero_render_mesh** out_mesh);

/* Streamlines of the computed velocity field as line segments with the volume
 * fields sampled along them, plus "integrationTime" (s, negative backward) and
 * "seedIndex" (the seed's index in the order given). A line ends at its last
 * point inside the volume, up to half a cell length short of the boundary.
 * options_json may be null: 40 seeds on a line a quarter body length upstream
 * of the wall. AERO_ERR_INVALID_ARGUMENT when no seed lies in the volume;
 * AERO_ERR_UNSUPPORTED above 20 million line vertices. options_json:
 * {"seed":{"type":"line","from":[x,y,z],"to":[x,y,z],"count":40}
 *       | {"type":"grid","origin":[..],"u":[..],"v":[..],"countU":8,"countV":8}
 *       | {"type":"points","points":[[x,y,z],...]},
 *  "direction":"both|forward|backward","maxLength":metres (0 = automatic)}. */
AERO_API aero_status aero_results_streamlines(aero_results* results, const char* options_json,
                                              aero_render_mesh** out_mesh);

/* Surface where a volume field equals a value (e.g. Q-criterion structures). */
AERO_API aero_status aero_results_isosurface(aero_results* results, const char* field_id,
                                             double value, aero_render_mesh** out_mesh);

/* Values of every volume field at a point:
 * {"inside":bool,"values":{"pressure":1.2,...},"interpolated":true,
 *  "nearestNode":{"distance","values":{...}}}.
 * "values" are interpolated inside the containing cell; "nearestNode" holds the
 * solver's own nodal values at the closest mesh node. */
AERO_API aero_status aero_results_probe_json(aero_results* results, const double point[3],
                                             char** out_json);

/* Independent integration of surface pressure (and wall shear, when present) over
 * the body: same layout as aero_solver_forces_json with "source":"integration",
 * plus "surface":{"triangles","area","enclosedVolume","components",
 * "componentsReversed","orientationReversed"}.
 * Used to cross-check the solver's coefficients. */
AERO_API aero_status aero_results_integrate_forces_json(aero_results* results,
                                                        const char* case_json, char** out_json);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* AEROCORE_H */
