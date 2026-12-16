import AeroModel
import Foundation

/// What `CaseMesher` needs from libAeroCore (`Documentation/reports/app-meshing.md`, sections 4.4 and 4.6). The app's
/// `CoreAccess` refines it; tests use a fake. Every member may be called off the main actor.
public protocol MeshingCore: Sendable {
    /// `aero_meshing_prepare` on the model file, loaded for this call: writes `surface.stl`, `domain.geo` and
    /// `mesh-inputs.json` into `workDirectory` and returns the job spec, unparsed.
    func meshingPrepare(file: URL, caseJSON: Data, workDirectory: URL, toolsJSON: String) throws -> Data
    /// `aero_meshing_parse_output` on whole lines of the mesher's output, unparsed.
    func meshingParseOutput(_ text: String) throws -> Data
    /// `aero_meshing_report_json` on the folder that holds `mesh.su2`, unparsed.
    func meshingReport(workDirectory: URL) throws -> Data
}

public enum MeshingToolsError: Error, Equatable, LocalizedError, Sendable {
    case noWorkspace
    case wrapperMissing(String)
    case pythonMissing(String)
    case versionUnknown(String)

    public var errorDescription: String? {
        switch self {
        case .noWorkspace: return "No workspace is set, so Gmsh's wrapper cannot be found."
        case .wrapperMissing(let path): return "Gmsh's wrapper not found at \(path)."
        case .pythonMissing(let path): return "Python not found at \(path)."
        case .versionUnknown(let detail): return "Gmsh's version is unknown: \(detail)"
        }
    }
}

/// Gmsh as the app runs it (D-026): the SDK through Apple's Python and the workspace's `MeshingTools/gmsh-run.py`, with
/// 4 threads (D-019). Its mesher string is part of every mesh key (D-022), so it names the version.
public struct MeshingTools: Equatable, Sendable {
    public static let defaultPython = "/usr/bin/python3"
    public static let wrapperPath = "MeshingTools/gmsh-run.py"
    public static let threads = 4

    public var python: String
    public var wrapper: URL
    /// What `gmsh-run.py -version` printed, e.g. "4.15.2".
    public var gmshVersion: String

    public init(python: String = MeshingTools.defaultPython, wrapper: URL, gmshVersion: String) {
        self.python = python
        self.wrapper = wrapper
        self.gmshVersion = gmshVersion
    }

    /// The mesh key's mesher (`app-meshing.md`, section 4.4 step 6).
    public var mesher: String {
        "Gmsh \(gmshVersion) (SDK through \(python) gmsh-run.py), \(Self.threads) threads"
    }

    /// `tools_json` for `aero_meshing_prepare`: no `su2` key, which the core accepts as no solver command (P8 adds it).
    public var toolsJSON: String {
        let object: [String: Any] = ["gmsh": [python, "-I", wrapper.path], "threads": Self.threads]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Python and the wrapper in `workspace`, or why Mesh cannot run.
    public static func locate(workspace: URL?, python: String = defaultPython) throws -> (python: String, wrapper: URL) {
        guard let workspace else { throw MeshingToolsError.noWorkspace }
        let wrapper = workspace.appendingPathComponent(wrapperPath)
        guard FileManager.default.fileExists(atPath: wrapper.path) else {
            throw MeshingToolsError.wrapperMissing(wrapper.path)
        }
        guard FileManager.default.isExecutableFile(atPath: python) else { throw MeshingToolsError.pythonMissing(python) }
        return (python, wrapper)
    }

    /// `python -I gmsh-run.py -version`: the wrapper prints the version on stdout.
    public static func versionCommand(python: String, wrapper: URL) -> [String] {
        [python, "-I", wrapper.path, "-version"]
    }

    /// Runs `command` and returns the version it printed: the last non-empty line of stdout, digits and dots. Stops
    /// it after `timeout` seconds.
    public static func readVersion(command: [String], timeout: TimeInterval = 30) async throws -> String {
        guard let executable = command.first else { throw MeshingToolsError.versionUnknown("no command") }
        let line = command.joined(separator: " ")
        nonisolated(unsafe) let process = Process()  // touched by the timeout only while it runs
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(command.dropFirst())
        nonisolated(unsafe) let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let ended = OneShot(), timedOut = OneShot()
        let stdout = DataBox()
        let drained = DispatchGroup()
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in if ended.fire() { continuation.resume() } }
                do {
                    try process.run()
                } catch {
                    if ended.fire() { continuation.resume(throwing: error) }
                    return
                }
                // Drained while it runs, so a full pipe never blocks the wrapper (review, session 19).
                drained.enter()
                DispatchQueue.global().async {
                    stdout.set(output.fileHandleForReading.readDataToEndOfFile())
                    drained.leave()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning, timedOut.fire() { process.terminate() }
                }
            }
        } catch {
            throw MeshingToolsError.versionUnknown("\(line) could not be started: \(error.localizedDescription)")
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            drained.notify(queue: .global()) { done.resume() }
        }
        let text = String(decoding: stdout.value, as: UTF8.self)
        if process.terminationReason == .uncaughtSignal {
            if timedOut.fired {
                throw MeshingToolsError.versionUnknown("\(line) gave no answer within \(String(format: "%g", timeout)) s")
            }
            throw MeshingToolsError.versionUnknown("\(line) was stopped by signal \(process.terminationStatus)")
        }
        guard process.terminationStatus == 0 else {
            throw MeshingToolsError.versionUnknown("\(line) ended with exit code \(process.terminationStatus)")
        }
        let version = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) })
        else {
            throw MeshingToolsError.versionUnknown("\(line) printed \"\(version)\", not a version number")
        }
        return version
    }
}

/// True exactly once, from whichever thread asks first.
final class OneShot: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func fire() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }

    var fired: Bool { lock.withLock { done } }
}

/// Bytes handed from one thread to another.
final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) { lock.withLock { data = value } }
    var value: Data { lock.withLock { data } }
}
