import CryptoKit
import Foundation

// One SU2 run as the app sees it (`Documentation/reports/app-solving.md`, sections 2-4): the core's history, status and
// forces, the run's `run.json`, and the labels every result carries (D-014).

/// Reads a JSON number, or nil for a null (the core writes null where it has no value yet).
private func optionalNumber(_ value: JSONValue?, _ what: String, report: String) throws -> Double? {
    switch value {
    case nil, .null?: return nil
    case .number(let n)?: return n
    default: throw CoreReportError(report: report, detail: "\"\(what)\" is not a number or null")
    }
}

/// `aero_solver_history_json`: SU2's convergence history, read in parts while it runs (section 2, fact 3). Values are
/// as SU2 writes them: residuals are log10, `averageIterationTime` is SU2's running average in seconds.
public struct SolverHistory: Equatable, Sendable {
    /// Rows read so far; the next part is asked for from here.
    public private(set) var rows = 0
    public private(set) var columns: [String] = []
    /// One value per row and column; a null the core wrote is NaN.
    public private(set) var series: [String: [Double]] = [:]

    public init() {}

    /// Appends the part the core returned when asked from `rows`. A part from another row is refused: it would skip or
    /// repeat rows.
    public mutating func append(_ data: Data) throws {
        let report = "convergence history"
        let root = try ReportReader(data: data, report: report)
        let total = try root.count("rows"), from = try root.count("from")
        guard from == rows else {
            throw CoreReportError(report: report, detail: "a part from row \(from) was read after \(rows) rows")
        }
        guard total >= from else { throw CoreReportError(report: report, detail: "\(total) rows, but the part starts at \(from)") }
        let count = total - from
        guard count > 0 else { return }
        guard case .array(let items)? = root.value("columns") else {
            throw CoreReportError(report: report, detail: "\"columns\" is missing")
        }
        let names = try items.map { item -> String in
            guard case .string(let name) = item else { throw CoreReportError(report: report, detail: "a column is not named") }
            return name
        }
        guard columns.isEmpty || names == columns else {
            throw CoreReportError(report: report, detail: "the columns changed during the run")
        }
        let s = try ReportReader(root.value("series"), report: report, prefix: "series")
        var part: [String: [Double]] = [:]
        for name in names {
            guard case .array(let values)? = s.value(name), values.count == count else {
                throw CoreReportError(report: report, detail: "\"series.\(name)\" does not hold \(count) values")
            }
            part[name] = try values.map { try optionalNumber($0, "series.\(name)", report: report) ?? .nan }
        }
        if columns.isEmpty { columns = names }
        for name in names { series[name, default: []] += part[name] ?? [] }
        rows = total
    }

    public func values(_ column: String) -> [Double] { series[column] ?? [] }

    /// SU2's residual columns ("rmsPressure", "rmsVelocityX", …), log10; not the relative "relRms…" ones.
    public var residualColumns: [String] { columns.filter { $0.hasPrefix("rms") } }

    /// SU2's own running average time per iteration, from the last row.
    public var averageIterationTime: Double? { values("averageIterationTime").last.flatMap { $0.isFinite ? $0 : nil } }
}

/// `aero_solver_status_json`: the core's verdict on a run from its history (section 2, facts 1 and 2).
public struct SolverStatus: Equatable, Sendable {
    /// notStarted, running, converged, diverged, maxIterations or failed (no "stalled": D-037).
    public var state: String
    public var iterations: Int
    public var residualDrop: Double?
    /// cl, cd, csf, cmx, cmy, cmz, liftToDrag: those the core has a value for.
    public var coefficients: [String: Double]
    public var finished: Bool
    public var message: String

    public static func parse(_ data: Data) throws -> SolverStatus {
        let report = "solver status"
        let root = try ReportReader(data: data, report: report)
        var coefficients: [String: Double] = [:]
        if case .object(let object)? = root.value("coefficients") {
            for (key, value) in object {
                if let number = try optionalNumber(value, "coefficients.\(key)", report: report) { coefficients[key] = number }
            }
        }
        return SolverStatus(state: try root.string("state"), iterations: try root.count("iterations"),
                            residualDrop: try optionalNumber(root.value("residualDrop"), "residualDrop", report: report),
                            coefficients: coefficients, finished: try root.bool("finished"), message: try root.string("message"))
    }

    public var isConverged: Bool { state == "converged" }
}

/// `aero_solver_forces_json`: coefficients with their parts, forces, reference values and the core's notes (fact 4).
public struct SolverForces: Equatable, Sendable {
    /// A coefficient and its parts; the parts are nil when the core has none (source `history`, app-results.md 13.1).
    public struct Parts: Equatable, Sendable {
        public var total: Double
        public var pressure: Double?
        public var friction: Double?
        public var momentum: Double?
    }

    /// The wall the core integrated over (`aero_results_integrate_forces_json`'s "surface").
    public struct Surface: Equatable, Sendable {
        public var triangles: Int
        public var area: Double
        public var enclosedVolume: Double?
        public var components: Int
        public var componentsReversed: Int
        public var orientationReversed: Bool
    }

    public var coefficients: [String: Parts]
    public var lift: Double
    public var drag: Double
    public var side: Double
    public var liftToDrag: Double?
    public var dynamicPressure: Double
    public var referenceArea: Double? = nil
    public var referenceLength: Double? = nil
    public var momentOrigin: [Double]? = nil
    /// "solver" (SU2's forces_breakdown.dat), "history" (the last history row) or "integration" (the core's own).
    public var source: String
    public var notes: [String]
    public var surface: Surface? = nil

    public static func parse(_ data: Data) throws -> SolverForces {
        let report = "solver forces"
        let root = try ReportReader(data: data, report: report)
        guard case .object(let object)? = root.value("coefficients"), !object.isEmpty else {
            throw CoreReportError(report: report, detail: "\"coefficients\" is missing")
        }
        var coefficients: [String: Parts] = [:]
        for key in object.keys {
            let c = try ReportReader(object[key], report: report, prefix: "coefficients.\(key).")
            coefficients[key] = Parts(total: try c.number("total"),
                                      pressure: try optionalNumber(c.value("pressure"), "coefficients.\(key).pressure", report: report),
                                      friction: try optionalNumber(c.value("friction"), "coefficients.\(key).friction", report: report),
                                      momentum: try optionalNumber(c.value("momentum"), "coefficients.\(key).momentum", report: report))
        }
        let forces = try ReportReader(root.value("forces"), report: report, prefix: "forces.")
        let reference = try ReportReader(root.value("reference"), report: report, prefix: "reference.")
        var notes: [String] = []
        if case .array(let items)? = root.value("notes") {
            notes = items.compactMap { if case .string(let text) = $0 { return text } else { return nil } }
        }
        var surface: Surface?
        if case .object? = root.value("surface") {
            let r = try root.reader("surface")
            surface = Surface(triangles: try r.count("triangles"), area: try r.number("area"),
                              enclosedVolume: try r.numberOrNull("enclosedVolume"), components: try r.count("components"),
                              componentsReversed: try r.count("componentsReversed"),
                              orientationReversed: try r.bool("orientationReversed"))
        }
        return SolverForces(coefficients: coefficients, lift: try forces.number("lift"), drag: try forces.number("drag"),
                            side: try forces.number("side"),
                            liftToDrag: try optionalNumber(root.value("liftToDrag"), "liftToDrag", report: report),
                            dynamicPressure: try reference.number("dynamicPressure"),
                            referenceArea: try reference.number("area"), referenceLength: try reference.number("length"),
                            momentOrigin: try reference.vector("momentOrigin"), source: try root.string("source"),
                            notes: notes, surface: surface)
    }

    public func total(_ name: String) -> Double? { coefficients[name]?.total }
}

/// One issue of the core's validation (`validation.json` beside a run).
public struct CoreIssue: Equatable, Sendable {
    public var severity: String
    public var code: String
    public var path: String
    public var message: String

    public static func parse(validation data: Data) throws -> [CoreIssue] {
        let root = try ReportReader(data: data, report: "validation")
        guard case .array(let items)? = root.value("issues") else { return [] }
        return try items.enumerated().map { index, item in
            let r = try ReportReader(item, report: "validation", prefix: "issues[\(index)].")
            return CoreIssue(severity: try r.string("severity"), code: try r.string("code"), path: try r.string("path"),
                             message: try r.string("message"))
        }
    }
}

/// `run-<UTC yyyyMMddTHHmmssZ>-<4 hex>` (section 3.3).
public enum RunID {
    public static func make(date: Date = Date(), random: UInt16 = UInt16.random(in: 0...UInt16.max)) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "run-%04d%02d%02dT%02d%02d%02dZ-%04x", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0,
                      c.minute ?? 0, c.second ?? 0, random)
    }

    public static func isValid(_ id: String) -> Bool {
        id.range(of: #"^run-\d{8}T\d{6}Z-[0-9a-f]{4}$"#, options: .regularExpression) != nil
    }
}

/// `run.json`: the app's record of one run (section 3.4). The core's verdict and forces are beside it in
/// `status.json` and `forces.json`, never copied in.
public struct RunRecord: Codable, Equatable, Sendable {
    public static let fileName = "run.json"
    public static let statusFile = "status.json"
    public static let forcesFile = "forces.json"
    public static let validationFile = "validation.json"
    public static let snapshotFile = "case.snapshot.json"

    public enum Outcome: String, Codable, Sendable { case running, finished, cancelled, failed, interrupted }

    public struct Engine: Codable, Equatable, Sendable {
        public var name: String
        /// From the banner of `solver.log` ("Release 8.6.0"); nil until read.
        public var version: String?
        public var executable: String

        public init(name: String = "SU2", version: String? = nil, executable: String) {
            self.name = name
            self.version = version
            self.executable = executable
        }
    }

    /// The app process that runs it, by PID and kernel start time (section 3.6).
    public struct Owner: Codable, Equatable, Sendable {
        public var pid: Int32
        public var processStart: Double?

        public init(pid: Int32, processStart: Double?) {
            self.pid = pid
            self.processStart = processStart
        }
    }

    public struct Exit: Codable, Equatable, Sendable {
        public var code: Int32
        public var signalled: Bool
        public var cancelled: Bool

        public init(code: Int32, signalled: Bool, cancelled: Bool) {
            self.code = code
            self.signalled = signalled
            self.cancelled = cancelled
        }
    }

    public var schema = 1
    public var runID: String
    public var caseID: String
    public var caseName: String
    public var project: String
    public var meshID: String
    public var engine: Engine
    public var owner: Owner
    public var started: Date
    /// Rounded as the file stores it, so a record read back equals the one written.
    public var ended: Date? {
        didSet { if let ended, ended != AeroJSON.stored(ended) { self.ended = AeroJSON.stored(ended) } }
    }
    public var exit: Exit?
    public var outcome: Outcome
    /// Why it failed or was interrupted, in a sentence.
    public var outcomeDetail: String?
    /// SHA-256 of `case.snapshot.json`, the case as run.
    public var snapshotSHA256: String?
    /// The snapshot's mesh preset and physics, for the labels.
    public var meshPreset: String
    public var physics: String
    /// What the app noticed on the way (a file not written, a call that failed).
    public var notes: [String] = []

    public init(runID: String, caseID: String, caseName: String, project: String, meshID: String, engine: Engine,
                owner: Owner, started: Date = Date(), meshPreset: String, physics: String) {
        self.runID = runID
        self.caseID = caseID
        self.caseName = caseName
        self.project = project
        self.meshID = meshID
        self.engine = engine
        self.owner = owner
        self.started = AeroJSON.stored(started)
        self.outcome = .running
        self.meshPreset = meshPreset
        self.physics = physics
    }

    public func write(into directory: URL) throws {
        try AeroJSON.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    public static func read(in directory: URL) throws -> RunRecord {
        try AeroJSON.decoder().decode(RunRecord.self, from: Data(contentsOf: directory.appendingPathComponent(fileName)))
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The version in an SU2 log banner ("|   / __| | | |_  )   Release 8.6.0 \"Harrier\" |"), or nil.
    public static func su2Version(log: String) -> String? {
        guard let range = log.range(of: #"Release (\d+\.\d+(\.\d+)?)"#, options: .regularExpression) else { return nil }
        return String(log[range].dropFirst("Release ".count))
    }
}

/// The labels shown with every result of a run (section 3.4; D-014, as the CLI's labels): what it can be trusted for.
public struct RunLabels: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// "warning" or "info".
        public var severity: String
        public var text: String
    }

    public var lines: [Line]
    public static let noVerdict = "The core gave no verdict on this run: treat its results as not converged."
    /// D-014: draft meshes give indicative results.
    public var indicative: Bool
    public var dragReliable: Bool

    public static func make(record: RunRecord, status: SolverStatus?, forces: SolverForces?,
                            validation: [CoreIssue]) -> RunLabels {
        var lines: [Line] = []
        switch record.outcome {
        case .cancelled:
            lines.append(Line(severity: "warning", text: status.map { "Cancelled after \($0.iterations) iterations." }
                              ?? "Cancelled before SU2 wrote an iteration."))
        case .failed:
            lines.append(Line(severity: "warning", text: "Failed: " + (record.outcomeDetail ?? "SU2 did not finish.")))
        case .interrupted:
            lines.append(Line(severity: "warning", text: "Interrupted: "
                              + (record.outcomeDetail ?? "the app or SU2 ended before the run was finished.")))
        case .running, .finished: break
        }
        if let status {
            lines.append(Line(severity: status.isConverged ? "info" : "warning", text: status.message))
        } else {
            // No convergence line without a verdict (app-results.md, section 3.2, step 2).
            lines.append(Line(severity: "warning", text: noVerdict))
        }
        let draft = record.meshPreset == "draft"
        if draft { lines.append(Line(severity: "warning", text: "Draft mesh: the results are indicative only.")) }
        let underResolved = validation.filter { $0.code == "boundary_layer_unresolved" }
        var reasons: [String] = []
        if record.physics == "inviscid" { reasons.append("inviscid flow has no friction") }
        if draft { reasons.append("the mesh is a draft") }
        if !underResolved.isEmpty { reasons.append("the mesh has no boundary-layer prism layers") }
        if !reasons.isEmpty {
            lines.append(Line(severity: "warning", text: "Drag is not reliable: " + reasons.joined(separator: "; ") + "."))
        }
        for issue in underResolved { lines.append(Line(severity: "warning", text: issue.message)) }
        for note in forces?.notes ?? [] { lines.append(Line(severity: "info", text: note)) }
        return RunLabels(lines: lines, indicative: draft, dragReliable: reasons.isEmpty)
    }
}

/// The Analysis section's coefficients table (`app-results.md`, section 13.2): SU2's coefficients with their parts beside
/// the core's own integration and the difference (core − SU2). Display bookkeeping on the two reports; no agreement is
/// claimed (13.1, fact 3).
public struct ForcesComparison: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var solver: SolverForces.Parts?
        public var core: Double?
        /// D-014: CD carries "not reliable" when the run's labels say drag is not reliable.
        public var dragMarked: Bool

        public var difference: Double? {
            guard let core, let total = solver?.total else { return nil }
            return core - total
        }
    }

    public static let order = ["cl", "cd", "csf", "cmx", "cmy", "cmz", "cfx", "cfy", "cfz"]
    /// The force coefficients along the mesh axes, shown in a disclosure.
    public static let axisForces: Set<String> = ["cfx", "cfy", "cfz"]

    public static func title(_ id: String) -> String {
        switch id {
        case "cl": return "CL"
        case "cd": return "CD"
        case "csf": return "CSF (side force)"
        case "cmx": return "CMx"
        case "cmy": return "CMy"
        case "cmz": return "CMz"
        case "cfx": return "CFx"
        case "cfy": return "CFy"
        case "cfz": return "CFz"
        default: return id
        }
    }

    public var rows: [Row]

    public init(solver: SolverForces?, core: SolverForces?, dragReliable: Bool) {
        let ids = Self.order.filter { solver?.coefficients[$0] != nil || core?.coefficients[$0] != nil }
        rows = ids.map { id in
            Row(id: id, title: Self.title(id), solver: solver?.coefficients[id], core: core?.coefficients[id]?.total,
                dragMarked: id == "cd" && !dragReliable)
        }
    }
}
