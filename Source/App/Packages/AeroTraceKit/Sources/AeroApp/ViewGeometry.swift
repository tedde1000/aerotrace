import AeroServices
import Foundation
import simd

// The 3D view's data and camera (`Documentation/reports/app-viewport.md`, sections 3, 5 and 7). Everything drawn
// comes from the core: positions, normals, indices, defect edges and the placement matrix. What is computed here is
// display only: the camera, the wireframe's unique edges and the bounds used to frame the model.

/// Axis-aligned bounds in wind axes (metres), for framing the view only; sizes shown as numbers stay the core's.
public struct PlacedBox: Equatable, Sendable {
    public var min: SIMD3<Double>
    public var max: SIMD3<Double>

    public init(min: SIMD3<Double>, max: SIMD3<Double>) {
        self.min = min
        self.max = max
    }

    public var center: SIMD3<Double> { (min + max) / 2 }
    /// Half the diagonal: the radius of a sphere around the box.
    public var radius: Double { simd_length(max - min) / 2 }
}

/// The core's placement (`aero_case_placement_matrix`): file coordinates to wind axes in metres.
public struct Placement: Equatable, Sendable {
    public let matrix: simd_double4x4

    public static let identity = Placement(matrix: matrix_identity_double4x4)

    public init(matrix: simd_double4x4) { self.matrix = matrix }

    /// From the core's 16 numbers, column-major; nil unless there are 16 finite numbers.
    public init?(columnMajor m: [Double]) {
        guard m.count == 16, m.allSatisfy(\.isFinite) else { return nil }
        matrix = simd_double4x4(SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15]))
    }

    /// Whether a point can be taken back into file coordinates (a scale of 0 cannot).
    public var isInvertible: Bool {
        let d = simd_determinant(matrix)
        return d.isFinite && d != 0
    }

    /// File coordinates to wind axes.
    public func place(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let r = matrix * SIMD4(p, 1)
        return SIMD3(r.x, r.y, r.z) / r.w
    }

    /// Wind axes to file coordinates.
    public func unplace(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let r = matrix.inverse * SIMD4(p, 1)
        return SIMD3(r.x, r.y, r.z) / r.w
    }

    /// A direction from wind axes to file coordinates (not normalised).
    public func unplaceDirection(_ d: SIMD3<Double>) -> SIMD3<Double> {
        let r = matrix.inverse * SIMD4(d, 0)
        return SIMD3(r.x, r.y, r.z)
    }

    /// The box around the 8 placed corners of file bounds given as xmin, xmax, ymin, ymax, zmin, zmax (the core's
    /// layout); nil for anything else.
    public func placedBox(fileBounds b: [Double]) -> PlacedBox? {
        guard b.count == 6, b.allSatisfy(\.isFinite) else { return nil }
        var low = SIMD3(repeating: Double.infinity), high = SIMD3(repeating: -Double.infinity)
        for x in [b[0], b[1]] {
            for y in [b[2], b[3]] {
                for z in [b[4], b[5]] {
                    let p = place(SIMD3(x, y, z))
                    low = simd_min(low, p)
                    high = simd_max(high, p)
                }
            }
        }
        return PlacedBox(min: low, max: high)
    }
}

/// A turntable camera around a target in wind axes (X downstream, Y starboard, Z up): yaw about Z, pitch limited
/// to ±89°, perspective with a 35° vertical field of view, Metal's depth range 0…1 (section 5).
public struct ViewCamera: Equatable, Sendable {
    public static let verticalFieldOfView = 35.0 * Double.pi / 180
    public static let pitchLimit = 89.0 * Double.pi / 180
    /// Zoom limits, in multiples of the model's radius.
    public static let closest = 0.02
    public static let farthest = 200.0

    public enum StandardView: String, CaseIterable, Identifiable, Sendable {
        /// Camera upstream on −X, looking downstream: starboard (+Y) appears on the left.
        case front
        /// Camera on +Y (starboard), looking to port.
        case side
        /// Camera above on +Z, the nose (−X) up the screen.
        case top
        /// Camera upstream, to starboard and above.
        case isometric

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .front: return "Front"
            case .side: return "Side"
            case .top: return "Top"
            case .isometric: return "Isometric"
            }
        }

        /// The direction from the target to the camera as yaw (from +X towards +Y) and pitch.
        var angles: (yaw: Double, pitch: Double) {
            switch self {
            case .front: return (Double.pi, 0)
            case .side: return (Double.pi / 2, 0)
            case .top: return (0, ViewCamera.pitchLimit)
            case .isometric: return (3 * Double.pi / 4, atan(1 / 2.squareRoot()))
            }
        }
    }

    public var target: SIMD3<Double>
    public var distance: Double
    public var yaw: Double
    public var pitch: Double
    /// The model's bounding sphere: frames the fit, sets the clip planes and the zoom limits.
    public var sceneCenter: SIMD3<Double>
    public var sceneRadius: Double

    /// Framed on a box from a standard view.
    public init(box: PlacedBox, view: StandardView = .isometric, aspect: Double) {
        target = box.center
        distance = 1
        (yaw, pitch) = view.angles
        sceneCenter = box.center
        sceneRadius = Swift.max(box.radius, 1e-12)
        fit(aspect: aspect)
    }

    /// From the target to the camera, unit length.
    public var offsetDirection: SIMD3<Double> {
        SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch))
    }

    public var eye: SIMD3<Double> { target + distance * offsetDirection }
    public var forward: SIMD3<Double> { -offsetDirection }
    /// Screen right; never degenerate because the pitch stays within ±89°.
    public var right: SIMD3<Double> { simd_normalize(simd_cross(forward, SIMD3(0, 0, 1))) }
    public var up: SIMD3<Double> { simd_cross(right, forward) }

    /// Frames the bounding sphere so it fits the narrower field of view, with 5 % to spare.
    public mutating func fit(aspect: Double) {
        target = sceneCenter
        let halfVertical = Self.verticalFieldOfView / 2
        let halfHorizontal = atan(tan(halfVertical) * Swift.max(aspect, 1e-6))
        distance = sceneRadius / sin(Swift.min(halfVertical, halfHorizontal)) * 1.05
    }

    /// Fits a new box and keeps the direction (used when the placement changes).
    public mutating func refit(box: PlacedBox, aspect: Double) {
        sceneCenter = box.center
        sceneRadius = Swift.max(box.radius, 1e-12)
        fit(aspect: aspect)
    }

    public mutating func show(_ view: StandardView, aspect: Double) {
        (yaw, pitch) = view.angles
        fit(aspect: aspect)
    }

    /// Drag by (dx, dy) points, y up: right turns the model to the right, up tilts its near side up.
    public mutating func orbit(dx: Double, dy: Double) {
        yaw -= dx * 0.01
        pitch = Swift.min(Swift.max(pitch - dy * 0.01, -Self.pitchLimit), Self.pitchLimit)
    }

    /// Drag by (dx, dy) points, y up, in a view `viewHeight` points high: the model follows the pointer.
    public mutating func pan(dx: Double, dy: Double, viewHeight: Double) {
        let perPoint = 2 * distance * tan(Self.verticalFieldOfView / 2) / Swift.max(viewHeight, 1)
        target -= (right * dx + up * dy) * perPoint
    }

    /// Distance × factor, kept between `closest` and `farthest` times the model's radius.
    public mutating func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        distance = Swift.min(Swift.max(distance * factor, sceneRadius * Self.closest), sceneRadius * Self.farthest)
    }

    /// Display only: a box the clip planes must also cover while the view frames the model (a slice or streamlines
    /// reach the domain's boundaries; app-results.md, section 12.2, item 4).
    public var clipBox: PlacedBox? = nil

    /// Near and far planes around the bounding sphere (and the clip box) as seen from the eye.
    public var clipPlanes: (near: Double, far: Double) {
        let d = simd_distance(eye, sceneCenter)
        var far = d + sceneRadius * 1.05, nearest = d - sceneRadius * 1.05
        if let box = clipBox {
            let e = simd_distance(eye, box.center)
            far = Swift.max(far, e + box.radius * 1.05)
            nearest = Swift.min(nearest, e - box.radius * 1.05)
        }
        return (Swift.max(nearest, far * 1e-4), far)
    }

    /// World to view space (right-handed, the camera looks along −z).
    public var viewMatrix: simd_double4x4 {
        let r = right, u = up, b = offsetDirection, e = eye
        return simd_double4x4(SIMD4(r.x, u.x, b.x, 0), SIMD4(r.y, u.y, b.y, 0), SIMD4(r.z, u.z, b.z, 0),
                              SIMD4(-simd_dot(r, e), -simd_dot(u, e), -simd_dot(b, e), 1))
    }

    /// Perspective for Metal: depth 0 at the near plane, 1 at the far plane.
    public static func projection(aspect: Double, near: Double, far: Double) -> simd_double4x4 {
        let ys = 1 / tan(verticalFieldOfView / 2)
        let xs = ys / aspect
        let zs = far / (near - far)
        return simd_double4x4(SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, zs, -1), SIMD4(0, 0, zs * near, 0))
    }

    public func viewProjection(aspect: Double) -> simd_double4x4 {
        let (near, far) = clipPlanes
        return Self.projection(aspect: aspect, near: near, far: far) * viewMatrix
    }

    /// A point in wind axes to a pixel position counted from the top-left corner, plus its depth (0…1); nil behind
    /// the camera.
    public func project(_ p: SIMD3<Double>, width: Double, height: Double) -> SIMD3<Double>? {
        let clip = viewProjection(aspect: width / height) * SIMD4(p, 1)
        guard clip.w > 0 else { return nil }
        let ndc = SIMD3(clip.x, clip.y, clip.z) / clip.w
        return SIMD3((ndc.x + 1) / 2 * width, (1 - ndc.y) / 2 * height, ndc.z)
    }

    /// The ray from the eye through a point of the view in normalised device coordinates (x right, y up, −1…1).
    public func ray(ndc: SIMD2<Double>, aspect: Double) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        let t = tan(Self.verticalFieldOfView / 2)
        return (eye, simd_normalize(forward + right * (ndc.x * t * aspect) + up * (ndc.y * t)))
    }
}

/// The wireframe's lines: each edge of a triangle list once, as index pairs (display only, from the core's
/// triangles).
public enum MeshEdges {
    public static func unique(triangles indices: [UInt32]) -> [UInt32] {
        var seen = Set<UInt64>(minimumCapacity: indices.count)
        var lines: [UInt32] = []
        lines.reserveCapacity(indices.count * 2)
        func add(_ a: UInt32, _ b: UInt32) {
            let (low, high) = a < b ? (a, b) : (b, a)
            guard low != high, seen.insert(UInt64(low) << 32 | UInt64(high)).inserted else { return }
            lines.append(low)
            lines.append(high)
        }
        var i = 0
        while i + 2 < indices.count {
            add(indices[i], indices[i + 1])
            add(indices[i + 1], indices[i + 2])
            add(indices[i + 2], indices[i])
            i += 3
        }
        return lines
    }
}

/// A render mesh copied out of the core (`aero_render_mesh_get_view`), in file coordinates.
public struct RenderMeshData: Equatable, Sendable {
    /// x, y, z per vertex.
    public var positions: [Float]
    /// Unit normals, x, y, z per vertex; empty for lines.
    public var normals: [Float]
    /// 3 per triangle or 2 per line.
    public var indices: [UInt32]
    /// xmin, xmax, ymin, ymax, zmin, zmax.
    public var bounds: [Double]

    public init(positions: [Float], normals: [Float], indices: [UInt32], bounds: [Double]) {
        self.positions = positions
        self.normals = normals
        self.indices = indices
        self.bounds = bounds
    }

    public var vertexCount: Int { positions.count / 3 }
}

/// The core's defect kinds (`aero_geometry_defect_edges`, field `defectKind`).
public enum DefectKind: Int, CaseIterable, Identifiable, Sendable {
    case open = 1, nonManifold = 2, inconsistent = 3

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .open: return "Open edges"
        case .nonManifold: return "Non-manifold edges"
        case .inconsistent: return "Inconsistently oriented edges"
        }
    }
}

/// The core's nearest hit along a ray (`aero_render_mesh_raycast`): the distance along the normalised direction, the
/// hit triangle's three vertex indices and the barycentric weights of the hit point (`app-results.md`, section 3.2).
public struct SurfaceHit: Equatable, Sendable {
    public var distance: Double
    public var vertices: SIMD3<UInt32>
    public var weights: SIMD3<Double>

    public init(distance: Double, vertices: SIMD3<UInt32>, weights: SIMD3<Double>) {
        self.distance = distance
        self.vertices = vertices
        self.weights = weights
    }

    /// A per-vertex value at the hit, interpolated with the core's weights; nil when a corner has no finite value or
    /// lies outside `values`.
    public func interpolate(_ values: [Float]) -> Double? {
        var sum = 0.0
        for k in 0..<3 {
            let i = Int(vertices[k])
            guard i < values.count, values[i].isFinite else { return nil }
            sum += weights[k] * Double(values[i])
        }
        return sum
    }
}

/// The core's nearest hit along a ray on a surface it keeps.
public protocol SurfaceRaycaster: Sendable {
    /// In the surface's coordinates (file coordinates for a model, wind axes for a run's wall); nil for no hit.
    func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> SurfaceHit?
}

extension SurfaceRaycaster {
    /// The distance along the normalised direction, or nil for no hit.
    public func raycast(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> Double? {
        try hit(origin: origin, direction: direction)?.distance
    }
}

/// What the view draws for one model, loaded once per file (section 3).
public final class ViewMeshes: Sendable {
    public let surface: RenderMeshData
    /// Line segments, 2 indices each.
    public let defects: RenderMeshData
    /// `defectKind` per defect vertex.
    public let defectKinds: [Float]
    /// The kinds present, for the legend.
    public let kindsPresent: [DefectKind]
    public let raycaster: (any SurfaceRaycaster)?

    public init(surface: RenderMeshData, defects: RenderMeshData, defectKinds: [Float],
                raycaster: (any SurfaceRaycaster)?) {
        self.surface = surface
        self.defects = defects
        self.defectKinds = defectKinds
        let present = Set(defectKinds.map { Int($0.rounded()) })
        kindsPresent = DefectKind.allCases.filter { present.contains($0.rawValue) }
        self.raycaster = raycaster
    }
}

/// A model file as the view loaded it: a changed size or date loads it again; a case edit does not.
public struct ViewMeshKey: Hashable, Sendable {
    public var relativePath: String
    public var bytes: Int64?
    public var modified: Date?

    public init(file: ModelFile) {
        relativePath = file.relativePath
        bytes = file.bytes
        modified = file.modified
    }
}

public enum ViewMeshState: Sendable {
    /// No view: why (no model, still checking, unreadable, no triangles).
    case placeholder(String)
    case loading
    case loaded(ViewMeshes)
    case failed(String)
}

/// How the view places the selected model.
public enum ViewPlacement: Equatable, Sendable {
    /// With a case's matrix.
    case byCase(id: String, name: String, Placement)
    /// No case uses the model: file coordinates, shown as such.
    case fileCoordinates
    /// The core gave no matrix for the case.
    case unavailable(caseName: String, reason: String)

    public var placement: Placement? {
        switch self {
        case .byCase(_, _, let p): return p
        case .fileCoordinates: return .identity
        case .unavailable: return nil
        }
    }
}

public enum PickResult: Equatable, Sendable {
    /// The core's hit, placed in wind axes (metres), or in file coordinates when no case uses the model.
    case hit(SIMD3<Double>)
    case miss
    case failed(String)
}
