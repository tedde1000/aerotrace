# M4 slice 2 — The 3D view: specification and report

_Session 13 (continued), 2026-11-18. Specification first (sections 1-9), reviewed by the advisor before coding; the
report follows in section 10. Slice 1 (import, check, placement) is `app-geometry.md`; its rules hold._

## 1. Scope

In: a Metal view in the Geometry section showing the selected model as the core's render mesh, placed in wind axes
with a case's placement matrix; shaded surface, optional wireframe, the core's defect edges; orbit, pan, zoom, fit and
four standard views; a wind-axes triad; picking a surface point through the core's ray cast; an offscreen render in the
self-test that writes a PNG.
Out: the domain box (M5, domain editor), results colouring (M6), transparency, screenshots/export, editing rotation
and translation (they can follow now that the view exists; not in this slice).

## 2. What the core and the Mac offer (facts)

- `aero_geometry_render_mesh`: triangles, float32 positions and unit normals (smooth where appropriate), uint32
  indices, bounds, **file coordinates**. `aero_geometry_defect_edges`: line segments, field `defectKind` (1 open,
  2 non-manifold, 3 inconsistent), file coordinates. Pointers stay valid until the handle is released.
- `aero_case_placement_matrix(case, m[16])`: column-major 4×4, file coordinates → wind axes in metres (units, scale,
  forward/up, rotation, translation); "the host uses the same matrix to preview the model".
- `aero_render_mesh_raycast(mesh, origin, direction, …)`: nearest hit, distance along the normalised direction, the
  triangle's three vertex indices and barycentric weights. One handle, one thread at a time.
- **The Metal Toolchain is not installed** (`xcrun metal`: "missing Metal Toolchain"; it is a separate download to the
  internal disk). Shaders are therefore compiled at run time from source (`MTLDevice.makeLibrary(source:)`, part of the
  OS); no `.metal` file in the project.

## 3. Data path

1. When the selected model's **file** changes (path, size, date; not a case edit), `AppModel` loads its **view
   meshes** off the main actor (advisor: a units or axes edit changes only the matrix, then the camera refits):
   one `aero_geometry_load`, the surface render mesh (copied into Swift arrays; the handle kept for picking) and the
   defect edges (copied, released). Only for a model whose check succeeded.
2. **Placement:** the first case (manifest order) using the model; a picker lists every case using it. The matrix is
   the core's `aero_case_placement_matrix` of that case's stored JSON. A model no case uses is shown with the identity
   matrix and labelled "File coordinates (no case uses this model)".
3. Everything drawn comes from the core: positions, normals, indices, defect edges and the matrix. The app computes
   only display things: the camera, lighting, the wireframe's unique edges (from the core's triangles), and the triad.

## 4. Rendering

- `MTKView` (SwiftUI `NSViewRepresentable`), 4× MSAA, depth buffer, redraw on demand (no continuous loop).
- Surface: Lambert with a head light plus ambient, two-sided (the core reports orientation; the view must not hide
  inward faces). Wireframe: the triangles' unique edges as lines over the surface (toggle, off by default). Defect
  edges: lines on top, open red, non-manifold orange, inconsistent magenta (toggle, on by default; the legend lists only
  kinds present).
- Wind-axes triad in a corner: X (downstream) red, Y (starboard) green, Z (up) blue; the labels are a SwiftUI legend
  beside the view (text in Metal is its own project; advisor). The wireframe's edges are built lazily, off the main
  actor.
- Light and dark appearance: background from the system's window colour.

## 5. Camera and controls (package `ViewCamera`, simd, tested hostless)

- Orbit about a target (turntable: yaw about wind Z, pitch clamped to ±89°), distance, perspective 35° vertical field of
  view; near/far from the bounds.
- Drag: orbit. Shift-drag or right-drag: pan. Scroll and pinch: zoom towards the target (distance × factor, bounded).
- **Fit** (button and on load): the placed bounds' bounding sphere fills the view. Placed bounds for the camera are the
  8 transformed corners of the core's bounds (display only; sizes shown as numbers stay the core's).
- Standard views: Front (camera upstream on −X, looking downstream), Side (camera on +Y, starboard), Top (camera above
  on +Z), Isometric. Buttons only (no plain-key shortcuts; advisor). Handedness is pinned by tests: in Front view
  wind +Y lands left of the centre and +Z above it; depth maps to Metal's 0…1.
- Click (without drag): ray from the camera through the pixel, transformed into file coordinates with the inverse
  matrix, cast with `aero_render_mesh_raycast`; the hit is shown as "Point: x, y, z m (wind axes)" with a marker. No
  hit: "No surface under the pointer". (The coordinates are the core's hit placed by the core's matrix.)

## 6. Geometry section layout

The right side becomes a vertical split: the view on top (at least 260 pt high), the existing form below. Above the
view: placement picker (or the file-coordinates label), Fit, the four views, Wireframe and Defect edges toggles.
Below it: the picked point. A model that is checking, failed or has no triangles shows a placeholder text instead of
the view.

## 7. Package and app split

- AeroTraceKit (tested): `ViewCamera` (state, matrices, fit, standard views, orbit/pan/zoom, pixel ray), `MeshEdges`
  (unique edges of triangles), `RenderMeshData` and `ViewMeshes` (plain data), `Placement` (matrix × point, inverse,
  corner bounds), `CoreAccess.viewMeshes(file:)` and `.placementMatrix(caseJSON:)`; `AppModel` view state (selected
  placement case, loading, failure, picked point).
- App target: `CoreBridge` (render meshes, defect edges, matrix, a `CoreSurface` class owning the handle for ray casts,
  released in `deinit`), `ViewportRenderer` (Metal: pipelines from runtime-compiled source, buffers, draw), `ViewportView`
  (`MTKView` subclass with mouse handling) and its SwiftUI wrapper.

## 8. Tests and checks

- Package: camera matrices against hand-computed values; fit puts the whole sphere inside the frustum; standard views'
  directions; orbit pitch clamp; zoom bounds; a pixel ray through the view centre hits the target; unique edges of a
  cube (18 from 12 triangles); matrix inverse round trip; AppModel loads view meshes for the selected model with a fake
  core, picks the placement case, and drops a stale load after another selection.
- Self-test `viewport.metalProbe` (step a): a Metal device without a window, `makeLibrary(source:)`, one triangle with
  a fixed matrix rendered into a texture with 4× MSAA and resolve, read back and written as PNG.
- Self-test `viewport.offscreenRender`: an **asymmetric** body (a 4 × 2 × 1 box off the origin, in millimetres, with a
  forward/up remap) from the real core, placed by the core's matrix, rendered through the **same** pipelines, formats
  and MSAA as the window, 320 × 240, fit camera, Front view. Requires covered pixels between 5 % and 80 %, none on the
  border; one known corner projected by the package camera must be covered and its mirror across the centre must not
  (catches mirrored handedness, a transposed matrix or swapped axes). A second render of the open cube with wireframe
  and defect edges on (the line pipelines run headless too). A core ray cast through the same placement hits the near
  face at the expected distance. PNGs go to DIR and `build-app.sh` copies `viewport-*.png` to `Logs/build-app/` before
  removing DIR; the session looks at them.
- Not checkable headless: drag, scroll, pinch, click versus drag, the view's focus and redraws.

## 9. Build order

(a) the Metal probe in the staged binary (advisor: the slice rests on it; if it fails, run it once outside the command
sandbox before blaming the app); (b) bridge, data types and camera with tests; (c) renderer and the offscreen
self-test with the asymmetric body (PNGs looked at); (d) the view in the Geometry section with controls and picking.
Commit after each; usage checked between steps.

## 10. Report

(filled in as the work lands)
