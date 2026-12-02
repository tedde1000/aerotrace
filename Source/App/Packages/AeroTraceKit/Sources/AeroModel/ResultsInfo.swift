import Foundation

/// A range of values as the core reports it (`[minimum, maximum]`).
public struct ValueRange: Equatable, Sendable {
    public var minimum: Double
    public var maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }
}

/// `aero_results_info_json`: what a run's result files hold, as the core reports it
/// (`Documentation/reports/app-results.md`, section 2, fact 1). The fields' ranges cover both grids; a surface
/// colouring takes its range from the surface render mesh instead (fact 2).
public struct ResultsInfo: Equatable, Sendable {
    public struct Field: Equatable, Sendable, Identifiable {
        /// The field's id, e.g. "pressureCoefficient": the name of its array on every render mesh.
        public var id: String
        public var label: String
        /// "Pa", "m/s", "1" (no unit), …
        public var unit: String
        /// scalar, vectorComponent or magnitude.
        public var kind: String
        /// pressure, velocity, vorticity, turbulence, surface, mesh or solver.
        public var group: String
        /// Over both grids; nil when the field has no finite value (the core writes null).
        public var range: ValueRange?
        public var onVolume: Bool
        public var onSurface: Bool
        /// "solver" (written by SU2) or "derived" (computed by the core from SU2's values).
        public var source: String
        /// The core's sentence saying what the field is and how it was converted.
        public var definition: String

        /// The unit for display: the core writes "1" for a number without unit.
        public var unitText: String { unit == "1" ? "no unit" : unit }

        /// The core's group as a title.
        public var groupTitle: String {
            switch group {
            case "pressure": return "Pressure"
            case "velocity": return "Velocity"
            case "vorticity": return "Vorticity"
            case "turbulence": return "Turbulence"
            case "surface": return "Wall"
            case "mesh": return "Mesh"
            case "solver": return "Solver"
            default: return group
            }
        }

        /// Who computed the values, for display.
        public var sourceText: String {
            source == "derived" ? "computed by the core from SU2's values" : "written by SU2"
        }
    }

    public struct Issue: Equatable, Sendable {
        public var severity: String
        public var code: String
        public var message: String
    }

    /// The free stream the core converted SU2's non-dimensional values with.
    public struct FreeStream: Equatable, Sendable {
        public var speed: Double
        public var density: Double
        public var temperature: Double
        public var dynamicPressure: Double
    }

    /// The wall as the core reads it (`aero_results_info_json`'s "surface").
    public struct Surface: Equatable, Sendable {
        public var points: Int
        public var triangles: Int
        public var closed: Bool
        public var components: Int
    }

    public var points: Int
    public var cells: Int
    /// The results' bounds over both files (wind axes, metres): the volume's when there is one.
    public var boundsMin: [Double]
    public var boundsMax: [Double]
    public var hasVolume: Bool
    public var hasSurface: Bool
    public var physics: String
    public var freeStream: FreeStream?
    public var surface: Surface?
    public var issues: [Issue]
    public var fields: [Field]

    /// The fields on the wall, in the core's order.
    public var surfaceFields: [Field] { fields.filter(\.onSurface) }

    public func field(_ id: String) -> Field? { fields.first { $0.id == id } }

    public static func parse(_ data: Data) throws -> ResultsInfo {
        let report = "results info"
        let root = try ReportReader(data: data, report: report)
        let files = try root.reader("files")
        var freeStream: FreeStream?
        if case .object? = root.value("freeStream") {
            let f = try root.reader("freeStream")
            freeStream = FreeStream(speed: try f.number("speed"), density: try f.number("density"),
                                    temperature: try f.number("temperature"),
                                    dynamicPressure: try f.number("dynamicPressure"))
        }
        var surface: Surface?
        if case .object? = root.value("surface") {
            let s = try root.reader("surface")
            surface = Surface(points: try s.count("points"), triangles: try s.count("triangles"), closed: try s.bool("closed"),
                              components: try s.count("components"))
        }
        var issues: [Issue] = []
        if case .array(let items)? = root.value("issues") {
            issues = try items.enumerated().map { index, item in
                let r = try ReportReader(item, report: report, prefix: "issues[\(index)].")
                return Issue(severity: try r.string("severity"), code: try r.string("code"), message: try r.string("message"))
            }
        }
        guard case .array(let items)? = root.value("fields") else {
            throw CoreReportError(report: report, detail: "\"fields\" is missing")
        }
        let fields = try items.enumerated().map { index, item -> Field in
            let r = try ReportReader(item, report: report, prefix: "fields[\(index)].")
            var range: ValueRange?
            switch r.value("range") {
            case .null?: range = nil
            default:
                let pair = try r.vector("range", count: 2)
                range = ValueRange(minimum: pair[0], maximum: pair[1])
            }
            return Field(id: try r.string("id"), label: try r.string("label"), unit: try r.string("unit"),
                         kind: try r.string("kind"), group: try r.string("group"), range: range,
                         onVolume: try r.bool("onVolume"), onSurface: try r.bool("onSurface"),
                         source: try r.string("source"), definition: try r.string("definition"))
        }
        let bounds = try root.reader("bounds")
        return ResultsInfo(points: try root.count("points"), cells: try root.count("cells"),
                           boundsMin: try bounds.vector("min"), boundsMax: try bounds.vector("max"),
                           hasVolume: try files.bool("volume"), hasSurface: try files.bool("surface"),
                           physics: try root.string("physics"), freeStream: freeStream, surface: surface, issues: issues,
                           fields: fields)
    }
}

/// `aero_results_probe_json` (`app-results.md`, section 12.1, fact 3): every volume field interpolated at a point that
/// lies in the flow volume, and the nearest mesh node's own values in any case.
public struct ProbeResult: Equatable, Sendable {
    public var inside: Bool
    public var interpolated: Bool
    /// By field id; NaN where the core wrote null.
    public var values: [String: Double]
    public var nearestDistance: Double?
    public var nearestIndex: Int?
    public var nearestPosition: [Double]?
    public var nearestValues: [String: Double]

    public static func parse(_ data: Data) throws -> ProbeResult {
        let report = "probe"
        let root = try ReportReader(data: data, report: report)
        func values(_ value: JSONValue?, _ path: String) throws -> [String: Double] {
            guard case .object(let object)? = value else { return [:] }
            var result: [String: Double] = [:]
            for (key, item) in object {
                switch item {
                case .number(let n): result[key] = n
                case .null: result[key] = .nan
                default: throw CoreReportError(report: report, detail: "\"\(path).\(key)\" is not a number or null")
                }
            }
            return result
        }
        var probe = ProbeResult(inside: try root.bool("inside"), interpolated: try root.bool("interpolated"),
                                values: try values(root.value("values"), "values"), nearestDistance: nil,
                                nearestIndex: nil, nearestPosition: nil, nearestValues: [:])
        if case .object? = root.value("nearestNode") {
            let node = try root.reader("nearestNode")
            probe.nearestDistance = try node.number("distance")
            probe.nearestIndex = try node.count("index")
            probe.nearestPosition = try node.vector("position")
            probe.nearestValues = try values(node.value("values"), "nearestNode.values")
        }
        return probe
    }
}
