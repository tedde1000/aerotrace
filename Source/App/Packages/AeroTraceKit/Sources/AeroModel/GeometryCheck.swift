import Foundation

/// A core report the app could not read: a key missing or of the wrong type. Nothing is filled in by default
/// (`Documentation/reports/app-geometry.md`, section 4, rule 4).
public struct CoreReportError: Error, Equatable, LocalizedError, Sendable {
    public var report: String
    public var detail: String
    public var errorDescription: String? { "The core's \(report) could not be read: \(detail)" }
}

/// Strict access to one JSON object of a core report.
struct ReportReader {
    let object: [String: JSONValue]
    let report: String
    let prefix: String

    init(_ value: JSONValue?, report: String, prefix: String = "") throws {
        guard case .object(let object)? = value else {
            throw CoreReportError(report: report, detail: prefix.isEmpty ? "not a JSON object" : "\(prefix) is not an object")
        }
        self.object = object
        self.report = report
        self.prefix = prefix
    }

    init(data: Data, report: String) throws {
        let value: JSONValue
        do { value = try JSONDecoder().decode(JSONValue.self, from: data) } catch {
            throw CoreReportError(report: report, detail: "not JSON")
        }
        try self.init(value, report: report)
    }

    private func fail(_ key: String, _ what: String) -> CoreReportError {
        CoreReportError(report: report, detail: "\"\(prefix)\(key)\" is missing or not \(what)")
    }

    func value(_ key: String) -> JSONValue? { object[key] }

    func number(_ key: String) throws -> Double {
        guard case .number(let value)? = object[key], value.isFinite else { throw fail(key, "a number") }
        return value
    }

    /// A number the core writes as null when it has none (a mesh without cells, a volume it could not compute).
    func numberOrNull(_ key: String) throws -> Double? {
        switch object[key] {
        case .null?: return nil
        case .number(let value)? where value.isFinite: return value
        default: throw fail(key, "a number or null")
        }
    }

    func count(_ key: String) throws -> Int {
        let value = try number(key)
        guard value >= 0, value == value.rounded(), value < 9e15 else { throw fail(key, "a whole number") }
        return Int(value)
    }

    func bool(_ key: String) throws -> Bool {
        guard case .bool(let value)? = object[key] else { throw fail(key, "true or false") }
        return value
    }

    func string(_ key: String) throws -> String {
        guard case .string(let value)? = object[key] else { throw fail(key, "a string") }
        return value
    }

    func vector(_ key: String, count: Int = 3) throws -> [Double] {
        guard case .array(let items)? = object[key], items.count == count else { throw fail(key, "\(count) numbers") }
        return try items.map { item in
            guard case .number(let value) = item, value.isFinite else { throw fail(key, "\(count) numbers") }
            return value
        }
    }

    func reader(_ key: String) throws -> ReportReader {
        try ReportReader(object[key], report: report, prefix: prefix + key + ".")
    }
}

/// One issue of the core's geometry validation, as reported.
public struct GeometryIssue: Equatable, Sendable {
    public var severity: String
    public var code: String
    public var path: String
    public var message: String
}

/// The core's check of one model: `aero_geometry_info_json` and `aero_geometry_validate_json`, as reported, in file
/// units (`Documentation/reports/app-geometry.md`, sections 2 and 4).
public struct GeometryCheck: Equatable, Sendable {
    // aero_geometry_info_json
    public var format: String
    public var vertices: Int
    public var triangles: Int
    public var boundsMin: [Double]
    public var boundsMax: [Double]
    public var size: [Double]
    public var surfaceArea: Double
    public var components: Int
    public var weldTolerance: Double
    public var weldMerged: Int
    // aero_geometry_validate_json
    public var watertight: Bool
    public var meshable: Bool
    public var orientation: String
    public var openEdges: Int
    public var nonManifoldEdges: Int
    public var inconsistentEdges: Int
    public var degenerateTriangles: Int
    public var duplicateTriangles: Int
    public var enclosedVolume: Double
    /// The core's count, or nil while it reports `selfIntersections: null` (it always does: they are not detected).
    public var selfIntersections: Int?
    public var issues: [GeometryIssue]

    public static func parse(info: Data, validation: Data) throws -> GeometryCheck {
        let i = try ReportReader(data: info, report: "geometry information")
        let bounds = try i.reader("bounds")
        let weld = try i.reader("weld")
        let v = try ReportReader(data: validation, report: "geometry validation")
        guard case .array(let issueValues)? = v.value("issues") else {
            throw CoreReportError(report: "geometry validation", detail: "\"issues\" is missing or not an array")
        }
        let issues = try issueValues.enumerated().map { index, value in
            let r = try ReportReader(value, report: "geometry validation", prefix: "issues[\(index)].")
            return GeometryIssue(severity: try r.string("severity"), code: try r.string("code"), path: try r.string("path"),
                                 message: try r.string("message"))
        }
        let selfIntersections: Int?
        switch v.value("selfIntersections") {
        case .null?: selfIntersections = nil
        case .number?: selfIntersections = try v.count("selfIntersections")
        default:
            throw CoreReportError(report: "geometry validation", detail: "\"selfIntersections\" is missing")
        }
        return GeometryCheck(
            format: try i.string("format"), vertices: try i.count("vertices"), triangles: try i.count("triangles"),
            boundsMin: try bounds.vector("min"), boundsMax: try bounds.vector("max"), size: try i.vector("size"),
            surfaceArea: try i.number("surfaceArea"), components: try i.count("components"),
            weldTolerance: try weld.number("tolerance"), weldMerged: try weld.count("mergedWithinTolerance"),
            watertight: try v.bool("watertight"), meshable: try v.bool("meshable"),
            orientation: try v.string("orientation"), openEdges: try v.count("openEdges"),
            nonManifoldEdges: try v.count("nonManifoldEdges"), inconsistentEdges: try v.count("inconsistentEdges"),
            degenerateTriangles: try v.count("degenerateTriangles"), duplicateTriangles: try v.count("duplicateTriangles"),
            enclosedVolume: try v.number("enclosedVolume"), selfIntersections: selfIntersections, issues: issues)
    }
}

/// A geometry format the core reads (`aero_capabilities_json`, `geometryFormats`).
public struct GeometryFormat: Equatable, Sendable {
    /// Lowercase, without the dot.
    public var fileExtension: String
    public var name: String

    public static func parse(capabilities: Data) throws -> [GeometryFormat] {
        let root = try ReportReader(data: capabilities, report: "capabilities")
        guard case .array(let items)? = root.value("geometryFormats"), !items.isEmpty else {
            throw CoreReportError(report: "capabilities", detail: "\"geometryFormats\" is missing or empty")
        }
        return try items.enumerated().map { index, item in
            let r = try ReportReader(item, report: "capabilities", prefix: "geometryFormats[\(index)].")
            return GeometryFormat(fileExtension: try r.string("extension").lowercased(), name: try r.string("name"))
        }
    }
}
