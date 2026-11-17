# M4 — Geometry in the app: specification and report

_Session 13, 2026-11-17. Slice 1 (import, check, placement) without the 3D view. Specification first (sections 1-11),
reviewed by the advisor before coding; the report follows in section 12 as the work lands. M3's shell is
`app-shell.md`; its rules hold unless this document changes them._

## 1. Scope

In (slice 1): File ▸ Import Geometry…; copying the picked file into the open project; the core's check of every model
in the project, shown as the core reports it; which model a case uses, with its units, model scale and forward and up
axes; the placed size the core computes for each case; removing a model no case uses; an import check in the
self-test.

Out: the Metal view (slice 2, next session: render mesh, defect edges, camera, picking); editing rotation and
translation (they need the view to be judged; the case's values are kept and shown); removing a model (advisor: the
Trash of a T7 file is `/Volumes/Samsung T7 SSD/.Trashes`, outside the app's DeepGuard rule, and `trashItem` has never
run in the staged app; M3's case removal has the same exposure, section 11); domain, mesh and solver (M5).
No menu item or button appears for something that does not work yet.

Build order (advisor): (a) the bridge's `checkGeometry` and a self-test check loading an STL cube through the real
core; (b) single-file import, listing, check, the Geometry view and the menu item; (c) case placement and placed
size; (d) glTF external buffers. A commit after each step; usage checked between steps.

## 2. What the core offers (facts this slice relies on)

- `aero_capabilities_json`, `geometryFormats`: `stl`, `obj`, `ply`, `gltf`, `glb`. The import panel offers exactly the
  extensions listed there (case-insensitive), so PLY and GLB are offered too.
- `aero_geometry_load(path, NULL)`: reads the file, triangulates, welds with an automatic tolerance. The geometry keeps
  file coordinates and **file units**: STL, OBJ and PLY carry no unit, so the core does not know it; the case states
  it (`geometry.unitScale`). OBJ is read by `vtkOBJReader` (no `.mtl` needed); glTF by `vtkGLTFReader`, which needs
  the file's external buffers but never reads its images (D-016, `core-geometry.md`).
- `aero_geometry_info_json`: `format`, `path`, `vertices`, `triangles`, `bounds{min,max}`, `size`, `surfaceArea`,
  `components`, `weld{tolerance, mergedWithinTolerance}`, `readerWarnings`; lengths in file units.
- `aero_geometry_validate_json`: `watertight`, `meshable`, `orientation` (`outward|inward|inconsistent|open`),
  `openEdges`, `nonManifoldEdges`, `inconsistentEdges`, `degenerateTriangles`, `duplicateTriangles`, `components`,
  `enclosedVolume` (signed; negative when inward), `surfaceArea`, `selfIntersections` (always `null`), `issues`
  (`severity`, `code`, `path`, `message`). Codes: errors `no_valid_triangles`, `open_edges`, `non_manifold_edges`,
  `inconsistent_orientation`; warnings `degenerate_triangles`, `duplicate_triangles`, `inward_orientation`; infos
  `multiple_components`, `reader_warning` (the reader's warnings, at most ten listed), `self_intersections_not_checked`.
  `meshable` = watertight and consistently oriented: the core's verdict on whether a volume mesh may be attempted.
- The case's `geometry` section: `file` (path relative to the project; `""` = none), `unitScale` (metres per file
  unit, > 0), `scale` (model scale, > 0), `forward` and `up` (`+x|-x|+y|-y|+z|-z`; two different, perpendicular axes;
  the model axis `forward` goes to wind −X, `up` to wind +Z), `rotationDeg`, `translation`. `aero_case_validate_json`
  checks them (codes `unit_scale`, `model_scale`, `axis`, `axis_conflict`, all at paths `case.geometry.*`).
- `aero_geometry_placed_bounds(geometry, case)`: the bounds after placement in wind axes, metres (X downstream,
  Y starboard, Z up), computed from every vertex (exact also with rotation).

## 3. Import

1. **File ▸ Import Geometry…** (⇧⌘I), enabled while a project is open; the Geometry section has the same button.
   One file per import. The open panel allows the extensions of section 2.
2. **Preflight.** The project folder must be usable with room for the copy (`StorageMonitor.preflight`, required
   bytes = the files to copy + 1 MB); otherwise refused with the monitor's reason.
3. **Plan** (`GeometryImporter.plan(source:)`, package, no core):
   - the extension must be one of the core's formats; a name starting with `.` is refused;
   - `.gltf`: the file is read as JSON; its external buffers are the `buffers[i].uri` values that are present and do
     not start with `data:`. Each is percent-decoded and must be a relative path without a scheme, without a leading
     `/` and without `..` components, naming an existing regular file relative to the `.gltf`. Otherwise the import
     is refused, naming the buffer. Images are not copied (the core never reads them). A `.gltf` that is not JSON, or
     has no external buffer, is imported as a single file (the core's check then reports what it finds);
   - a single file goes to `geometry/<name>`; a `.gltf` with external buffers to its own folder
     `geometry/<stem>/`, holding the `.gltf` and each buffer at its relative path;
   - the destination never overwrites: when the name is taken, ` 2`, ` 3`, … is added before the extension (file) or
     to the folder name.
4. **Copy.** Everything is copied into a hidden staging folder `geometry/.import-<8 hex>/` and then moved into place
   with one rename, so a model appears complete or not at all. On failure the staging folder is removed; if that
   fails too, the message says so (hidden folders are never listed). A source that cannot be read gives "AeroTrace
   could not read <path>: <reason>"; when the reason is a permission refusal and F-Secure DeepGuard is installed, the
   message adds that F-Secure DeepGuard may be blocking AeroTrace and to copy the file into the workspace first
   (D-023: the app's rule covers the workspace only; other folders are not promised).
   Copying runs off the main actor; the section shows "Importing…".
5. **After the copy** the model is checked (section 4) and selected. Every case whose `geometry.file` is empty is set
   to use it (section 5, rule 7), and the section says which cases now use it. Cases that already use a model keep it.
6. The manifest does not list models: the `geometry/` folder is the list (D-008: the package holds the imported
   originals).

## 4. Check

1. A **model** is a non-hidden regular file in `geometry/` with a core format extension, or such a file directly
   inside a non-hidden folder of `geometry/` (a glTF import). Everything else in `geometry/` (other files, folders
   without a model) is listed by name under "Other files" and not checked.
2. Each model is checked by the core: one `aero_geometry_load` (no options), `aero_geometry_info_json`,
   `aero_geometry_validate_json`, and `aero_geometry_placed_bounds` for each case that uses the model, then the handle
   is released. Checks run off the main actor, one model after another; the section shows "Checking…" meanwhile.
3. Shown as the core reports it, nothing computed by the app: **Meshable** (yes/no, the core's verdict, first);
   format; triangles and vertices as loaded; components; size and bounds **in file units**; surface area (file
   units²); enclosed volume (file units³, signed as reported); watertight; orientation; open, non-manifold and
   inconsistent edges; degenerate and duplicate triangles; weld tolerance (file units) and positions merged within it;
   self-intersections "not checked" (the core's `null`); then the issues in the core's order, each with its severity
   and message (code in the tooltip). Reader warnings appear once, as the core's `reader_warning` issues. Numbers are
   shown with up to 6 significant digits; counts as integers.
4. A model the core cannot load shows "The core could not read this file" with the core's status and message, and
   counts as not meshable. A report the app cannot parse (a key missing or of the wrong type) shows "The core's
   report could not be read"; no value is ever filled in by default.
5. A check is kept in memory with the file's size and modification date and the case JSON of each case using the
   model; when any of them changes, the model is checked again. A check is never shown for a file it was not made
   from. Checks are redone when the project opens; nothing is stored in the project.

## 5. Cases and placement

1. A case uses at most one model: `geometry.file` = its path relative to the project (`geometry/wing.stl`,
   `geometry/wing/wing.gltf`), or `""`. This is the core's own description of the key (`GeometryPlacement::file`);
   the CLI does not read it (it takes the geometry path as an argument), so no host disagrees.
2. The Geometry section lists every case with: **Geometry** (None, or one of the project's models); and, when a model
   is chosen: **Units**, **Scale**, **Forward**, **Up**, the **placed size** (x, y, z extents of the core's placed
   bounds, metres, wind axes) and the case's rotation and translation, read-only, when not zero. A `geometry.file`
   that is not one of the listed models is shown as "<file>: not a model in this project" and is kept until another
   choice is made.
3. **Units** set `unitScale` to exactly: metres 1, centimetres 0.01, millimetres 0.001, inches 0.0254, feet 0.3048
   (the units' definitions). Another stored value is shown as "Custom (<value> m per file unit)" and kept until a unit
   is chosen. The picker is labelled as the case's assumption ("File units are"), and the model's check has a row
   "Units: not stated by the file" (advisor: the core reports none, so the default 1 must not read as detected).
4. **Scale** sets `scale` (1 = as given by the units). Committed on Return or when the field loses focus; text that is
   not a number is refused by the field; the core judges the value (section 5, rule 7).
5. **Forward** (the model axis that points to the nose) and **Up**: ±X, ±Y, ±Z. Each picker offers only the four axes
   perpendicular to the other's current value, so a pair the core refuses cannot be picked.
6. Rotation and translation are not edited in this slice.
7. **Writing a case.** Read `case.json` from disk; change only the keys named by the action among `geometry.file`,
   `geometry.unitScale`, `geometry.scale`, `geometry.forward`, `geometry.up`; keep every other key and value (unknown
   keys too). Validate the result with `aero_case_validate_json`: if it reports an error at a path starting with
   `case.geometry`, or if the validation itself fails (a case the core cannot parse), nothing is written and the
   core's message is shown. Otherwise replace `case.json` atomically
   (AeroJSON: sorted keys, pretty), update the case's `modified` in the manifest and save it (app-shell.md section 4,
   rule 4: a failed manifest write offers Save Again). Errors elsewhere in the case do not block a geometry change;
   the Simulation section shows them as before. This replaces app-shell.md section 4, rule 6 ("the app does not
   rewrite case.json in M3") for these keys; ARCHITECTURE section 3 already says the app edits the case.
8. The Simulation section shows, per case, the model it uses (or "No geometry").

## 6. Removing a model

Not in this slice (section 1). A model is removed in Finder (File ▸ Show Project in Finder); the section lists what is
on disk at the next refresh.

## 7. Geometry section (layout)

Left: the models (name; Meshable / Not meshable / Checking… / Could not be read; triangles) and Import Geometry…;
"Other files" below when there are any. Right: the selected model's check (section 4, rule 3) and its issues.
Below or after it: "Cases" (section 5, rule 2). With no model: "No geometry in this project." and the import button.

## 8. Core bridge additions (app target, `CoreAccess`)

- `capabilitiesJSON()` → `aero_capabilities_json`.
- `checkGeometry(file: URL, cases: [(id, caseJSON)])` → one load; the info JSON, the validation JSON and, per case,
  the six placed bounds or the core's error; the handle released on every path; every core string freed once. A
  failed load throws `CoreError(status, message)`.
- `validateCaseJSON` (M3) judges case changes. Everything runs off the main actor; a handle never leaves the call.

## 9. Package layout and tests

- AeroModel: `GeometryCheck` (strict parsing of the two core reports), `CaseGeometry` (the case's `geometry`
  section read from and written into the case JSON as `JSONValue`; units table; axes), `GeometryFormats` (from the
  capabilities).
- AeroServices: `GeometryImporter` (plan, staged copy, unique names, glTF buffers, model listing);
  `ProjectStore.writeCase` (atomic `case.json`, `modified`, manifest).
- AeroApp: `AppModel` (import, checks, case geometry changes, removal), `CoreAccess` additions.
- Tests (Swift Testing, hostless, fake core): report parsing on real core output captured from the CLI and on a
  missing or mistyped key; case edits keep every other key and value and unknown keys; units both ways and a custom
  value; perpendicular axis choices; import plans (STL flat, unique names, unsupported extension, leading dot, glTF
  with a buffer in a subfolder, glTF with a `data:` URI, missing buffer, `..`, absolute and scheme URIs); the staged
  copy and a failed copy; model listing (hidden items, folders, other files); AppModel: import without a project
  refused, import → copied, listed, checked, cases without geometry assigned; placement change written and the case's
  `modified` updated; a core validation error at `case.geometry` → nothing written, alert; a failed load shown; a
  stale check never shown for a changed file. The case rewrite is also tested on the core's real default case
  (captured), comparing parsed values, not bytes.

## 10. Self-test

A new check `geometry.importAndPlace` on the staged app with the real core, in DIR: writes a closed ASCII STL cube
(10 file units) and a closed glTF tetrahedron with an external `.bin` outside the project; imports both through
`AppModel`; requires: both copied (the glTF as a folder with its buffer), the cube meshable, watertight, outward,
12 triangles, Case 1 assigned to the cube; units set to millimetres → placed size 0.01 m on each axis; the
tetrahedron read by the core as 4 triangles, meshable; a cube with one triangle removed → not meshable with an
`open_edges` error. The self-test then has 9 checks. It runs in the temp folder, which DeepGuard does not watch;
after step (b) the staged binary's self-test also runs once with DIR inside the workspace (`Temporary/`), as session
12's rule check did, and that result is reported separately (advisor).

## 11. What needs the user at the Mac, and what is not checked

Looking at the Geometry section after `Scripts/run-app.sh`: import `Validation/runs/gmsh-dev/wing.stl` (meshable) and
`wing_leaky.stl` (not meshable) from the workspace, and try a file from the T7 outside the workspace (expected:
refused, with the message of section 3, rule 4). Set units and axes and read the placed size.
Not checked: moving a file on the T7 to the Trash from the staged app (M3's case removal uses it; the self-test
replaces it with a plain removal); imports from the home folder.

## 12. Report (session 13, 2026-11-17)

| Step | State | Checked by |
|---|---|---|
| (a) bridge `checkGeometry` (one load: info, validation, placed bounds per case), `capabilitiesJSON`, `normalizeCaseJSON`; `GeometryCheck` and `GeometryFormat` parsed strictly | done (`73b8c6b`) | 4 parsing tests on real core output captured with the CLI; self-test `geometry.coreCheck` (closed cube meshable, 12 triangles, placed 10 m; open cube not meshable, `open_edges`) |
| (b) File ▸ Import Geometry… (⇧⌘I), single-file copy under a free name, listing, the core's check in the Geometry section, cases without geometry use the import | done (`64d4891`), **never looked at** | 6 importer tests, 6 AppModel tests (fake core); self-test `geometry.importAndPlace` with the real core |
| (c) per case: model, units (exact definitions, "Custom" otherwise), scale, perpendicular forward/up, the core's placed size; edits judged by `aero_case_validate_json` first | done (`64d4891`), **never looked at** | 5 case-edit tests (one on the core's real default case, parsed values compared); AppModel tests; self-test (mm → 0.01 m) |
| (d) glTF external buffers: a `.gltf` with separate buffers is imported into `geometry/<stem>/` with them | done (`b307421`) | 3 importer tests (subfolder and percent-encoded buffer, `data:` URI, refusals); self-test `geometry.importGltf` (tetrahedron with an external `.bin`, 4 triangles, meshable) |

Package tests: 76 (38 services, 20 model, 18 app). App build without warnings. Self-test 11/11 on the staged copy in
the temp folder; 11/11 also with DIR inside the workspace (after all fixes) (`Temporary/m4-selftest/`), no DeepGuard block logged
(advisor's point 3).

**Deviations from sections 3-10.** Removing a model is not in this slice (advisor; section 1). The self-test has
three geometry checks (11 in all), not one (9). A single file is staged as a hidden file, not in a folder. A case's
placement is read through `normalizeCaseJSON` (the core's view of the case). A file the core cannot read shows the
core's error and no verdict (section 4, rule 4 said "counts as not meshable"; review). `CoreError` now names
the status (`format error: …`) instead of a bare code. The view: an `HSplitView` with the model list left and one form
right (check, issues, cases); the Simulation section shows each case's model.

**Review (one read-only Sonnet agent, 8 findings), fixed and tested:** no "Meshable: No" row for a file the core
could not read (not the core's verdict); the units row no longer claims a glTF states no unit; the scale field shows 15
significant digits and writes only a real change (display rounding could have rewritten 0.0254 as 0.025); case edits
run one after another (two quick edits could lose one) and only for the project they were meant for; `case.json` and
the manifest are written in two steps, so a failed manifest write says so and offers Save Again; a case edit keeps the
model's report visible while only the placed bounds are redone. Not fixed: numbers pass through `Double` when a case
is rewritten (integers above 2^53 would change; the core's case has none); a model is reloaded for every change of a
case using it.

**Not checked.** How the Geometry section looks and behaves (nobody looked at a window); the open panel's filter for
`gltf`/`glb` types; imports from the home folder or from the T7 outside the workspace (expected: refused with the
DeepGuard hint); large models (the check loads the file on the import and after every change of a case using it).

**Usage.** 5-hour window 3 % → 34 % for everything (checks, specification, two advisor calls, steps (a)-(d), one review
agent and its fixes); weekly 58 % → 62 %. The conversation's context, not the window, set the pace (79 % used after step c).
