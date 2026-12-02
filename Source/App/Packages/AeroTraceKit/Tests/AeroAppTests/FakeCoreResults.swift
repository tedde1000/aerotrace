import AeroModel
import Foundation
@testable import AeroApp

// The core's results calls for the Results section's tests (app-results.md, section 5): a wall of two triangles with
// two surface fields (one with a vertex without a value) and a volume-only field.

extension FakeCore {
    static let resultsInfo = #"{"points":10,"cells":20,"bounds":{"min":[0,0,0],"max":[1,1,0]},"fields":[{"id":"pressureCoefficient","label":"Pressure coefficient","unit":"1","kind":"scalar","group":"pressure","range":[-1.0,1.0],"onVolume":true,"onSurface":true,"source":"solver","definition":"Cp."},{"id":"velocityX","label":"Velocity x (wind axes)","unit":"m/s","kind":"vectorComponent","group":"velocity","range":[0.0,31.0],"onVolume":true,"onSurface":true,"source":"solver","definition":"Vx."},{"id":"qCriterion","label":"Q-criterion","unit":"1/s^2","kind":"scalar","group":"vorticity","range":[-5.0,5.0],"onVolume":true,"onSurface":false,"source":"derived","definition":"Q."}],"files":{"volume":true,"surface":true},"physics":"inviscid","freeStream":{"speed":30.0,"density":1.225,"temperature":288.15,"dynamicPressure":551.25,"pressureScale":1102.5},"surface":{"points":4,"triangles":2,"closed":false,"components":1},"issues":[{"severity":"info","code":"inviscid","message":"Inviscid (Euler) solution: no boundary layer, no friction, no separation."}]}"#

    /// A folder whose name contains "broken" fails like a truncated file; "slow" waits for the gate; "surfaceonly" has
    /// no volume (the info says so and no handle is kept).
    static func results(_ runDirectory: URL, gate: Gate?, counter: CallCounter? = nil) throws -> ResultsSurfaceOutput {
        let name = runDirectory.lastPathComponent
        if name.contains("broken") { throw FakeCoreError(message: "format error: flow.vtu: unexpected end of file") }
        if name.contains("slow") { gate?.wait() }
        let surface = RenderMeshData(positions: [0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0],
                                     normals: [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], indices: [0, 1, 2, 0, 2, 3],
                                     bounds: [0, 1, 0, 1, 0, 0])
        let fields = [ResultsField(id: "pressureCoefficient", values: [-0.5, 0.25, 0.75, 1], minimum: -0.5, maximum: 1),
                      ResultsField(id: "velocityX", values: [10, 20, 30, .nan], minimum: 10, maximum: 30)]
        let surfaceOnly = name.contains("surfaceonly")
        let info = surfaceOnly ? resultsInfo.replacingOccurrences(of: #""files":{"volume":true"#, with: #""files":{"volume":false"#)
            : resultsInfo
        return ResultsSurfaceOutput(info: Data(info.utf8), surface: surface, fields: fields, raycaster: PlaneRaycaster(),
                                    volume: surfaceOnly ? nil : FakeVolume(counter: counter, gate: gate))
    }
}

/// The kept handle of a fake run: a slice is one triangle carrying Cp and the volume-only Q; a plane beyond 100 m
/// misses the volume (an empty mesh); a plane at x = 42 waits for the gate. Its release is counted.
final class FakeVolume: ResultsVolume, @unchecked Sendable {
    let counter: CallCounter?
    let gate: Gate?

    init(counter: CallCounter?, gate: Gate?) {
        self.counter = counter
        self.gate = gate
    }

    deinit { counter?.add("volumeReleased") }

    func slice(origin: SIMD3<Double>, normal: SIMD3<Double>) throws -> SceneMesh {
        counter?.add("slice")
        if origin.x == 42 { gate?.wait() }
        if origin.x > 100 || origin.y > 100 || origin.z > 100 {
            return SceneMesh(mesh: RenderMeshData(positions: [], normals: [], indices: [], bounds: [0, 0, 0, 0, 0, 0]),
                             primitive: .triangles,
                             fields: [ResultsField(id: "pressureCoefficient", values: [], minimum: 0, maximum: 0),
                                      ResultsField(id: "qCriterion", values: [], minimum: 0, maximum: 0)],
                             raycaster: nil)
        }
        let mesh = RenderMeshData(positions: [0, 0, 0, 2, 0, 0, 0, 0, 2], normals: [0, 1, 0, 0, 1, 0, 0, 1, 0],
                                  indices: [0, 1, 2], bounds: [0, 2, 0, 0, 0, 2])
        return SceneMesh(mesh: mesh, primitive: .triangles,
                         fields: [ResultsField(id: "pressureCoefficient", values: [-2, 0, 3], minimum: -2, maximum: 3),
                                  ResultsField(id: "qCriterion", values: [-5, 0, 5], minimum: -5, maximum: 5)],
                         raycaster: FixedRaycaster(distance: 1))
    }

    /// Two segments carrying Cp (−3 … 4) and Q; the options must be the direction only. Counted.
    func streamlines(optionsJSON: String?) throws -> SceneMesh {
        counter?.add("streamlines " + (optionsJSON ?? "null"))
        let mesh = RenderMeshData(positions: [-1, 0, 0, 0, 0, 0, 1, 0, 0], normals: [], indices: [0, 1, 1, 2],
                                  bounds: [-1, 1, 0, 0, 0, 0])
        return SceneMesh(mesh: mesh, primitive: .lines,
                         fields: [ResultsField(id: "pressureCoefficient", values: [-3, 0, 4], minimum: -3, maximum: 4),
                                  ResultsField(id: "qCriterion", values: [1, 2, 3], minimum: 1, maximum: 3)],
                         raycaster: nil)
    }

    /// Inside within 100 m of the origin: Cp = x and Q = 2x there; beyond, not inside, the nearest node still given.
    func probe(point: SIMD3<Double>) throws -> Data {
        counter?.add("probe")
        let node = #""nearestNode":{"distance":0.1,"index":7,"position":[\#(point.x),\#(point.y),\#(point.z)],"values":{"pressureCoefficient":0.5}}"#
        if abs(point.x) > 100 { return Data(#"{"inside":false,"values":{},"interpolated":false,\#(node)}"#.utf8) }
        return Data(#"{"inside":true,"values":{"pressureCoefficient":\#(point.x),"qCriterion":\#(2 * point.x)},"interpolated":true,\#(node)}"#.utf8)
    }
}

/// A hit a fixed distance along any ray (the fake slice), on its first triangle's second corner.
struct FixedRaycaster: SurfaceRaycaster {
    let distance: Double
    func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> SurfaceHit? {
        SurfaceHit(distance: distance, vertices: SIMD3(0, 1, 2), weights: SIMD3(0, 1, 0))
    }
}
