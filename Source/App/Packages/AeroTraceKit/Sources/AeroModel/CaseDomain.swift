import Foundation

/// The case's `domain` section as the core reads it (`Documentation/reports/app-domain.md`, section 3). Distances are
/// multiples of the body's largest extent.
public struct CaseDomain: Equatable, Sendable {
    public var kind: String
    public var upstream: Double
    public var downstream: Double
    public var lateral: Double
    public var vertical: Double

    public init(kind: String = "freeAir", upstream: Double = 5, downstream: Double = 10, lateral: Double = 5,
                vertical: Double = 5) {
        self.kind = kind
        self.upstream = upstream
        self.downstream = downstream
        self.lateral = lateral
        self.vertical = vertical
    }

    /// From the core's normalised case, where every key is present.
    public static func parse(normalizedCase: Data) throws -> CaseDomain {
        let d = try ReportReader(data: normalizedCase, report: "normalised case").reader("domain")
        return CaseDomain(kind: try d.string("kind"), upstream: try d.number("upstream"),
                          downstream: try d.number("downstream"), lateral: try d.number("lateral"),
                          vertical: try d.number("vertical"))
    }

    public func value(_ distance: DomainDistance) -> Double {
        switch distance {
        case .upstream: return upstream
        case .downstream: return downstream
        case .lateral: return lateral
        case .vertical: return vertical
        }
    }
}

/// The four box distances, as the case names them.
public enum DomainDistance: String, CaseIterable, Identifiable, Sendable {
    case upstream, downstream, lateral, vertical
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .upstream: return "Upstream"
        case .downstream: return "Downstream"
        case .lateral: return "Lateral (each side)"
        case .vertical: return "Vertical (above and below)"
        }
    }
}

public enum ReferenceMode: String, CaseIterable, Identifiable, Sendable {
    case auto, manual
    public var id: String { rawValue }
    public var label: String { self == .auto ? "Auto (from the placed model)" : "Manual" }
}

public enum ReferenceAreaKind: String, CaseIterable, Identifiable, Sendable {
    case planform, frontal
    public var id: String { rawValue }
    public var label: String {
        self == .planform ? "Planform (projected on the model's X-Y)" : "Frontal (projected on the model's Y-Z)"
    }
}

/// The case's `reference` section as the core reads it.
public struct CaseReference: Equatable, Sendable {
    public var mode: String
    public var areaKind: String
    public var length: Double
    public var area: Double
    public var momentOrigin: [Double]

    public init(mode: String, areaKind: String, length: Double, area: Double, momentOrigin: [Double]) {
        self.mode = mode
        self.areaKind = areaKind
        self.length = length
        self.area = area
        self.momentOrigin = momentOrigin
    }

    public static func parse(normalizedCase: Data) throws -> CaseReference {
        let r = try ReportReader(data: normalizedCase, report: "normalised case").reader("reference")
        return CaseReference(mode: try r.string("mode"), areaKind: try r.string("areaKind"), length: try r.number("length"),
                             area: try r.number("area"), momentOrigin: try r.vector("momentOrigin"))
    }

    public var referenceMode: ReferenceMode? { ReferenceMode(rawValue: mode) }
    public var referenceAreaKind: ReferenceAreaKind? { ReferenceAreaKind(rawValue: areaKind) }

    /// Whether the case holds `report`'s reference values, by the tolerance the core applies at solver preparation
    /// (D-025): `|a − b| ≤ 1e-9 · max(|a|, |b|, L)`.
    public func holds(_ reference: DomainReport.Reference) -> Bool {
        let scale = reference.length
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-9 * max(abs(a), abs(b), abs(scale)) }
        return same(length, reference.length) && same(area, reference.area) && momentOrigin.count == 3
            && reference.momentOrigin.count == 3 && (0..<3).allSatisfy { same(momentOrigin[$0], reference.momentOrigin[$0]) }
    }
}

/// `aero_domain_json` as the core returns it: the body, the far-field box (metres, wind axes), the reference values
/// in effect, the projected areas and the blockage.
public struct DomainReport: Equatable, Sendable {
    public struct Reference: Equatable, Sendable {
        public var length: Double
        public var area: Double
        public var areaKind: String
        public var momentOrigin: [Double]
    }

    public var bodySize: [Double]
    public var largestExtent: Double
    public var boxMin: [Double]
    public var boxMax: [Double]
    public var boxSize: [Double]
    public var reference: Reference
    public var frontalArea: Double
    public var planformArea: Double
    /// Frontal area over the box's cross-section (0…1).
    public var blockage: Double

    public static func parse(_ data: Data) throws -> DomainReport {
        let root = try ReportReader(data: data, report: "domain report")
        let body = try root.reader("body"), box = try root.reader("box"), ref = try root.reader("reference")
        return DomainReport(bodySize: try body.vector("size"), largestExtent: try body.number("largestExtent"),
                            boxMin: try box.vector("min"), boxMax: try box.vector("max"), boxSize: try box.vector("size"),
                            reference: Reference(length: try ref.number("length"), area: try ref.number("area"),
                                                 areaKind: try ref.string("areaKind"),
                                                 momentOrigin: try ref.vector("momentOrigin")),
                            frontalArea: try root.number("frontalArea"), planformArea: try root.number("planformArea"),
                            blockage: try root.number("blockage"))
    }
}

/// A change to a case's `domain` section, merged key by key (D-024).
public struct CaseDomainChange: Equatable, Sendable {
    public var distances: [DomainDistance: Double]

    public init(_ distance: DomainDistance, _ value: Double) { distances = [distance: value] }
    public init(distances: [DomainDistance: Double]) { self.distances = distances }

    public func apply(to storedCase: Data) throws -> Data {
        try CaseJSONEdit.edit(storedCase, section: "domain") { domain in
            for (distance, value) in distances {
                guard value.isFinite else { throw CaseEditError(detail: "The \(distance.rawValue) distance must be a number.") }
                domain[distance.rawValue] = .number(value)
            }
        }
    }
}

/// A change to a case's `reference` section, merged key by key (D-024).
public struct CaseReferenceChange: Equatable, Sendable {
    public var mode: ReferenceMode?
    public var areaKind: ReferenceAreaKind?
    public var length: Double?
    public var area: Double?
    /// Components (0 = X, 1 = Y, 2 = Z) of `momentOrigin` to set.
    public var momentOrigin: [Int: Double]

    public init(mode: ReferenceMode? = nil, areaKind: ReferenceAreaKind? = nil, length: Double? = nil,
                area: Double? = nil, momentOrigin: [Int: Double] = [:]) {
        self.mode = mode
        self.areaKind = areaKind
        self.length = length
        self.area = area
        self.momentOrigin = momentOrigin
    }

    public func apply(to storedCase: Data) throws -> Data {
        try CaseJSONEdit.edit(storedCase, section: "reference") { reference in
            if let mode { reference["mode"] = .string(mode.rawValue) }
            if let areaKind { reference["areaKind"] = .string(areaKind.rawValue) }
            for (key, value) in [("length", length), ("area", area)] {
                guard let value else { continue }
                guard value.isFinite else { throw CaseEditError(detail: "The reference \(key) must be a number.") }
                reference[key] = .number(value)
            }
            try CaseJSONEdit.merge(momentOrigin, into: &reference, key: "momentOrigin")
        }
    }

    /// In auto mode: the change that makes the case hold the core's derived values (D-025), or nil when it already
    /// does by the core's tolerance, so a JSON round trip never causes another write.
    public static func autoValues(report: DomainReport, current: CaseReference) -> CaseReferenceChange? {
        guard current.referenceMode == .auto, report.reference.momentOrigin.count == 3,
              !current.holds(report.reference) else { return nil }
        let o = report.reference.momentOrigin
        return CaseReferenceChange(length: report.reference.length, area: report.reference.area,
                                   momentOrigin: [0: o[0], 1: o[1], 2: o[2]])
    }
}
