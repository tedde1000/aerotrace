import Foundation

/// The six values a mesh preset fixes (`case.cpp` `resolve_presets`): sizes relative to the reference length.
public struct MeshPresetValues: Equatable, Sendable {
    public var surfaceSize: Double
    public var minSize: Double
    public var farSize: Double
    public var growthRate: Double
    public var curvatureElements: Int
    public var wakeSize: Double

    public init(surfaceSize: Double, minSize: Double, farSize: Double, growthRate: Double, curvatureElements: Int,
                wakeSize: Double) {
        self.surfaceSize = surfaceSize
        self.minSize = minSize
        self.farSize = farSize
        self.growthRate = growthRate
        self.curvatureElements = curvatureElements
        self.wakeSize = wakeSize
    }

    public func value(_ number: MeshNumber) -> Double {
        switch number {
        case .surfaceSize: return surfaceSize
        case .farSize: return farSize
        case .growthRate: return growthRate
        case .wakeSize: return wakeSize
        }
    }

    public mutating func set(_ number: MeshNumber, _ value: Double) {
        switch number {
        case .surfaceSize: surfaceSize = value
        case .farSize: farSize = value
        case .growthRate: growthRate = value
        case .wakeSize: wakeSize = value
        }
    }
}

/// One of the core's mesh presets (`aero_capabilities_json`, `meshPresets`).
public struct MeshPreset: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var description: String
    public var values: MeshPresetValues
}

/// What the core offers for meshing (`aero_capabilities_json`; `app-meshing.md`, section 4.1).
public struct MeshCapabilities: Equatable, Sendable {
    public static let customPreset = "custom"

    public var presets: [MeshPreset]
    public var surfaceRemeshing: Bool
    public var boundaryLayers: Bool
    public var curvatureRefinement: Bool

    public static func parse(capabilities: Data) throws -> MeshCapabilities {
        let root = try ReportReader(data: capabilities, report: "capabilities")
        guard case .array(let items)? = root.value("meshPresets"), !items.isEmpty else {
            throw CoreReportError(report: "capabilities", detail: "\"meshPresets\" is missing or empty")
        }
        let presets = try items.enumerated().map { index, item -> MeshPreset in
            let r = try ReportReader(item, report: "capabilities", prefix: "meshPresets[\(index)].")
            let v = try r.reader("values")
            return MeshPreset(id: try r.string("id"), label: try r.string("label"),
                              description: try r.string("description"),
                              values: MeshPresetValues(surfaceSize: try v.number("surfaceSize"),
                                                       minSize: try v.number("minSize"), farSize: try v.number("farSize"),
                                                       growthRate: try v.number("growthRate"),
                                                       curvatureElements: try v.count("curvatureElements"),
                                                       wakeSize: try v.number("wakeSize")))
        }
        return MeshCapabilities(presets: presets, surfaceRemeshing: try root.bool("surfaceRemeshing"),
                                boundaryLayers: try root.bool("boundaryLayers"),
                                curvatureRefinement: try root.bool("curvatureRefinement"))
    }
}

/// The four preset-fixed numbers the Mesh group shows. `minSize` and `curvatureElements` are not shown: the core's
/// meshing plan lists both as unused by the tested recipe (`mesh_plan.cpp`; `app-meshing.md`, section 4.1).
public enum MeshNumber: String, CaseIterable, Identifiable, Sendable {
    case surfaceSize, farSize, growthRate, wakeSize
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .surfaceSize: return "Surface size"
        case .farSize: return "Far-field size"
        case .growthRate: return "Growth rate"
        case .wakeSize: return "Wake size"
        }
    }

    /// What the number is measured in, as the core defines it (`case.hpp`).
    public var unit: String {
        switch self {
        case .surfaceSize, .farSize, .wakeSize: return "× reference length"
        case .growthRate: return "ratio of neighbouring cells"
        }
    }
}

/// The case's `mesh` section as the core reads it (normalised: presets resolved, every key present).
public struct CaseMeshSettings: Equatable, Sendable {
    public var preset: String
    /// The values in effect, whether a preset fixed them or the case holds them (`custom`).
    public var values: MeshPresetValues
    public var wakeEnabled: Bool
    /// Multiples of the body's X extent.
    public var wakeLength: Double
    public var optimize: Bool
    public var remeshSurface: Bool

    public init(preset: String, values: MeshPresetValues, wakeEnabled: Bool, wakeLength: Double, optimize: Bool,
                remeshSurface: Bool) {
        self.preset = preset
        self.values = values
        self.wakeEnabled = wakeEnabled
        self.wakeLength = wakeLength
        self.optimize = optimize
        self.remeshSurface = remeshSurface
    }

    public static func parse(normalizedCase: Data) throws -> CaseMeshSettings {
        let m = try ReportReader(data: normalizedCase, report: "normalised case").reader("mesh")
        let w = try m.reader("wake")
        return CaseMeshSettings(
            preset: try m.string("preset"),
            values: MeshPresetValues(surfaceSize: try m.number("surfaceSize"), minSize: try m.number("minSize"),
                                     farSize: try m.number("farSize"), growthRate: try m.number("growthRate"),
                                     curvatureElements: try m.count("curvatureElements"), wakeSize: try w.number("size")),
            wakeEnabled: try w.bool("enabled"), wakeLength: try w.number("length"), optimize: try m.bool("optimize"),
            remeshSurface: try m.bool("remeshSurface"))
    }

    public var isCustom: Bool { preset == MeshCapabilities.customPreset }
}

/// A change to a case's `mesh` section, merged key by key (D-024): every other key, unknown ones too, is kept.
public enum CaseMeshChange: Equatable, Sendable {
    /// A preset and the six values it fixes, so the file says what is in effect.
    case preset(id: String, values: MeshPresetValues)
    /// Preset-fixed numbers edited: the preset becomes `custom` and all six values in effect are written with the
    /// edits, so nothing else changes (`resolve_presets` ignores stored values under a named preset).
    case numbers([MeshNumber: Double], inEffect: MeshPresetValues)
    case wake(enabled: Bool?, length: Double?)
    case flags(optimize: Bool?, remeshSurface: Bool?)

    public func apply(to storedCase: Data) throws -> Data {
        try CaseJSONEdit.edit(storedCase, section: "mesh") { mesh in
            switch self {
            case .preset(let id, let values):
                mesh["preset"] = .string(id)
                try Self.write(values, into: &mesh)
            case .numbers(let edits, let inEffect):
                var values = inEffect
                for (number, value) in edits {
                    guard value.isFinite else { throw CaseEditError(detail: "\(number.label) must be a number.") }
                    values.set(number, value)
                }
                mesh["preset"] = .string(MeshCapabilities.customPreset)
                try Self.write(values, into: &mesh)
            case .wake(let enabled, let length):
                if let length, !length.isFinite { throw CaseEditError(detail: "The wake length must be a number.") }
                try Self.editWake(&mesh) { wake in
                    if let enabled { wake["enabled"] = .bool(enabled) }
                    if let length { wake["length"] = .number(length) }
                }
            case .flags(let optimize, let remeshSurface):
                if let optimize { mesh["optimize"] = .bool(optimize) }
                if let remeshSurface { mesh["remeshSurface"] = .bool(remeshSurface) }
            }
        }
    }

    private static func write(_ values: MeshPresetValues, into mesh: inout [String: JSONValue]) throws {
        for number in [values.surfaceSize, values.minSize, values.farSize, values.growthRate, values.wakeSize]
            where !number.isFinite {
            throw CaseEditError(detail: "Mesh sizes must be numbers.")
        }
        mesh["surfaceSize"] = .number(values.surfaceSize)
        mesh["minSize"] = .number(values.minSize)
        mesh["farSize"] = .number(values.farSize)
        mesh["growthRate"] = .number(values.growthRate)
        mesh["curvatureElements"] = .number(Double(values.curvatureElements))
        try editWake(&mesh) { $0["size"] = .number(values.wakeSize) }
    }

    private static func editWake(_ mesh: inout [String: JSONValue],
                                 _ body: (inout [String: JSONValue]) -> Void) throws {
        var wake: [String: JSONValue] = [:]
        switch mesh["wake"] {
        case nil: break
        case .object(let stored)?: wake = stored
        default: throw CaseEditError(detail: "\"mesh.wake\" in case.json is not an object.")
        }
        body(&wake)
        mesh["wake"] = .object(wake)
    }
}

/// `aero_meshing_estimate_json`: the core's rough prediction before meshing.
public struct MeshEstimate: Equatable, Sendable {
    public var surfaceTriangles: Int
    public var cells: Int
    public var nodes: Int
    public var memoryMB: Double
    public var meshSeconds: Double
    public var solveSecondsPerIteration: Double
    /// The core's word for how far to trust it ("rough").
    public var confidence: String

    public static func parse(_ data: Data) throws -> MeshEstimate {
        let r = try ReportReader(data: data, report: "mesh estimate")
        return MeshEstimate(surfaceTriangles: try r.count("surfaceTriangles"), cells: try r.count("cells"),
                            nodes: try r.count("nodes"), memoryMB: try r.number("memoryMB"),
                            meshSeconds: try r.number("meshSeconds"),
                            solveSecondsPerIteration: try r.number("solveSecondsPerIteration"),
                            confidence: try r.string("confidence"))
    }
}

/// `aero_meshing_report_json`, as written into a kept mesh's `mesh-report.json` (`app-meshing.md`, section 4.5).
public struct MeshReport: Equatable, Sendable {
    public struct Quality: Equatable, Sendable {
        public var measure: String
        /// Null in the core's report when the mesh has no cells (`mesh_report.cpp`).
        public var minimum: Double?
        public var mean: Double?
        public var maximum: Double?
        public var histogramEdges: [Double]
        public var histogramCounts: [Int]
        public var poorCells: Int
        public var poorThreshold: Double
        public var invertedCells: Int
    }

    /// The wall's volume check: each value is null in the core's report when it could not be computed, e.g. without
    /// `surface.enclosedVolume` in `mesh-inputs.json` (`judge_wall`, `mesh_report.cpp`).
    public struct Wall: Equatable, Sendable {
        /// Inside the mesh's `wall` marker.
        public var enclosedVolume: Double?
        /// Inside the surface given to the mesher.
        public var expectedVolume: Double?
        public var relativeDifference: Double?
    }

    public struct CellTypeCount: Equatable, Sendable {
        public var type: String
        public var count: Int
    }

    public struct Issue: Equatable, Sendable {
        public var severity: String
        public var code: String
        public var message: String
    }

    public var ok: Bool
    public var verdict: String
    public var nodes: Int
    public var cells: Int
    /// Sorted by type name.
    public var cellTypes: [CellTypeCount]
    public var quality: Quality?
    public var wall: Wall?
    public var issues: [Issue]

    public var isUnusable: Bool { verdict == "unusable" }

    public static func parse(_ data: Data) throws -> MeshReport {
        let r = try ReportReader(data: data, report: "mesh report")
        var types: [CellTypeCount] = []
        if case .object(let object)? = r.value("cellTypes") {
            let t = try ReportReader(r.value("cellTypes"), report: "mesh report", prefix: "cellTypes.")
            types = try object.keys.sorted().map { CellTypeCount(type: $0, count: try t.count($0)) }
        }
        var quality: Quality?
        if case .object? = r.value("quality") {
            let q = try r.reader("quality")
            let h = try q.reader("histogram")
            guard case .array(let edges)? = h.value("edges"), case .array(let counts)? = h.value("counts"),
                  edges.count == counts.count + 1 else {
                throw CoreReportError(report: "mesh report", detail: "quality.histogram needs one more edge than counts")
            }
            quality = Quality(
                measure: try q.string("measure"), minimum: try q.numberOrNull("minimum"), mean: try q.numberOrNull("mean"),
                maximum: try q.numberOrNull("maximum"),
                histogramEdges: try edges.map { item in
                    guard case .number(let v) = item, v.isFinite else {
                        throw CoreReportError(report: "mesh report", detail: "quality.histogram.edges must be numbers")
                    }
                    return v
                },
                histogramCounts: try counts.map { item in
                    guard case .number(let v) = item, v >= 0, v == v.rounded() else {
                        throw CoreReportError(report: "mesh report", detail: "quality.histogram.counts must be counts")
                    }
                    return Int(v)
                },
                poorCells: try q.count("poorCells"), poorThreshold: try q.number("poorThreshold"),
                invertedCells: try q.count("invertedCells"))
        }
        var wall: Wall?
        if case .object? = r.value("wall") {
            let w = try r.reader("wall")
            wall = Wall(enclosedVolume: try w.numberOrNull("enclosedVolume"),
                        expectedVolume: try w.numberOrNull("expectedVolume"),
                        relativeDifference: try w.numberOrNull("relativeDifference"))
        }
        var issues: [Issue] = []
        if case .array(let items)? = r.value("issues") {
            issues = try items.enumerated().map { index, item in
                let i = try ReportReader(item, report: "mesh report", prefix: "issues[\(index)].")
                return Issue(severity: try i.string("severity"), code: try i.string("code"),
                             message: try i.string("message"))
            }
        }
        return MeshReport(ok: try r.bool("ok"), verdict: try r.string("verdict"), nodes: try r.count("nodes"),
                          cells: try r.count("cells"), cellTypes: types, quality: quality, wall: wall, issues: issues)
    }
}
