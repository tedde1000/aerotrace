import Foundation

/// A model axis as the case names it (`+x` … `-z`).
public enum ModelAxis: String, CaseIterable, Identifiable, Sendable {
    case plusX = "+x", minusX = "-x", plusY = "+y", minusY = "-y", plusZ = "+z", minusZ = "-z"

    public var id: String { rawValue }
    public var label: String { rawValue.uppercased() }

    private var dimension: Int {
        switch self {
        case .plusX, .minusX: return 0
        case .plusY, .minusY: return 1
        case .plusZ, .minusZ: return 2
        }
    }

    public func isPerpendicular(to other: ModelAxis) -> Bool { dimension != other.dimension }

    /// The four axes perpendicular to `other` (all six when `other` is nil): the only pairs the core accepts
    /// (`Documentation/reports/app-geometry.md`, section 5, rule 5).
    public static func choices(perpendicularTo other: ModelAxis?) -> [ModelAxis] {
        guard let other else { return allCases }
        return allCases.filter { $0.isPerpendicular(to: other) }
    }
}

/// The length units a case may state for a file's coordinates. `unitScale` is exactly the unit's definition in metres
/// (section 5, rule 3).
public enum LengthUnit: String, CaseIterable, Identifiable, Sendable {
    case metres, centimetres, millimetres, inches, feet

    public var id: String { rawValue }

    public var metresPerUnit: Double {
        switch self {
        case .metres: return 1
        case .centimetres: return 0.01
        case .millimetres: return 0.001
        case .inches: return 0.0254
        case .feet: return 0.3048
        }
    }

    public var label: String {
        switch self {
        case .metres: return "Metres"
        case .centimetres: return "Centimetres"
        case .millimetres: return "Millimetres"
        case .inches: return "Inches"
        case .feet: return "Feet"
        }
    }

    /// The unit whose definition is exactly `unitScale`, if any.
    public init?(unitScale: Double) {
        guard let unit = Self.allCases.first(where: { $0.metresPerUnit == unitScale }) else { return nil }
        self = unit
    }
}

/// The case's `geometry` section as the core reads it (`aero_case_normalize_json`; section 5).
public struct CaseGeometry: Equatable, Sendable {
    /// Path relative to the project; empty when the case uses no model.
    public var file: String
    public var unitScale: Double
    public var scale: Double
    public var forward: String
    public var up: String
    public var rotationDeg: [Double]
    public var translation: [Double]

    public init(file: String, unitScale: Double = 1, scale: Double = 1, forward: String = "-x", up: String = "+z",
                rotationDeg: [Double] = [0, 0, 0], translation: [Double] = [0, 0, 0]) {
        self.file = file
        self.unitScale = unitScale
        self.scale = scale
        self.forward = forward
        self.up = up
        self.rotationDeg = rotationDeg
        self.translation = translation
    }

    /// From the core's normalised case, where every key is present; nothing is filled in by default.
    public static func parse(normalizedCase: Data) throws -> CaseGeometry {
        let root = try ReportReader(data: normalizedCase, report: "normalised case")
        let g = try root.reader("geometry")
        return CaseGeometry(file: try g.string("file"), unitScale: try g.number("unitScale"), scale: try g.number("scale"),
                            forward: try g.string("forward"), up: try g.string("up"),
                            rotationDeg: try g.vector("rotationDeg"), translation: try g.vector("translation"))
    }

    public var unit: LengthUnit? { LengthUnit(unitScale: unitScale) }
    public var forwardAxis: ModelAxis? { ModelAxis(rawValue: forward) }
    public var upAxis: ModelAxis? { ModelAxis(rawValue: up) }
    public var hasRotationOrTranslation: Bool { rotationDeg.contains { $0 != 0 } || translation.contains { $0 != 0 } }
}

/// Why a stored case could not be changed.
public struct CaseEditError: Error, Equatable, LocalizedError, Sendable {
    public var detail: String
    public init(detail: String) { self.detail = detail }
    public var errorDescription: String? { "The case could not be changed: \(detail)" }
}

/// A change to a case's `geometry` section. Only the keys set here are written; every other key and value of the
/// stored case is kept, unknown keys too (section 5, rule 7).
public struct CaseGeometryChange: Equatable, Sendable {
    public var file: String?
    public var unitScale: Double?
    public var scale: Double?
    public var forward: ModelAxis?
    public var up: ModelAxis?
    /// Components (0 = X, 1 = Y, 2 = Z) of `rotationDeg` and `translation` to set. They are merged into the stored
    /// arrays, so two quick edits of different components never write an old value back (m4-closeout.md, section 2).
    public var rotationDeg: [Int: Double]
    public var translation: [Int: Double]

    public init(file: String? = nil, unitScale: Double? = nil, scale: Double? = nil, forward: ModelAxis? = nil,
                up: ModelAxis? = nil, rotationDeg: [Int: Double] = [:], translation: [Int: Double] = [:]) {
        self.file = file
        self.unitScale = unitScale
        self.scale = scale
        self.forward = forward
        self.up = up
        self.rotationDeg = rotationDeg
        self.translation = translation
    }

    /// The stored case with this change applied, written with AeroTrace's JSON conventions.
    public func apply(to storedCase: Data) throws -> Data {
        try CaseJSONEdit.edit(storedCase, section: "geometry") { geometry in
            if let file { geometry["file"] = .string(file) }
            if let unitScale { geometry["unitScale"] = .number(unitScale) }
            if let scale { geometry["scale"] = .number(scale) }
            if let forward { geometry["forward"] = .string(forward.rawValue) }
            if let up { geometry["up"] = .string(up.rawValue) }
            try CaseJSONEdit.merge(rotationDeg, into: &geometry, key: "rotationDeg")
            try CaseJSONEdit.merge(translation, into: &geometry, key: "translation")
        }
    }
}

/// Key-by-key edits of one section of a stored case (D-024): every other key and value is kept, unknown keys too.
public enum CaseJSONEdit {
    /// The stored case with `body` applied to its object at `section` (created when missing).
    public static func edit(_ storedCase: Data, section: String,
                            _ body: (inout [String: JSONValue]) throws -> Void) throws -> Data {
        let value: JSONValue
        do { value = try JSONDecoder().decode(JSONValue.self, from: storedCase) } catch {
            throw CaseEditError(detail: "case.json is not valid JSON.")
        }
        guard case .object(var root) = value else { throw CaseEditError(detail: "case.json is not a JSON object.") }
        var object: [String: JSONValue] = [:]
        switch root[section] {
        case nil: break
        case .object(let stored)?: object = stored
        default: throw CaseEditError(detail: "\"\(section)\" in case.json is not an object.")
        }
        try body(&object)
        root[section] = .object(object)
        return try AeroJSON.encoder().encode(JSONValue.object(root))
    }

    /// Sets the given components of a stored three-number array; a missing array starts as [0, 0, 0].
    public static func merge(_ components: [Int: Double], into object: inout [String: JSONValue], key: String) throws {
        guard !components.isEmpty else { return }
        var values: [Double] = [0, 0, 0]
        switch object[key] {
        case nil: break
        case .array(let stored)? where stored.count == 3:
            for (i, item) in stored.enumerated() {
                guard case .number(let n) = item else {
                    throw CaseEditError(detail: "\"\(key)\" in case.json is not three numbers.")
                }
                values[i] = n
            }
        default: throw CaseEditError(detail: "\"\(key)\" in case.json is not three numbers.")
        }
        for (index, value) in components {
            guard (0..<3).contains(index) else { throw CaseEditError(detail: "\(key) has no component \(index).") }
            guard value.isFinite else { throw CaseEditError(detail: "\(key) must be finite numbers.") }
            values[index] = value
        }
        object[key] = .array(values.map { .number($0) })
    }
}
