import AeroModel
import Darwin
import Foundation

/// One engine job as the core's job spec describes it (`aerocore.h`: tool, executable, arguments, working folder,
/// environment, log, outputs; `Documentation/reports/app-meshing.md`, section 4.3).
public struct EngineJob: Equatable, Sendable {
    public var tool: String
    public var executable: String
    public var arguments: [String]
    public var workingDirectory: URL
    /// Added to the app's own environment.
    public var environment: [String: String]
    /// The host's capture of stdout and stderr; a relative name in the spec is inside the working folder.
    public var log: URL
    public var outputs: [String: String]

    public init(tool: String, executable: String, arguments: [String], workingDirectory: URL,
                environment: [String: String] = [:], log: URL, outputs: [String: String] = [:]) {
        self.tool = tool
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.log = log
        self.outputs = outputs
    }

    public static func parse(_ spec: Data) throws -> EngineJob {
        func bad(_ detail: String) -> EngineRunnerError { .badSpec(detail) }
        guard case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: spec) else {
            throw bad("the job spec is not a JSON object")
        }
        func text(_ key: String) throws -> String {
            guard case .string(let value)? = root[key], !value.isEmpty else { throw bad("\"\(key)\" is missing") }
            return value
        }
        func strings(_ key: String) throws -> [String: String] {
            guard let value = root[key] else { return [:] }
            guard case .object(let object) = value else { throw bad("\"\(key)\" is not an object") }
            return try object.mapValues { item in
                switch item {
                case .string(let s): return s
                case .number(let n) where n == n.rounded() && abs(n) < 1e15: return String(Int64(n))
                default: throw bad("\"\(key)\" holds a value that is not text")
                }
            }
        }
        var arguments: [String] = []
        if case .array(let items)? = root["arguments"] {
            arguments = try items.map { item in
                guard case .string(let s) = item else { throw bad("\"arguments\" holds a value that is not text") }
                return s
            }
        }
        let directory = try text("workingDirectory")
        guard directory.hasPrefix("/") else { throw bad("\"workingDirectory\" is not an absolute path") }
        let workingDirectory = URL(fileURLWithPath: directory, isDirectory: true)
        let logName = try text("log")
        let log = logName.hasPrefix("/") ? URL(fileURLWithPath: logName) : workingDirectory.appendingPathComponent(logName)
        let tool: String
        if case .string(let t)? = root["tool"] { tool = t } else { tool = "engine" }
        return EngineJob(tool: tool, executable: try text("executable"), arguments: arguments,
                         workingDirectory: workingDirectory, environment: try strings("environment"), log: log,
                         outputs: try strings("outputs"))
    }

    public var commandLine: String { ([executable] + arguments).joined(separator: " ") }
}

/// How an engine process ended.
public struct EngineExit: Equatable, Sendable {
    /// The exit status, or the signal number when `signalled`.
    public var exitCode: Int32
    public var signalled: Bool
    /// The app asked it to stop (Cancel), whatever the process did then.
    public var cancelled: Bool
    public var seconds: Double

    public init(exitCode: Int32, signalled: Bool, cancelled: Bool, seconds: Double) {
        self.exitCode = exitCode
        self.signalled = signalled
        self.cancelled = cancelled
        self.seconds = seconds
    }

    public var succeeded: Bool { exitCode == 0 && !signalled && !cancelled }
}

public enum EngineRunnerError: Error, Equatable, LocalizedError, Sendable {
    case badSpec(String)
    case logNotCreated(path: String, errno: Int32)
    case startFailed(command: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .badSpec(let detail): return "The core's job spec cannot be used: \(detail)."
        case .logNotCreated(let path, let code):
            return "The engine's log \(path) could not be created: \(String(cString: strerror(code)))."
        case .startFailed(let command, let reason): return "\(command) could not be started: \(reason)"
        }
    }
}

/// A started engine process.
public protocol RunningEngine: AnyObject, Sendable {
    var pid: Int32 { get }
    /// SIGTERM, then SIGKILL after the runner's grace period if it is still running.
    func cancel()
    /// Waits for the end; may be called more than once and after the end.
    func wait() async -> EngineExit
}

public protocol EngineRunner: Sendable {
    func start(_ job: EngineJob) throws -> RunningEngine
}

/// Runs a job with Foundation's `Process` (`app-meshing.md`, section 4.3): the app creates the log and hands one
/// handle to the engine as stdout and stderr; the environment is the app's plus the spec's; stdin is `/dev/null`.
/// The PID is signalled, not a process group: Gmsh runs inside one Python process and SU2 serial is one process.
public struct ProcessEngineRunner: EngineRunner {
    public var killGrace: TimeInterval

    public init(killGrace: TimeInterval = 5) { self.killGrace = killGrace }

    public func start(_ job: EngineJob) throws -> RunningEngine {
        guard FileManager.default.createFile(atPath: job.log.path, contents: nil) else {
            throw EngineRunnerError.logNotCreated(path: job.log.path, errno: errno)
        }
        let handle = try FileHandle(forWritingTo: job.log)
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in job.environment { environment[key] = value }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: job.executable)
        process.arguments = job.arguments
        process.currentDirectoryURL = job.workingDirectory
        process.environment = environment
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        let running = ProcessRunningEngine(process: process, log: handle, killGrace: killGrace)
        process.terminationHandler = { _ in running.finished() }
        do {
            try process.run()
        } catch {
            try? handle.close()
            throw EngineRunnerError.startFailed(command: job.commandLine, reason: error.localizedDescription)
        }
        running.started(pid: process.processIdentifier)
        return running
    }
}

final class ProcessRunningEngine: RunningEngine, @unchecked Sendable {
    private let process: Process
    private let log: FileHandle
    private let killGrace: TimeInterval
    private let lock = NSLock()
    private let start = Date()
    private var processID: Int32 = 0
    private var cancelRequested = false
    private var exit: EngineExit?
    private var waiters: [CheckedContinuation<EngineExit, Never>] = []

    init(process: Process, log: FileHandle, killGrace: TimeInterval) {
        self.process = process
        self.log = log
        self.killGrace = killGrace
    }

    var pid: Int32 { lock.withLock { processID } }

    func started(pid: Int32) { lock.withLock { processID = pid } }

    /// The termination handler: the process has been reaped.
    func finished() {
        let signalled = process.terminationReason == .uncaughtSignal
        let status = process.terminationStatus
        try? log.close()
        let (result, resume): (EngineExit, [CheckedContinuation<EngineExit, Never>]) = lock.withLock {
            let result = EngineExit(exitCode: status, signalled: signalled, cancelled: cancelRequested,
                                    seconds: Date().timeIntervalSince(start))
            exit = result
            defer { waiters = [] }
            return (result, waiters)
        }
        for waiter in resume { waiter.resume(returning: result) }
    }

    func cancel() {
        let target: Int32? = lock.withLock {
            guard exit == nil, processID > 0 else { return nil }
            cancelRequested = true
            return processID
        }
        guard let target else { return }
        kill(target, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { [weak self] in
            guard let self, self.lock.withLock({ self.exit == nil }) else { return }
            kill(target, SIGKILL)
        }
    }

    func wait() async -> EngineExit {
        await withCheckedContinuation { continuation in
            let done: EngineExit? = lock.withLock {
                if let exit { return exit }
                waiters.append(continuation)
                return nil
            }
            if let done { continuation.resume(returning: done) }
        }
    }
}

/// The kernel's start time of a process (`sysctl` `KERN_PROC_PID`), in seconds since 1970; nil when there is no such
/// process. With the PID it names one process for good: a reused PID has another start time.
public enum ProcessStartTime {
    public static func of(_ pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Double(time.tv_sec) + Double(time.tv_usec) / 1e6
    }
}

/// `job.json`: written into an engine's working folder right after the start and removed when the process has
/// ended, so a crash of the app leaves a record of an engine that may still run (`app-meshing.md`, section 4.3).
public struct EngineJobRecord: Codable, Equatable, Sendable {
    public static let fileName = "job.json"

    public var tool: String
    public var pid: Int32
    /// `ProcessStartTime.of(pid)` right after the start.
    public var processStart: Double?
    public var executable: String
    public var arguments: [String]
    public var started: Date
    public var project: String
    public var caseID: String

    public init(job: EngineJob, pid: Int32, project: String, caseID: String, started: Date = Date()) {
        self.tool = job.tool
        self.pid = pid
        self.processStart = ProcessStartTime.of(pid)
        self.executable = job.executable
        self.arguments = job.arguments
        self.started = AeroJSON.stored(started)
        self.project = project
        self.caseID = caseID
    }

    public func write(into directory: URL) throws {
        try AeroJSON.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    public static func read(in directory: URL) -> EngineJobRecord? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return try? AeroJSON.decoder().decode(EngineJobRecord.self, from: data)
    }

    public static func remove(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }

    /// Whether the engine this record names still runs: its PID is alive with the recorded start time. The
    /// executable cannot be compared: `/usr/bin/python3` is a shim that runs another binary (review, session 18).
    public var isAlive: Bool {
        guard let processStart, let now = ProcessStartTime.of(pid) else { return false }
        return abs(now - processStart) < 1e-6
    }

    /// Sends `signal` to the engine if it is still the recorded process; false when it is not running.
    @discardableResult
    public func send(_ signal: Int32) -> Bool {
        guard isAlive else { return false }
        return kill(pid, signal) == 0
    }
}
