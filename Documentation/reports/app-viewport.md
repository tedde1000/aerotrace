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

1. When the selected model changes (and after its check), `AppModel` loads its **view meshes** off the main actor:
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
- Wind-axes triad in a corner: X (downstream) red, Y (starboard) green, Z (up) blue, labelled.
- Light and dark appearance: background from the system's window colour.

## 5. Camera and controls (package `ViewCamera`, simd, tested hostless)

- Orbit about a target (turntable: yaw about wind Z, pitch clamped to ±89°), distance, perspective 35° vertical field of
  view; near/far from the bounds.
- Drag: orbit. Shift-drag or right-drag: pan. Scroll and pinch: zoom towards the target (distance × factor, bounded).
- **Fit** (button and on load): the placed bounds' bounding sphere fills the view. Placed bounds for the camera are the
  8 transformed corners of the core's bounds (display only; sizes shown as numbers stay the core's).
- Standard views: Front (camera upstream on −X, looking downstream), Side (camera on +Y, starboard), Top (camera above
  on +Z), Isometric. Keyboard: F fit, 1-4 the views (when the view has focus).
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
- Self-test `viewport.offscreenRender`: the real core's render mesh of the 10-unit cube, placed by the default case,
  rendered by `ViewportRenderer` into a 320×240 offscreen texture with the fit camera and the Isometric view; requires
  covered pixels between 5 % and 80 % of the image and none on the outer border row; writes `viewport-cube.png` into DIR
  (the session looks at it, since nobody can look at a window headless). Plus a core ray cast through the cube's centre
  hitting the near face at the expected distance.

## 9. Build order

(a) bridge + data types + camera with tests; (b) renderer + offscreen self-test (PNG looked at); (c) the view in the
Geometry section with controls and picking. Commit after each; usage checked between steps.

## 10. Report

(filled in as the work lands)
