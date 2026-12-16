import AeroApp
import AeroModel
import Metal
import simd

/// Draws the 3D view with Metal (`Documentation/reports/app-viewport.md`, section 4): the core's surface lit by a
/// head light (two-sided), the wireframe's unique edges, the core's defect edges on top, a picked point and the
/// wind-axes triad. The window and the offscreen self-test use these same pipelines and formats. Shaders are compiled
/// from source at run time: the Metal Toolchain is not installed (section 2).
@MainActor
final class ViewportRenderer {
    struct Options: Equatable {
        var wireframe = false
        var defects = true
        /// The clear colour, sRGB components 0…1 (the window's background in the app).
        var background = SIMD4<Double>(0.93, 0.93, 0.93, 1)
        /// Pixels per point, for the triad and the marker.
        var scale = 1.0
    }

    static let surfaceColor = SIMD4<Float>(0.70, 0.74, 0.80, 1)
    static let wireColor = SIMD4<Float>(0.12, 0.12, 0.15, 1)
    static let markerColor = SIMD4<Float>(1.0, 0.80, 0.0, 1)
    /// The domain box's edges (app-domain.md, section 5).
    static let domainColor = SIMD4<Float>(0.0, 0.62, 0.66, 1)
    /// A kept mesh's wall edges (app-meshing.md, section 4.5).
    static let meshWallColor = SIMD4<Float>(0.62, 0.36, 0.08, 1)

    /// Line segments in wind axes on the GPU (the domain box): drawn without the placement matrix.
    struct LineBuffers {
        let positions: MTLBuffer
        let indices: MTLBuffer
        let count: Int
    }
    /// X, Y, Z in the triad and its legend.
    static let axisColors: [SIMD4<Float>] = [SIMD4(0.85, 0.15, 0.15, 1), SIMD4(0.1, 0.6, 0.15, 1), SIMD4(0.15, 0.35, 0.9, 1)]
    static let triadSize = 64.0
    static let triadMargin = 8.0

    static func defectColor(_ kind: Float) -> SIMD4<Float> {
        switch Int(kind.rounded()) {
        case DefectKind.open.rawValue: return SIMD4(0.90, 0.10, 0.10, 1)
        case DefectKind.nonManifold.rawValue: return SIMD4(1.00, 0.55, 0.00, 1)
        default: return SIMD4(0.85, 0.10, 0.85, 1)
        }
    }

    private struct SurfaceUniforms {
        var modelViewProjection: simd_float4x4
        var normalMatrix: simd_float4x4
        var color: SIMD4<Float>
        /// xyz: towards the light (the camera), w: ambient share.
        var light: SIMD4<Float>
    }

    private struct LineUniforms {
        var modelViewProjection: simd_float4x4
        var color: SIMD4<Float>
        /// x: 1 for per-vertex colours, y: point size in pixels.
        var options: SIMD4<Float>
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct SurfaceUniforms { float4x4 modelViewProjection; float4x4 normalMatrix; float4 color; float4 light; };
    struct SurfaceOut { float4 position [[position]]; float3 normal; };

    vertex SurfaceOut surface_vertex(uint vid [[vertex_id]],
                                     const device packed_float3 *positions [[buffer(0)]],
                                     const device packed_float3 *normals [[buffer(1)]],
                                     constant SurfaceUniforms &u [[buffer(2)]]) {
        SurfaceOut o;
        o.position = u.modelViewProjection * float4(float3(positions[vid]), 1.0);
        o.normal = (u.normalMatrix * float4(float3(normals[vid]), 0.0)).xyz;
        return o;
    }

    fragment float4 surface_fragment(SurfaceOut in [[stage_in]], constant SurfaceUniforms &u [[buffer(2)]]) {
        float len = length(in.normal);
        float3 n = len > 1e-12 ? in.normal / len : u.light.xyz;
        float shade = u.light.w + (1.0 - u.light.w) * abs(dot(n, u.light.xyz));
        return float4(u.color.rgb * shade, 1.0);
    }

    struct LineUniforms { float4x4 modelViewProjection; float4 color; float4 options; };
    struct LineOut { float4 position [[position]]; float4 color; float size [[point_size]]; };

    vertex LineOut line_vertex(uint vid [[vertex_id]],
                               const device packed_float3 *positions [[buffer(0)]],
                               const device float4 *colors [[buffer(1)]],
                               constant LineUniforms &u [[buffer(2)]]) {
        LineOut o;
        o.position = u.modelViewProjection * float4(float3(positions[vid]), 1.0);
        o.color = u.options.x > 0.5 ? colors[vid] : u.color;
        o.size = u.options.y;
        return o;
    }

    fragment float4 line_fragment(LineOut in [[stage_in]]) { return in.color; }

    // A run's wall coloured by one field (app-results.md, section 3.6): the map coordinate t is interpolated, then
    // clamped and looked up per fragment; a fragment whose value flag is below 0.999 takes the no-value colour.
    struct FieldUniforms { float4x4 modelViewProjection; float4 light; float4 options; float4 noValue; };
    struct FieldOut { float4 position [[position]]; float3 normal; float t; float flag; };

    vertex FieldOut field_vertex(uint vid [[vertex_id]],
                                 const device packed_float3 *positions [[buffer(0)]],
                                 const device packed_float3 *normals [[buffer(1)]],
                                 constant FieldUniforms &u [[buffer(2)]],
                                 const device float *coordinates [[buffer(3)]],
                                 const device float *flags [[buffer(4)]]) {
        FieldOut o;
        o.position = u.modelViewProjection * float4(float3(positions[vid]), 1.0);
        o.normal = float3(normals[vid]);
        o.t = coordinates[vid];
        o.flag = flags[vid];
        return o;
    }

    fragment float4 field_fragment(FieldOut in [[stage_in]], constant FieldUniforms &u [[buffer(2)]],
                                   const device float4 *table [[buffer(0)]]) {
        float3 color;
        if (in.flag < 0.999) {
            color = u.noValue.rgb;
        } else {
            float last = u.options.y - 1.0;
            float x = clamp(in.t, 0.0, 1.0) * last;
            float i = min(floor(x), last - 1.0);
            color = mix(table[int(i)].rgb, table[int(i) + 1].rgb, x - i);
        }
        if (u.options.x > 0.5) {
            float len = length(in.normal);
            float3 n = len > 1e-12 ? in.normal / len : u.light.xyz;
            color *= u.light.w + (1.0 - u.light.w) * abs(dot(n, u.light.xyz));
        }
        return float4(color, 1.0);
    }
    """

    /// A run's wall on the GPU (wind axes; no placement): built once per opened run.
    struct FieldGeometry {
        let positions: MTLBuffer
        let normals: MTLBuffer
        let indices: MTLBuffer
        let count: Int
        let vertexCount: Int
        /// Triangles (the wall, a slice) or lines (streamlines, P10 step d; drawn unshaded: they have no normals).
        let primitive: MTLPrimitiveType
    }

    /// One field and range as the GPU draws it: the map coordinate and the value flag per vertex.
    struct FieldColors {
        let coordinates: MTLBuffer
        let flags: MTLBuffer
        let vertexCount: Int
    }

    /// Everything the field pipeline draws; owned by the Results view's controller or the self-test and passed into
    /// `draw`, so the shared renderer's model is never touched (app-results.md, section 3.6).
    struct FieldLayer {
        let geometry: FieldGeometry
        let colors: FieldColors
        /// `ColorMap.tableSize` entries, float4 each.
        let table: MTLBuffer
        let shading: Bool
    }

    private struct FieldUniforms {
        var modelViewProjection: simd_float4x4
        /// xyz: towards the light, w: ambient share.
        var light: SIMD4<Float>
        /// x: 1 for shading, y: the table's size.
        var options: SIMD4<Float>
        var noValue: SIMD4<Float>
    }

    /// The ambient share of the shaded field colours (section 3.6: 0.45 + 0.55 |n·l|).
    static let fieldAmbient: Float = 0.45

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let surfacePipeline: MTLRenderPipelineState
    private let linePipeline: MTLRenderPipelineState
    private let fieldPipeline: MTLRenderPipelineState
    private var tables: [ColorMap: MTLBuffer] = [:]
    private var uniform: MTLBuffer?
    private let depthWrite: MTLDepthStencilState
    private let depthReadOnly: MTLDepthStencilState
    private let onTop: MTLDepthStencilState
    private let triadPositions: MTLBuffer
    private let triadColors: MTLBuffer

    private(set) var meshes: ViewMeshes?
    private var surface: (positions: MTLBuffer, normals: MTLBuffer, indices: MTLBuffer, count: Int)?
    private var defects: (positions: MTLBuffer, colors: MTLBuffer, indices: MTLBuffer, count: Int)?
    private var wire: (indices: MTLBuffer, count: Int)?
    private var wireTask: Task<Void, Never>?

    static func makeDefault() throws -> ViewportRenderer {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw ViewportError(description: "This Mac offers no Metal device.")
        }
        return try ViewportRenderer(device: device)
    }

    init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw ViewportError(description: "Metal gave no command queue.") }
        self.queue = queue
        let library = try device.makeLibrary(source: Self.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = ViewportFormats.color
            d.depthAttachmentPixelFormat = ViewportFormats.depth
            d.rasterSampleCount = ViewportFormats.sampleCount
            return try device.makeRenderPipelineState(descriptor: d)
        }
        surfacePipeline = try pipeline("surface_vertex", "surface_fragment")
        linePipeline = try pipeline("line_vertex", "line_fragment")
        fieldPipeline = try pipeline("field_vertex", "field_fragment")
        func depth(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            guard let state = device.makeDepthStencilState(descriptor: d) else {
                throw ViewportError(description: "Metal gave no depth state.")
            }
            return state
        }
        depthWrite = try depth(.less, write: true)
        depthReadOnly = try depth(.lessEqual, write: false)
        onTop = try depth(.always, write: false)
        let axes: [Float] = [0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1]
        let colors = Self.axisColors.flatMap { [$0, $0] }
        guard let p = device.makeBuffer(bytes: axes, length: axes.count * 4, options: .storageModeShared),
              let c = device.makeBuffer(bytes: colors, length: colors.count * 16, options: .storageModeShared) else {
            throw ViewportError(description: "Metal gave no buffer.")
        }
        triadPositions = p
        triadColors = c
    }

    private func buffer<T>(_ array: [T]) -> MTLBuffer? {
        guard !array.isEmpty else { return nil }
        return array.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    /// New meshes get new buffers; the wireframe is built again only when asked for.
    func setMeshes(_ new: ViewMeshes?) {
        guard new !== meshes else { return }
        meshes = new
        surface = nil
        defects = nil
        wire = nil
        wireTask = nil
        guard let new else { return }
        let s = new.surface
        let normals = s.normals.count == s.positions.count ? s.normals : [Float](repeating: 0, count: s.positions.count)
        if let p = buffer(s.positions), let n = buffer(normals), let i = buffer(s.indices) {
            surface = (p, n, i, s.indices.count)
        }
        let d = new.defects
        if d.defectsUsable(kinds: new.defectKinds), let p = buffer(d.positions),
           let c = buffer(new.defectKinds.map(Self.defectColor)), let i = buffer(d.indices) {
            defects = (p, c, i, d.indices.count)
        }
    }

    var wireframeReady: Bool { wire != nil }

    /// A run's wall, slice or streamlines for the field pipeline; nil for an empty mesh. Zero normals where the core has
    /// none (lines carry none).
    func fieldGeometry(_ mesh: RenderMeshData, lines: Bool = false) -> FieldGeometry? {
        let normals = mesh.normals.count == mesh.positions.count ? mesh.normals
            : [Float](repeating: 0, count: mesh.positions.count)
        let per = lines ? 2 : 3
        guard mesh.indices.count >= per, mesh.indices.count % per == 0, let p = buffer(mesh.positions),
              let n = buffer(normals), let i = buffer(mesh.indices) else { return nil }
        return FieldGeometry(positions: p, normals: n, indices: i, count: mesh.indices.count, vertexCount: mesh.vertexCount,
                             primitive: lines ? .line : .triangle)
    }

    /// An object that does not carry the scene's field (section 12.2, item 2): the model colour in every table entry,
    /// a value at every vertex, drawn shaded: never the no-value colour, never a value of the Grey map.
    func uniformTable() -> MTLBuffer? {
        if let table = uniform { return table }
        let colour = Self.surfaceColor
        uniform = buffer([SIMD4<Float>](repeating: colour, count: ColorMap.tableSize))
        return uniform
    }

    func uniformColors(vertexCount: Int) -> FieldColors? {
        guard let t = buffer([Float](repeating: 0, count: vertexCount)),
              let f = buffer([Float](repeating: 1, count: vertexCount)) else { return nil }
        return FieldColors(coordinates: t, flags: f, vertexCount: vertexCount)
    }

    /// A colouring's per-vertex data (`ScalarColoring`); nil for an empty one.
    func fieldColors(_ coloring: ScalarColoring) -> FieldColors? {
        guard let t = buffer(coloring.coordinates), let f = buffer(coloring.flags) else { return nil }
        return FieldColors(coordinates: t, flags: f, vertexCount: coloring.vertexCount)
    }

    /// A map's table on the GPU, made once per map from the same function as the legend (section 3.4).
    func colorTable(_ map: ColorMap) -> MTLBuffer? {
        if let table = tables[map] { return table }
        let entries = map.table().map { SIMD4<Float>(Float($0.x), Float($0.y), Float($0.z), 1) }
        guard let table = buffer(entries) else { return nil }
        tables[map] = table
        return table
    }

    /// GPU buffers for line segments (2 indices each); nil for an empty mesh.
    func lineBuffers(_ mesh: RenderMeshData) -> LineBuffers? {
        guard !mesh.indices.isEmpty, mesh.indices.count % 2 == 0, let p = buffer(mesh.positions),
              let i = buffer(mesh.indices) else { return nil }
        return LineBuffers(positions: p, indices: i, count: mesh.indices.count)
    }

    /// The wireframe's unique edges, built once per model off the main actor (advisor, slice 2).
    func prepareWireframe() async {
        guard wire == nil, let meshes else { return }
        if let wireTask { return await wireTask.value }
        let triangles = meshes.surface.indices
        let task = Task { @MainActor [weak self] in
            let lines = await Task.detached(priority: .userInitiated) { MeshEdges.unique(triangles: triangles) }.value
            guard let self, self.meshes === meshes, let indices = self.buffer(lines) else { return }
            self.wire = (indices, lines.count)
        }
        wireTask = task
        await task.value
    }

    func clearColor(_ options: Options) -> MTLClearColor {
        MTLClearColor(red: options.background.x, green: options.background.y, blue: options.background.z, alpha: 1)
    }

    /// Encodes one frame into a pass of `pixelSize` (the encoder's viewport covers the whole target).
    /// `model: false` leaves the shared model out (the Results view); `fields` are a run's wall, slice and streamlines,
    /// in wind axes.
    func draw(_ encoder: MTLRenderCommandEncoder, pixelSize: SIMD2<Double>, camera: ViewCamera, placement: Placement,
              options: Options, marker: SIMD3<Double>?, box: LineBuffers? = nil, wall: LineBuffers? = nil,
              wallMatrix: simd_double4x4 = matrix_identity_double4x4, model: Bool = true, fields: [FieldLayer] = []) {
        let aspect = pixelSize.x / Swift.max(pixelSize.y, 1)
        let viewProjection = camera.viewProjection(aspect: aspect)
        let mvp = Self.float(viewProjection * placement.matrix)
        for field in fields where field.colors.vertexCount == field.geometry.vertexCount {
            let light = simd_normalize(camera.offsetDirection + 0.6 * camera.up + 0.35 * camera.right)
            let shaded = field.shading && field.geometry.primitive == .triangle
            var u = FieldUniforms(modelViewProjection: Self.float(viewProjection),
                                  light: SIMD4(SIMD3<Float>(light), Self.fieldAmbient),
                                  options: SIMD4(shaded ? 1 : 0, Float(ColorMap.tableSize), 0, 0),
                                  noValue: SIMD4(SIMD3<Float>(ColorMap.noValue), 1))
            encoder.setRenderPipelineState(fieldPipeline)
            encoder.setDepthStencilState(depthWrite)
            encoder.setVertexBuffer(field.geometry.positions, offset: 0, index: 0)
            encoder.setVertexBuffer(field.geometry.normals, offset: 0, index: 1)
            encoder.setVertexBytes(&u, length: MemoryLayout<FieldUniforms>.stride, index: 2)
            encoder.setVertexBuffer(field.colors.coordinates, offset: 0, index: 3)
            encoder.setVertexBuffer(field.colors.flags, offset: 0, index: 4)
            encoder.setFragmentBytes(&u, length: MemoryLayout<FieldUniforms>.stride, index: 2)
            encoder.setFragmentBuffer(field.table, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(type: field.geometry.primitive, indexCount: field.geometry.count,
                                          indexType: .uint32, indexBuffer: field.geometry.indices, indexBufferOffset: 0)
        }
        if model, let s = surface {
            // A head light a little above and to the right of the camera, so faces at equal angles to the view
            // (an isometric cube) still differ.
            let light = simd_normalize(camera.offsetDirection + 0.6 * camera.up + 0.35 * camera.right)
            var u = SurfaceUniforms(modelViewProjection: mvp, normalMatrix: Self.normalMatrix(placement),
                                    color: Self.surfaceColor, light: SIMD4(SIMD3<Float>(light), 0.3))
            encoder.setRenderPipelineState(surfacePipeline)
            encoder.setDepthStencilState(depthWrite)
            encoder.setDepthBias(1, slopeScale: 1, clamp: 0)  // the wireframe wins on the surface
            encoder.setVertexBuffer(s.positions, offset: 0, index: 0)
            encoder.setVertexBuffer(s.normals, offset: 0, index: 1)
            encoder.setVertexBytes(&u, length: MemoryLayout<SurfaceUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&u, length: MemoryLayout<SurfaceUniforms>.stride, index: 2)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: s.count, indexType: .uint32,
                                          indexBuffer: s.indices, indexBufferOffset: 0)
            encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        }
        encoder.setRenderPipelineState(linePipeline)
        if model, options.wireframe, let s = surface, let w = wire {
            encoder.setDepthStencilState(depthReadOnly)
            lines(encoder, positions: s.positions, colors: s.positions, perVertex: false, mvp: mvp, color: Self.wireColor)
            encoder.drawIndexedPrimitives(type: .line, indexCount: w.count, indexType: .uint32, indexBuffer: w.indices,
                                          indexBufferOffset: 0)
        }
        if model, options.defects, let d = defects {
            encoder.setDepthStencilState(onTop)
            lines(encoder, positions: d.positions, colors: d.colors, perVertex: true, mvp: mvp, color: .zero)
            encoder.drawIndexedPrimitives(type: .line, indexCount: d.count, indexType: .uint32, indexBuffer: d.indices,
                                          indexBufferOffset: 0)
        }
        if let box {
            // Wind axes already: the view-projection only, depth-tested against the body.
            encoder.setDepthStencilState(depthReadOnly)
            lines(encoder, positions: box.positions, colors: box.positions, perVertex: false,
                  mvp: Self.float(viewProjection), color: Self.domainColor)
            encoder.drawIndexedPrimitives(type: .line, indexCount: box.count, indexType: .uint32, indexBuffer: box.indices,
                                          indexBufferOffset: 0)
        }
        if let wall {
            // A kept mesh's wall: its mesh's frame, taken to wind axes by W (D-032), on the model's surface, which the
            // depth bias keeps behind it.
            encoder.setDepthStencilState(depthReadOnly)
            lines(encoder, positions: wall.positions, colors: wall.positions, perVertex: false,
                  mvp: Self.float(viewProjection * wallMatrix), color: Self.meshWallColor)
            encoder.drawIndexedPrimitives(type: .line, indexCount: wall.count, indexType: .uint32,
                                          indexBuffer: wall.indices, indexBufferOffset: 0)
        }
        if let marker {
            encoder.setDepthStencilState(onTop)
            var point = [Float(marker.x), Float(marker.y), Float(marker.z)]
            encoder.setVertexBytes(&point, length: 12, index: 0)
            encoder.setVertexBytes(&point, length: 12, index: 1)
            var u = LineUniforms(modelViewProjection: Self.float(viewProjection), color: Self.markerColor,
                                 options: SIMD4(0, Float(9 * options.scale), 0, 0))
            encoder.setVertexBytes(&u, length: MemoryLayout<LineUniforms>.stride, index: 2)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 1)
        }
        // The triad: the view's rotation only, in the bottom-left corner.
        let side = Self.triadSize * options.scale, margin = Self.triadMargin * options.scale
        encoder.setViewport(MTLViewport(originX: margin, originY: pixelSize.y - margin - side, width: side, height: side,
                                        znear: 0, zfar: 1))
        encoder.setDepthStencilState(onTop)
        let r = camera.right, u = camera.up, b = camera.offsetDirection
        let rotation = simd_double4x4(SIMD4(r.x, u.x, b.x, 0), SIMD4(r.y, u.y, b.y, 0), SIMD4(r.z, u.z, b.z, 0),
                                      SIMD4(0, 0, 0, 1))
        let ortho = simd_double4x4(SIMD4(0.8, 0, 0, 0), SIMD4(0, 0.8, 0, 0), SIMD4(0, 0, -0.4, 0), SIMD4(0, 0, 0.5, 1))
        lines(encoder, positions: triadPositions, colors: triadColors, perVertex: true, mvp: Self.float(ortho * rotation),
              color: .zero)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 6)
    }

    private func lines(_ encoder: MTLRenderCommandEncoder, positions: MTLBuffer, colors: MTLBuffer, perVertex: Bool,
                       mvp: simd_float4x4, color: SIMD4<Float>) {
        var u = LineUniforms(modelViewProjection: mvp, color: color, options: SIMD4(perVertex ? 1 : 0, 1, 0, 0))
        encoder.setVertexBuffer(positions, offset: 0, index: 0)
        encoder.setVertexBuffer(colors, offset: 0, index: 1)
        encoder.setVertexBytes(&u, length: MemoryLayout<LineUniforms>.stride, index: 2)
    }

    /// One frame without a window, through the same draw path (section 8).
    func renderImage(width: Int, height: Int, camera: ViewCamera, placement: Placement, options: Options,
                     marker: SIMD3<Double>?, box: LineBuffers? = nil, wall: LineBuffers? = nil,
                     wallMatrix: simd_double4x4 = matrix_identity_double4x4, model: Bool = true,
                     fields: [FieldLayer] = []) throws -> OffscreenImage {
        try OffscreenTarget(device: device, width: width, height: height)
            .render(queue: queue, clear: clearColor(options)) { encoder in
                draw(encoder, pixelSize: SIMD2(Double(width), Double(height)), camera: camera, placement: placement,
                     options: options, marker: marker, box: box, wall: wall, wallMatrix: wallMatrix, model: model,
                     fields: fields)
            }
    }

    static func float(_ m: simd_double4x4) -> simd_float4x4 {
        simd_float4x4(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2),
                      SIMD4<Float>(m.columns.3))
    }

    /// The inverse transpose of the placement's linear part, for normals (identity when it cannot be inverted).
    static func normalMatrix(_ placement: Placement) -> simd_float4x4 {
        let m = placement.matrix
        let linear = simd_double3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                    SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                    SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let det = simd_determinant(linear)
        guard det.isFinite, det != 0 else { return matrix_identity_float4x4 }
        let n = linear.inverse.transpose
        return float(simd_double4x4(SIMD4(n.columns.0, 0), SIMD4(n.columns.1, 0), SIMD4(n.columns.2, 0),
                                    SIMD4(0, 0, 0, 1)))
    }
}

private extension RenderMeshData {
    /// Line segments with a kind per vertex.
    func defectsUsable(kinds: [Float]) -> Bool { vertexCount > 0 && !indices.isEmpty && kinds.count == vertexCount }
}
