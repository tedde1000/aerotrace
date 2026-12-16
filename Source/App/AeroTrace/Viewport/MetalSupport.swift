import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd
import UniformTypeIdentifiers

/// The formats the 3D view draws with; the offscreen self-test uses the same ones, so it checks the window's draw
/// path (`Documentation/reports/app-viewport.md`, section 8).
enum ViewportFormats {
    static let color: MTLPixelFormat = .bgra8Unorm
    static let depth: MTLPixelFormat = .depth32Float
    static let sampleCount = 4
}

struct ViewportError: Error, CustomStringConvertible, LocalizedError {
    let description: String
    var errorDescription: String? { description }
}

/// An image read back from the GPU: BGRA, 8 bits per channel, rows from the top.
struct OffscreenImage {
    let width: Int
    let height: Int
    let bgra: [UInt8]

    /// (r, g, b, a) at a pixel counted from the top-left corner.
    func pixel(_ x: Int, _ y: Int) -> SIMD4<Int> {
        let i = (y * width + x) * 4
        return SIMD4(Int(bgra[i + 2]), Int(bgra[i + 1]), Int(bgra[i]), Int(bgra[i + 3]))
    }

    func isBackground(_ x: Int, _ y: Int, _ background: SIMD4<Int>, tolerance: Int = 6) -> Bool {
        let d = pixel(x, y) &- background
        return abs(d.x) <= tolerance && abs(d.y) <= tolerance && abs(d.z) <= tolerance
    }

    /// Whether every pixel of the (2r+1)² block around (x, y) is covered (or, with `covered: false`, is background).
    func block(_ x: Int, _ y: Int, radius r: Int = 2, covered: Bool, background: SIMD4<Int>) -> Bool {
        for yy in (y - r)...(y + r) {
            for xx in (x - r)...(x + r) {
                guard xx >= 0, yy >= 0, xx < width, yy < height else { return false }
                if isBackground(xx, yy, background) == covered { return false }
            }
        }
        return true
    }

    func coveredFraction(background: SIMD4<Int>) -> Double {
        var count = 0
        for y in 0..<height { for x in 0..<width where !isBackground(x, y, background) { count += 1 } }
        return Double(count) / Double(width * height)
    }

    func borderCovered(background: SIMD4<Int>) -> Bool {
        for x in 0..<width where !isBackground(x, 0, background) || !isBackground(x, height - 1, background) {
            return true
        }
        for y in 0..<height where !isBackground(0, y, background) || !isBackground(width - 1, y, background) {
            return true
        }
        return false
    }

    /// Pixels matching a predicate on (r, g, b).
    func count(where predicate: (SIMD4<Int>) -> Bool) -> Int {
        var count = 0
        for y in 0..<height { for x in 0..<width where predicate(pixel(x, y)) { count += 1 } }
        return count
    }

    func writePNG(to url: URL) throws {
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: Data(bgra) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space, bitmapInfo: info, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ViewportError(description: "the PNG \(url.lastPathComponent) could not be made") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ViewportError(description: "the PNG \(url.lastPathComponent) could not be written")
        }
    }
}

/// A render target without a window: 4× multisampled colour and depth resolved into one texture, read back through
/// a shared buffer.
@MainActor
final class OffscreenTarget {
    let width: Int
    let height: Int
    private let device: MTLDevice
    private let color: MTLTexture
    private let depth: MTLTexture
    private let resolved: MTLTexture

    init(device: MTLDevice, width: Int, height: Int) throws {
        self.device = device
        self.width = width
        self.height = height
        func texture(_ format: MTLPixelFormat, samples: Int, usage: MTLTextureUsage) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                             mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D
            d.sampleCount = samples
            d.storageMode = .private
            d.usage = usage
            guard let t = device.makeTexture(descriptor: d) else {
                throw ViewportError(description: "Metal could not make a \(width)×\(height) texture")
            }
            return t
        }
        color = try texture(ViewportFormats.color, samples: ViewportFormats.sampleCount, usage: .renderTarget)
        depth = try texture(ViewportFormats.depth, samples: ViewportFormats.sampleCount, usage: .renderTarget)
        resolved = try texture(ViewportFormats.color, samples: 1, usage: [.renderTarget, .shaderRead])
    }

    /// One render pass into the target, then the resolved image read back.
    func render(queue: MTLCommandQueue, clear: MTLClearColor,
                encode: (MTLRenderCommandEncoder) throws -> Void) throws -> OffscreenImage {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        let bytesPerRow = width * 4
        guard let buffer = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            throw ViewportError(description: "Metal could not start an offscreen render")
        }
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height),
                                        znear: 0, zfar: 1))
        do { try encode(encoder) } catch {
            encoder.endEncoding()
            throw error
        }
        encoder.endEncoding()
        guard let blit = commands.makeBlitCommandEncoder() else {
            throw ViewportError(description: "Metal could not read the image back")
        }
        blit.copy(from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw ViewportError(description: "the GPU reported: \(error.localizedDescription)") }
        let bytes = [UInt8](UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self),
                                                 count: bytesPerRow * height))
        return OffscreenImage(width: width, height: height, bgra: bytes)
    }
}

/// Step (a) of slice 2: does the staged app get a Metal device without a window, compile shader source at run time
/// (the Metal Toolchain is not installed) and read a multisampled render back? One triangle, a fixed matrix.
@MainActor
enum MetalProbe {
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct ProbeOut { float4 position [[position]]; };
    vertex ProbeOut probe_vertex(uint vid [[vertex_id]], constant float4x4 &m [[buffer(0)]]) {
        const float2 p[3] = { float2(-0.6, -0.5), float2(0.6, -0.5), float2(0.0, 0.7) };
        ProbeOut o;
        o.position = m * float4(p[vid], 0.5, 1.0);
        return o;
    }
    fragment float4 probe_fragment(ProbeOut in [[stage_in]]) { return float4(0.9, 0.3, 0.1, 1.0); }
    """

    static func run(directory: URL) throws -> String {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw ViewportError(description: "no Metal device (MTLCreateSystemDefaultDevice returned nil)")
        }
        let library = try device.makeLibrary(source: source, options: nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library.makeFunction(name: "probe_vertex")
        pipeline.fragmentFunction = library.makeFunction(name: "probe_fragment")
        pipeline.colorAttachments[0].pixelFormat = ViewportFormats.color
        pipeline.depthAttachmentPixelFormat = ViewportFormats.depth
        pipeline.rasterSampleCount = ViewportFormats.sampleCount
        let state = try device.makeRenderPipelineState(descriptor: pipeline)
        guard let queue = device.makeCommandQueue() else { throw ViewportError(description: "no command queue") }
        let (w, h) = (160, 120)
        // Column-major: move the triangle right by 0.2 in clip space.
        var matrix = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0.2, 0, 0, 1))
        let image = try OffscreenTarget(device: device, width: w, height: h)
            .render(queue: queue, clear: MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)) { encoder in
                encoder.setRenderPipelineState(state)
                encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        try image.writePNG(to: directory.appendingPathComponent("viewport-probe.png"))
        let white = SIMD4(255, 255, 255, 255)
        let fraction = image.coveredFraction(background: white)
        // The apex (clip y 0.7) must be near the top of the read-back image, shifted right by the matrix.
        let apexX = Int((0.5 + 0.1) * Double(w)), apexY = Int(0.2 * Double(h))
        guard fraction > 0.15, fraction < 0.4,
              image.block(apexX, apexY, radius: 1, covered: true, background: white),
              image.block(Int(0.4 * Double(w)) - 30, apexY, radius: 1, covered: false, background: white),
              !image.borderCovered(background: white) else {
            throw ViewportError(description: "unexpected image: \(Int(fraction * 100)) % covered")
        }
        return "\(device.name): source compiled, 4× MSAA resolved and read back, \(Int(fraction * 100)) % covered"
    }
}
