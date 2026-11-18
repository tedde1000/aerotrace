import AeroModel
import Foundation
import simd
@testable import AeroApp

struct FakeCoreError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Counts calls across copies of the fake core.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func add(_ name: String) { lock.lock(); counts[name, default: 0] += 1; lock.unlock() }
    func count(_ name: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[name, default: 0] }
}

extension FakeCore {
    /// Like the core: parallel forward and up axes are an error at `case.geometry.up`; otherwise `otherwise`.
    static func validated(_ caseJSON: Data, otherwise: String) throws -> Data {
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid JSON: not an object")
        }
        var forward = "-x", up = "+z"  // the core's defaults
        if case .object(let geometry)? = root["geometry"] {
            if case .string(let value)? = geometry["forward"] { forward = value }
            if case .string(let value)? = geometry["up"] { up = value }
        }
        if forward.last == up.last {
            return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"axis_conflict","path":"case.geometry.up","message":"Forward and up must be two different, perpendicular model axes."}]}"#.utf8)
        }
        return Data(otherwise.utf8)
    }

    /// The case with the core's geometry defaults for missing keys, like `aero_case_normalize_json`.
    static func normalized(_ caseJSON: Data) throws -> Data {
        guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid case: not an object")
        }
        var geometry: [String: JSONValue] = [:]
        if case .object(let stored)? = root["geometry"] { geometry = stored }
        let defaults: [String: JSONValue] = [
            "file": .string(""), "unitScale": .number(1), "forward": .string("-x"), "up": .string("+z"),
            "rotationDeg": .array([.number(0), .number(0), .number(0)]),
            "translation": .array([.number(0), .number(0), .number(0)]), "scale": .number(1),
        ]
        for (key, value) in defaults where geometry[key] == nil { geometry[key] = value }
        root["geometry"] = .object(geometry)
        return try JSONEncoder().encode(JSONValue.object(root))
    }

    /// The captured cube reports: "open" in the file's text gives the open cube, "broken" a load failure. Placed
    /// bounds are the 10-unit cube times the case's unitScale and scale.
    static func check(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput {
        let text = try String(contentsOf: file, encoding: .utf8)
        if text.contains("broken") { throw FakeCoreError(message: "format error: no triangles could be read") }
        var placed: [String: PlacedBounds] = [:]
        for item in cases {
            guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: item.json) else { continue }
            var factor = 1.0
            if case .object(let geometry)? = root["geometry"] {
                if case .number(let unit)? = geometry["unitScale"] { factor *= unit }
                if case .number(let scale)? = geometry["scale"] { factor *= scale }
            }
            placed[item.id] = factor > 0 ? PlacedBounds(bounds: [0, 10 * factor, 0, 10 * factor, 0, 10 * factor])
                                         : PlacedBounds(failure: "invalid case: scale")
        }
        return GeometryCoreOutput(info: Data(Fixtures.cubeInfo.utf8),
                                  validation: Data((text.contains("open") ? Fixtures.openCubeValidation
                                                                          : Fixtures.cubeValidation).utf8),
                                  placed: placed)
    }
}

/// Holds a fake core call until the test opens it.
final class Gate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    func wait() { semaphore.wait() }
    func open() { semaphore.signal() }
}

/// Hits the file-coordinate plane x = 0 when the ray goes towards it.
struct PlaneRaycaster: SurfaceRaycaster {
    func raycast(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> Double? {
        guard direction.x != 0 else { return nil }
        let t = -origin.x / direction.x
        return t > 0 ? t : nil
    }
}

extension FakeCore {
    /// The 10-unit cube as the view's meshes; zmax is the file's byte count, so tests can tell files apart; "open"
    /// adds one open defect edge, "broken" fails, "slow" waits for the gate.
    static func meshes(file: URL, gate: Gate?) throws -> ViewMeshes {
        let text = try String(contentsOf: file, encoding: .utf8)
        if text.contains("broken") { throw FakeCoreError(message: "format error: no triangles could be read") }
        if text.contains("slow") { gate?.wait() }
        let l: Float = 10
        let v: [Float] = [0, 0, 0, l, 0, 0, l, l, 0, 0, l, 0, 0, 0, l, l, 0, l, l, l, l, 0, l, l]
        let quads: [[UInt32]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
        let indices = quads.flatMap { q in [q[0], q[1], q[2], q[0], q[2], q[3]] }
        let surface = RenderMeshData(positions: v, normals: v.map { _ in 0 }, indices: indices,
                                     bounds: [0, 10, 0, 10, 0, Double(text.utf8.count)])
        let open = text.contains("open")
        let defects = RenderMeshData(positions: open ? [0, 0, 0, 10, 0, 0] : [], normals: [], indices: open ? [0, 1] : [],
                                     bounds: [0, 10, 0, 0, 0, 0])
        return ViewMeshes(surface: surface, defects: defects, defectKinds: open ? [1, 1] : [], raycaster: PlaneRaycaster())
    }

    /// unitScale × scale on the diagonal, the translation in the last column (column-major); "noplacement" in the
    /// case fails.
    static func placement(_ caseJSON: Data) throws -> [Double] {
        if String(decoding: caseJSON, as: UTF8.self).contains("noplacement") {
            throw FakeCoreError(message: "invalid case: placement")
        }
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid JSON: not an object")
        }
        var s = 1.0
        var t: [Double] = [0, 0, 0]
        if case .object(let geometry)? = root["geometry"] {
            if case .number(let unit)? = geometry["unitScale"] { s *= unit }
            if case .number(let scale)? = geometry["scale"] { s *= scale }
            if case .array(let items)? = geometry["translation"], items.count == 3 {
                for (i, item) in items.enumerated() { if case .number(let n) = item { t[i] = n } }
            }
        }
        return [s, 0, 0, 0, 0, s, 0, 0, 0, 0, s, 0, t[0], t[1], t[2], 1]
    }
}
