import Foundation

/// One event of `aero_meshing_parse_output`: `{"kind":"progress|info|warning|error","message","fraction"}`
/// (`aerocore.h`; `Documentation/reports/app-meshing.md`, section 4.4 step 4).
public struct MeshingEvent: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable { case progress, info, warning, error }

    public var kind: Kind
    public var message: String
    /// The core's fraction of the whole run (0.1 … 0.9); set for progress events only.
    public var fraction: Double?

    public init(kind: Kind, message: String, fraction: Double? = nil) {
        self.kind = kind
        self.message = message
        self.fraction = fraction
    }

    /// `{"events":[…]}` as the core returns it; a progress event needs a fraction in 0…1.
    public static func parse(_ data: Data) throws -> [MeshingEvent] {
        let report = "meshing output"
        let root = try ReportReader(data: data, report: report)
        guard case .array(let items)? = root.value("events") else {
            throw CoreReportError(report: report, detail: "\"events\" is missing or not a list")
        }
        return try items.enumerated().map { index, item in
            let e = try ReportReader(item, report: report, prefix: "events[\(index)].")
            let name = try e.string("kind")
            guard let kind = Kind(rawValue: name) else {
                throw CoreReportError(report: report, detail: "events[\(index)].kind \"\(name)\" is not known")
            }
            var fraction: Double?
            if kind == .progress {
                let value = try e.number("fraction")
                guard (0...1).contains(value) else {
                    throw CoreReportError(report: report, detail: "events[\(index)].fraction \(value) is outside 0…1")
                }
                fraction = value
            }
            return MeshingEvent(kind: kind, message: try e.string("message"), fraction: fraction)
        }
    }
}

/// What the Mesh group shows while Gmsh runs, folded from the core's events: the fraction and stage of the last
/// progress event (nil, an indeterminate bar, until the first), every warning and error in order.
public struct MeshingProgress: Equatable, Sendable {
    public var fraction: Double?
    public var stage: String?
    public var warnings: [String] = []
    public var errors: [String] = []

    public init() {}

    public mutating func apply(_ events: [MeshingEvent]) {
        for event in events {
            switch event.kind {
            case .progress:
                fraction = event.fraction
                stage = event.message
            case .warning: warnings.append(event.message)
            case .error: errors.append(event.message)
            case .info: break
            }
        }
    }
}

/// An engine's capture log read as it grows. Bytes are split at newlines before decoding, so a UTF-8 character is
/// never cut; the unfinished last line waits for the next read. The last `tailLimit` lines are kept for display.
public struct LogLines: Sendable {
    public let tailLimit: Int
    public private(set) var tail: [String] = []
    private var pending = Data()

    public init(tailLimit: Int = 200) {
        self.tailLimit = max(0, tailLimit)
    }

    /// Adds bytes and returns the whole lines they complete, without line ends.
    public mutating func append(_ bytes: Data) -> [String] {
        guard !bytes.isEmpty else { return [] }
        pending.append(bytes)
        guard let last = pending.lastIndex(of: 0x0A) else { return [] }
        let complete = pending[pending.startIndex..<last]
        pending = Data(pending[pending.index(after: last)...])
        return keep(complete.split(separator: 0x0A, omittingEmptySubsequences: false).map(Self.text))
    }

    /// At the end of the run: the unfinished last line, if there is one.
    public mutating func finish() -> [String] {
        guard !pending.isEmpty else { return [] }
        defer { pending = Data() }
        return keep([Self.text(pending[...])])
    }

    private mutating func keep(_ lines: [String]) -> [String] {
        tail.append(contentsOf: lines)
        if tail.count > tailLimit { tail.removeFirst(tail.count - tailLimit) }
        return lines
    }

    private static func text(_ line: Data.SubSequence) -> String {
        var bytes = line
        if bytes.last == 0x0D { bytes = bytes.dropLast() }  // CRLF
        return String(decoding: bytes, as: UTF8.self)
    }
}
