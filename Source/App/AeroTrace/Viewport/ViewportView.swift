import AeroApp
import AeroModel
import AppKit
import MetalKit
import SwiftUI
import simd

extension ViewportRenderer {
    /// One renderer for the app's view: shaders are compiled once, not per SwiftUI update.
    static let shared: Result<ViewportRenderer, Error> = Result { try ViewportRenderer.makeDefault() }
}

/// The camera and switches of the 3D view; draws on demand (`Documentation/reports/app-viewport.md`, sections 4-6).
@MainActor
final class ViewportController: NSObject, MTKViewDelegate {
    var onPick: ((SIMD3<Double>, SIMD3<Double>) -> Void)?
    private weak var view: ViewportMTKView?
    private var camera: ViewCamera?
    private var placement = Placement.identity
    private var box: PlacedBox?
    private var needsFit = false
    private var marker: SIMD3<Double>?
    private var options = ViewportRenderer.Options()
    /// The domain box of the Simulation section, kept by this controller (the renderer is shared by both sections).
    private var domainBox: RenderMeshData?
    private var boxBuffers: ViewportRenderer.LineBuffers?
    /// A kept mesh's wall edges (app-meshing.md, section 4.5); inside the box, so it never changes the framing.
    private var meshWall: RenderMeshData?
    private var wallBuffers: ViewportRenderer.LineBuffers?
    /// W: the wall is in its mesh's frame and drawn with it (D-032).
    private var wallMatrix = Placement.identity

    var renderer: ViewportRenderer? { try? ViewportRenderer.shared.get() }

    func makeView() -> ViewportMTKView {
        let view = ViewportMTKView(frame: .zero, device: renderer?.device)
        view.controller = self
        view.colorPixelFormat = ViewportFormats.color
        view.depthStencilPixelFormat = ViewportFormats.depth
        view.sampleCount = ViewportFormats.sampleCount
        // sRGB, so the window shows the colours of the legend and the PNGs on a wide-gamut display (app-results.md, 3.6).
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = self
        self.view = view
        camera = nil  // a new view frames the model again
        return view
    }

    /// New meshes or a new placement frame the model again, keeping the direction (advisor, slice 2).
    func update(meshes: ViewMeshes, placement: Placement, marker: SIMD3<Double>?, wireframe: Bool, defects: Bool,
                domainBox: RenderMeshData? = nil, meshWall: RenderMeshData? = nil,
                meshWallMatrix: Placement = .identity) {
        guard let renderer else { return }
        if renderer.meshes !== meshes {
            renderer.setMeshes(meshes)
            needsFit = true
        }
        if placement != self.placement {
            self.placement = placement
            needsFit = true
        }
        if domainBox != self.domainBox {
            self.domainBox = domainBox
            boxBuffers = domainBox.flatMap { renderer.lineBuffers($0) }
            needsFit = true
        }
        if meshWall != self.meshWall {
            self.meshWall = meshWall
            wallBuffers = meshWall.flatMap { renderer.lineBuffers($0) }
        }
        wallMatrix = meshWallMatrix
        if needsFit || box == nil {
            // With a domain box the view frames the box (it encloses the body); otherwise the placed model.
            if let b = domainBox?.bounds, b.count == 6, boxBuffers != nil {
                box = PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5]))
            } else {
                box = placement.placedBox(fileBounds: meshes.surface.bounds)
            }
        }
        self.marker = marker
        options.defects = defects
        options.wireframe = wireframe
        if wireframe, !renderer.wireframeReady {
            Task { [weak self] in
                await renderer.prepareWireframe()
                self?.redraw()
            }
        }
        redraw()
    }

    func redraw() { view?.needsDisplay = true }

    // MARK: the Results section (app-results.md, section 3.6): a run's wall coloured by a field, with its own buffers
    // passed into `draw`; the shared renderer's model is neither drawn nor changed.

    private var drawsModel = true
    private var fieldLayers: [ViewportRenderer.FieldLayer] = []
    private var clipBox: PlacedBox?

    /// One object of the results scene (the wall, a slice): its GPU geometry, built once per object, and its colours,
    /// built again only when the field, the range or whether it carries the field changes.
    private final class SceneObject {
        let id: ObjectIdentifier
        let geometry: ViewportRenderer.FieldGeometry?
        var key: ColoringKey?
        var colors: ViewportRenderer.FieldColors?
        init(id: ObjectIdentifier, geometry: ViewportRenderer.FieldGeometry?) {
            self.id = id
            self.geometry = geometry
        }
    }
    private struct ColoringKey: Equatable {
        var field: String
        var range: ColorRange?
        var carried: Bool
    }
    private var wallObject: SceneObject?
    private var sliceObject: SceneObject?
    private var linesObject: SceneObject?

    /// The layer of one object: coloured by the scene's field when it carries it, else the uniform model colour,
    /// shaded (section 12.2, item 2).
    private func layer(_ object: SceneObject, field: ResultsField?, range: ColorRange?, map: ColorMap, shading: Bool,
                       renderer: ViewportRenderer) -> ViewportRenderer.FieldLayer? {
        guard let geometry = object.geometry else { return nil }
        let carried = field != nil && range != nil
        let key = ColoringKey(field: field?.id ?? "", range: range, carried: carried)
        if key != object.key {
            object.key = key
            if let field, let range {
                object.colors = renderer.fieldColors(ScalarColoring(values: field.values, range: range))
            } else {
                object.colors = renderer.uniformColors(vertexCount: geometry.vertexCount)
            }
        }
        guard let colors = object.colors, let table = carried ? renderer.colorTable(map) : renderer.uniformTable() else {
            return nil
        }
        return .init(geometry: geometry, colors: colors, table: table, shading: carried ? shading : true)
    }

    /// A new run frames its wall (wind axes, no placement); the slice adds its own layer and widens the clip planes; a
    /// new field or range sends new per-vertex data only.
    func updateResults(document: ResultsDocument, fieldID: String, range: ColorRange?, slice: SceneMesh?,
                       streamlines: SceneMesh?, map: ColorMap, shading: Bool, marker: SIMD3<Double>?) {
        guard let renderer else { return }
        drawsModel = false
        self.marker = marker
        let id = ObjectIdentifier(document)
        if wallObject?.id != id {
            wallObject = SceneObject(id: id, geometry: renderer.fieldGeometry(document.surface))
            let b = document.surface.bounds
            box = b.count == 6 ? PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])) : nil
            placement = .identity
            needsFit = true
        }
        if let slice {
            if sliceObject?.id != ObjectIdentifier(slice) {
                sliceObject = SceneObject(id: ObjectIdentifier(slice), geometry: renderer.fieldGeometry(slice.mesh))
            }
        } else {
            sliceObject = nil
        }
        if let streamlines {
            if linesObject?.id != ObjectIdentifier(streamlines) {
                linesObject = SceneObject(id: ObjectIdentifier(streamlines),
                                          geometry: renderer.fieldGeometry(streamlines.mesh, lines: true))
            }
        } else {
            linesObject = nil
        }
        // The clip planes cover the slice and the lines (they reach the domain's boundaries).
        var reach: PlacedBox?
        for b in [slice?.mesh.bounds, streamlines?.mesh.bounds].compactMap({ $0 }) where b.count == 6 {
            let box = PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5]))
            reach = reach.map { PlacedBox(min: simd_min($0.min, box.min), max: simd_max($0.max, box.max)) } ?? box
        }
        clipBox = reach
        var layers: [ViewportRenderer.FieldLayer] = []
        if let wall = wallObject, let l = layer(wall, field: document.field(fieldID), range: range, map: map,
                                                  shading: shading, renderer: renderer) { layers.append(l) }
        if let object = sliceObject, let l = layer(object, field: slice?.field(fieldID), range: range, map: map,
                                                      shading: shading, renderer: renderer) { layers.append(l) }
        if let object = linesObject, let l = layer(object, field: streamlines?.field(fieldID), range: range, map: map,
                                                      shading: false, renderer: renderer) { layers.append(l) }
        fieldLayers = layers
        redraw()
    }

    private var aspect: Double {
        guard let view, view.bounds.height > 0 else { return 1 }
        return view.bounds.width / view.bounds.height
    }

    func fit() {
        guard let box else { return }
        camera?.refit(box: box, aspect: aspect)
        redraw()
    }

    func show(_ standard: ViewCamera.StandardView) {
        guard let box else { return }
        if camera == nil { camera = ViewCamera(box: box, view: standard, aspect: aspect) }
        camera?.show(standard, aspect: aspect)
        redraw()
    }

    func orbit(dx: Double, dy: Double) {
        camera?.orbit(dx: dx, dy: dy)
        redraw()
    }

    func pan(dx: Double, dy: Double) {
        camera?.pan(dx: dx, dy: dy, viewHeight: Double(view?.bounds.height ?? 1))
        redraw()
    }

    func zoom(by factor: Double) {
        camera?.zoom(by: factor)
        redraw()
    }

    /// A click (no drag) at a point in the view's coordinates (y up): the ray goes to the model for the core's ray cast.
    func click(at point: CGPoint) {
        guard let camera, let view, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let ndc = SIMD2(point.x / view.bounds.width * 2 - 1, point.y / view.bounds.height * 2 - 1)
        let ray = camera.ray(ndc: ndc, aspect: aspect)
        onPick?(ray.origin, ray.direction)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.needsDisplay = true }

    func draw(in view: MTKView) {
        guard let renderer, let box else { return }
        let size = view.drawableSize
        guard size.width > 0, size.height > 0 else { return }
        let aspect = size.width / size.height
        if camera == nil {
            camera = ViewCamera(box: box, view: .isometric, aspect: aspect)
        } else if needsFit {
            camera?.refit(box: box, aspect: aspect)
        }
        needsFit = false
        camera?.clipBox = clipBox
        guard let camera else { return }
        options.scale = view.bounds.width > 0 ? size.width / view.bounds.width : 1
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let c = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) {
                options.background = SIMD4(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), 1)
            }
        }
        view.clearColor = renderer.clearColor(options)
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = renderer.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        renderer.draw(encoder, pixelSize: SIMD2(size.width, size.height), camera: camera, placement: placement,
                      options: options, marker: marker, box: boxBuffers, wall: wallBuffers, wallMatrix: wallMatrix.matrix,
                      model: drawsModel, fields: fieldLayers)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}

/// Drag: orbit. Shift-drag or right-drag: pan. Scroll or pinch: zoom. Click without dragging: pick a point.
final class ViewportMTKView: MTKView {
    weak var controller: ViewportController?
    private var down: CGPoint?
    private var dragging = false

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        down = convert(event.locationInWindow, from: nil)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if let down, hypot(location.x - down.x, location.y - down.y) > 3 { dragging = true }
        guard dragging else { return }
        // deltaY grows downwards; the camera takes y up.
        if event.modifierFlags.contains(.shift) {
            controller?.pan(dx: event.deltaX, dy: -event.deltaY)
        } else {
            controller?.orbit(dx: event.deltaX, dy: -event.deltaY)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragging { controller?.click(at: convert(event.locationInWindow, from: nil)) }
        down = nil
        dragging = false
    }

    override func rightMouseDragged(with event: NSEvent) {
        controller?.pan(dx: event.deltaX, dy: -event.deltaY)
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        controller?.zoom(by: exp(-dy * 0.01))
    }

    override func magnify(with event: NSEvent) {
        controller?.zoom(by: 1 / max(1 + event.magnification, 0.1))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private struct ViewportRepresentable: NSViewRepresentable {
    let controller: ViewportController
    let meshes: ViewMeshes
    let placement: Placement
    let marker: SIMD3<Double>?
    let wireframe: Bool
    let defects: Bool
    let domainBox: RenderMeshData?
    let meshWall: RenderMeshData?
    var meshWallMatrix: Placement = .identity
    let onPick: (SIMD3<Double>, SIMD3<Double>) -> Void

    func makeNSView(context: Context) -> ViewportMTKView { controller.makeView() }

    func updateNSView(_ view: ViewportMTKView, context: Context) {
        controller.onPick = onPick
        controller.update(meshes: meshes, placement: placement, marker: marker, wireframe: wireframe, defects: defects,
                          domainBox: domainBox, meshWall: meshWall, meshWallMatrix: meshWallMatrix)
    }
}

/// The 3D view of the selected model with its controls, legend and picked point (section 6).
struct ViewportPanel: View {
    @Environment(AppModel.self) private var model
    /// The Simulation section's domain box (wind axes), drawn with the model.
    var domainBox: RenderMeshData? = nil
    /// The selected kept mesh's wall edges (its mesh's frame), when shown.
    var meshWall: RenderMeshData? = nil
    /// W: the wall's mesh frame to wind axes (`aero_case_mesh_to_wind_matrix`, D-032).
    var meshWallMatrix: Placement = .identity
    /// The Geometry section picks the placing case here; the Simulation section shows its own case.
    var showsPlacementPicker = true
    @State private var controller = ViewportController()
    @State private var wireframe = false
    @State private var defects = true

    static func color(_ c: SIMD4<Float>) -> Color { Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }

    /// Reloads when the selection, its check or its file changes.
    private var loadKey: String {
        let state: String
        switch model.selectedModelItem?.state {
        case .checking?: state = "checking"
        case .failed?: state = "failed"
        case .checked?: state = "checked"
        case nil: state = "none"
        }
        return "\(model.selectedModel ?? "-")|\(state)|\(String(describing: model.viewMeshRequest))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            controls
            ZStack {
                Rectangle().fill(.background.secondary)
                content
            }
            .frame(minHeight: 160, idealHeight: 380)
            legend
        }
        .padding(8)
        .task(id: loadKey) { await model.loadViewMeshes() }
    }

    @ViewBuilder private var content: some View {
        switch model.viewMeshes {
        case .loading:
            ProgressView("Loading the model…")
        case .placeholder(let text):
            Text(text).foregroundStyle(.secondary).padding()
        case .failed(let text):
            Label(text, systemImage: "xmark.octagon").foregroundStyle(.red).padding()
        case .loaded(let meshes):
            switch ViewportRenderer.shared {
            case .failure(let error):
                Label("The 3D view needs Metal: \(error.localizedDescription)", systemImage: "xmark.octagon")
                    .foregroundStyle(.red).padding()
            case .success:
                if let placement = model.viewPlacement.placement {
                    ViewportRepresentable(controller: controller, meshes: meshes, placement: placement, marker: marker,
                                          wireframe: wireframe, defects: defects, domainBox: domainBox,
                                          meshWall: meshWall, meshWallMatrix: meshWallMatrix) { origin, direction in
                        Task { await model.pick(origin: origin, direction: direction) }
                    }
                } else if case .unavailable(let name, let reason) = model.viewPlacement {
                    Label("The core could not place the model with \(name): \(reason)", systemImage: "xmark.octagon")
                        .foregroundStyle(.red).padding()
                }
            }
        }
    }

    private var marker: SIMD3<Double>? {
        if case .hit(let point)? = model.pickResult { return point }
        return nil
    }

    private var loaded: ViewMeshes? {
        if case .loaded(let meshes) = model.viewMeshes { return meshes }
        return nil
    }

    /// One row of controls; where it does not fit (a narrow window), the views and toggles go into a View menu instead
    /// of wrapping letter by letter (session 21).
    @ViewBuilder private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                placementControl
                Spacer(minLength: 8)
                Button("Fit") { controller.fit() }
                ForEach(ViewCamera.StandardView.allCases) { view in
                    Button(view.title) { controller.show(view) }
                }
                Toggle("Wireframe", isOn: $wireframe).toggleStyle(.checkbox)
                Toggle("Defect edges", isOn: $defects).toggleStyle(.checkbox)
            }
            HStack(spacing: 8) {
                placementControl
                Spacer(minLength: 8)
                Button("Fit") { controller.fit() }
                Menu("View") {
                    ForEach(ViewCamera.StandardView.allCases) { view in
                        Button(view.title) { controller.show(view) }
                    }
                    Divider()
                    Toggle("Wireframe", isOn: $wireframe)
                    Toggle("Defect edges", isOn: $defects)
                }
                .fixedSize()
            }
        }
        .lineLimit(1)
        .controlSize(.small)
        .disabled(loaded == nil)
    }

    @ViewBuilder private var placementControl: some View {
        switch model.viewPlacement {
        case .fileCoordinates:
            Text("File coordinates (no case uses this model)").foregroundStyle(.secondary)
        case .unavailable(let name, _):
            Text("Placed by \(name): no placement").foregroundStyle(.red)
        case .byCase(let id, let name, _):
            if model.viewCases.count > 1, showsPlacementPicker {
                Picker("Placed by", selection: Binding(get: { id }, set: { model.setViewCase($0) })) {
                    ForEach(model.viewCases) { summary in Text(summary.entry.name).tag(summary.id) }
                }
                .fixedSize()
            } else {
                Text("Placed by \(name)").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var legend: some View {
        HStack(spacing: 12) {
            // Wind axes when a case places the model; the file's own axes otherwise.
            let wind = model.viewPlacement != .fileCoordinates
            key(wind ? "X downstream" : "X (file)", ViewportPanel.color(ViewportRenderer.axisColors[0]))
            key(wind ? "Y starboard" : "Y (file)", ViewportPanel.color(ViewportRenderer.axisColors[1]))
            key(wind ? "Z up" : "Z (file)", ViewportPanel.color(ViewportRenderer.axisColors[2]))
            if domainBox != nil { key("Domain box", ViewportPanel.color(ViewportRenderer.domainColor)) }
            if meshWall != nil { key("Mesh wall", ViewportPanel.color(ViewportRenderer.meshWallColor)) }
            if defects, let meshes = loaded {
                ForEach(meshes.kindsPresent) { kind in
                    key(kind.title, ViewportPanel.color(ViewportRenderer.defectColor(Float(kind.rawValue))))
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .lineLimit(1)
        pickText.font(.caption).lineLimit(1).textSelection(.enabled)
    }

    private func key(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(title)
        }
    }

    @ViewBuilder private var pickText: some View {
        switch model.pickResult {
        case .hit(let p)?:
            if model.viewPlacement == .fileCoordinates {
                Text("Point: \(Fmt.number(p.x)), \(Fmt.number(p.y)), \(Fmt.number(p.z)) (file units, file coordinates)")
            } else {
                Text("Point: \(Fmt.number(p.x)), \(Fmt.number(p.y)), \(Fmt.number(p.z)) m (wind axes)")
            }
        case .miss?:
            Text("No surface under the pointer.").foregroundStyle(.secondary)
        case .failed(let why)?:
            Text("The core's ray cast failed: \(why)").foregroundStyle(.red)
        case nil:
            Text(loaded == nil ? " " : "Drag to orbit, shift-drag to pan, scroll or pinch to zoom, click to read a point.")
                .foregroundStyle(.secondary)
        }
    }
}
