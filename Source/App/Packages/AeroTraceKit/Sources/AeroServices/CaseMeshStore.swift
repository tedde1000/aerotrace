import AeroModel
import CryptoKit
import Foundation

public enum RemeshReason: String, Equatable, Sendable {
    /// No mesh was kept for these inputs.
    case noKeptMesh
    /// A directory for these inputs exists but its key or `mesh.su2` is missing, unreadable or different.
    case keptMeshIncomplete
}

public enum MeshDecision: Equatable, Sendable {
    case reuse(meshID: String)
    case mesh(meshID: String, reason: RemeshReason)
}

/// A committed mesh as the Simulation section lists it.
public struct KeptMesh: Equatable, Sendable, Identifiable {
    public var id: String
    public var key: MeshKey
    public var meshBytes: Int64
    /// From `mesh-report.json` when the host wrote it.
    public var cells: Int?
    public var verdict: String?
}

public enum MeshStoreError: Error, Equatable, LocalizedError, Sendable {
    case missingInput(String)
    case noMesh(String)
    case alreadyKept(String)

    public var errorDescription: String? {
        switch self {
        case .missingInput(let name): return "The mesher's input \(name) is missing from the staging folder."
        case .noMesh(let path): return "\(path) is missing or empty: there is no finished mesh to keep."
        case .alreadyKept(let id):
            return "A complete mesh for these inputs is already kept (\(id)); it is reused, never replaced (D-022)."
        }
    }
}

/// Kept meshes of one case, content-addressed by the mesher's inputs (D-020, D-022;
/// `Documentation/reports/app-shell.md`, section 7).
public struct CaseMeshStore: Sendable {
    public static let surfaceFile = "surface.stl"
    public static let domainFile = "domain.geo"
    public static let meshFile = "mesh.su2"
    public static let reportFile = "mesh-report.json"
    /// The core's record of the mesh's inputs (`aero_meshing_prepare`); D-025 reads it beside `mesh.su2`.
    public static let inputsFile = "mesh-inputs.json"
    static let replacedPrefix = ".replaced-"

    public let caseDirectory: URL
    private let now: @Sendable () -> Date

    public init(caseDirectory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.caseDirectory = caseDirectory
        self.now = now
    }

    public var meshesDirectory: URL { caseDirectory.appendingPathComponent("meshes", isDirectory: true) }
    public var stagingDirectory: URL { meshesDirectory.appendingPathComponent(".staging", isDirectory: true) }
    public func meshDirectory(_ id: String) -> URL { meshesDirectory.appendingPathComponent(id, isDirectory: true) }

    /// Empties and creates `meshes/.staging`, the directory `aero_meshing_prepare` writes into.
    @discardableResult
    public func prepareStaging() throws -> URL {
        if FileManager.default.fileExists(atPath: stagingDirectory.path) {
            try FileManager.default.removeItem(at: stagingDirectory)
        }
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        return stagingDirectory
    }

    public func discardStaging() throws {
        if FileManager.default.fileExists(atPath: stagingDirectory.path) {
            try FileManager.default.removeItem(at: stagingDirectory)
        }
    }

    /// The key of the staged inputs, with the reference mode the core recorded in `mesh-inputs.json` (D-027).
    public func stagedKey(mesher: String) throws -> MeshKey {
        let surface = stagingDirectory.appendingPathComponent(Self.surfaceFile)
        let domain = stagingDirectory.appendingPathComponent(Self.domainFile)
        for file in [surface, domain] where !FileManager.default.fileExists(atPath: file.path) {
            throw MeshStoreError.missingInput(file.lastPathComponent)
        }
        guard let mode = Self.referenceMode(inputs: stagingDirectory.appendingPathComponent(Self.inputsFile)) else {
            throw MeshStoreError.missingInput(Self.inputsFile)
        }
        return MeshKey(surfaceSHA256: try Self.sha256(of: surface), domainSHA256: try Self.sha256(of: domain),
                       mesher: mesher, referenceMode: mode, created: now())
    }

    /// `case.reference.mode` of a `mesh-inputs.json`, the field D-025 rule 2 reads (`run.cpp`); nil when the file is
    /// missing or does not hold it as text.
    public static func referenceMode(inputs: URL) -> String? {
        guard let data = try? Data(contentsOf: inputs),
              case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object(let made)? = root["case"], case .object(let reference)? = made["reference"],
              case .string(let mode)? = reference["mode"], !mode.isEmpty else { return nil }
        return mode
    }

    /// Reuse a kept mesh made from the same inputs, or mesh in the staging folder.
    public func decide(mesher: String) throws -> MeshDecision {
        let key = try stagedKey(mesher: mesher)
        let id = key.meshID
        let directory = meshDirectory(id)
        guard FileManager.default.fileExists(atPath: directory.path) else { return .mesh(meshID: id, reason: .noKeptMesh) }
        return isComplete(directory, matching: key) ? .reuse(meshID: id) : .mesh(meshID: id, reason: .keptMeshIncomplete)
    }

    /// Keeps the finished mesh in `.staging` as `meshes/<id>`. An incomplete directory with that ID is replaced; a
    /// complete one is never replaced (equal inputs do not give an equal Gmsh mesh, V-2).
    @discardableResult
    public func commit(mesher: String) throws -> KeptMesh {
        let staged = stagingDirectory.appendingPathComponent(Self.meshFile)
        guard Self.fileSize(staged) > 0 else { throw MeshStoreError.noMesh(staged.path) }
        let key = try stagedKey(mesher: mesher)
        let id = key.meshID
        let target = meshDirectory(id)
        if FileManager.default.fileExists(atPath: target.path), isComplete(target, matching: key) {
            throw MeshStoreError.alreadyKept(id)
        }
        try AeroJSON.encoder().encode(key).write(
            to: stagingDirectory.appendingPathComponent(MeshKey.fileName), options: .atomic)
        let aside = meshesDirectory.appendingPathComponent(Self.replacedPrefix + id, isDirectory: true)
        if FileManager.default.fileExists(atPath: aside.path) { try FileManager.default.removeItem(at: aside) }
        if FileManager.default.fileExists(atPath: target.path) {
            if Self.fileSize(target.appendingPathComponent(Self.meshFile)) > 0 {
                // A mesh whose key is missing or different: keep it, a run may use it (D-022; review, session 12).
                let superseded = meshesDirectory.appendingPathComponent(
                    ".superseded-\(id)-\(Int(now().timeIntervalSince1970))", isDirectory: true)
                try FileManager.default.moveItem(at: target, to: superseded)
            } else {
                try FileManager.default.moveItem(at: target, to: aside)
            }
        }
        try FileManager.default.moveItem(at: stagingDirectory, to: target)
        if FileManager.default.fileExists(atPath: aside.path) { try FileManager.default.removeItem(at: aside) }
        guard let kept = keptMesh(id) else { throw MeshStoreError.noMesh(target.path) }
        return kept
    }

    /// Finishes a commit interrupted between moving an incomplete directory aside and removing it: removes the
    /// aside copy when the new mesh is in place, otherwise puts it back. Returns the mesh IDs it touched.
    public func repairInterruptedCommit() throws -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: meshesDirectory.path) else { return [] }
        var repaired: [String] = []
        for name in names.sorted() where name.hasPrefix(Self.replacedPrefix) {
            let id = String(name.dropFirst(Self.replacedPrefix.count))
            let aside = meshesDirectory.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: meshDirectory(id).path) {
                try FileManager.default.removeItem(at: aside)
            } else {
                try FileManager.default.moveItem(at: aside, to: meshDirectory(id))
            }
            repaired.append(id)
        }
        return repaired
    }

    /// Complete kept meshes, newest first.
    public func keptMeshes() -> [KeptMesh] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: meshesDirectory.path)) ?? []
        return names.filter(MeshKey.isValidMeshID).compactMap(keptMesh).sorted {
            ($0.key.created, $0.id) > ($1.key.created, $1.id)
        }
    }

    public func keptMesh(_ id: String) -> KeptMesh? {
        let directory = meshDirectory(id)
        guard let key = readKey(directory), key.meshID == id, isComplete(directory, matching: key) else { return nil }
        var mesh = KeptMesh(id: id, key: key, meshBytes: Self.fileSize(directory.appendingPathComponent(Self.meshFile)))
        if let data = try? Data(contentsOf: directory.appendingPathComponent(Self.reportFile)),
           let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            mesh.cells = (report["cells"] as? NSNumber)?.intValue
            mesh.verdict = report["verdict"] as? String
        }
        return mesh
    }

    private func readKey(_ directory: URL) -> MeshKey? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(MeshKey.fileName)) else { return nil }
        return try? AeroJSON.decoder().decode(MeshKey.self, from: data)
    }

    /// A kept mesh is complete with its key, a non-empty `mesh.su2` and a non-empty `mesh-inputs.json` beside it
    /// (D-025 reads it at solver preparation; the user's P6 decision 2).
    private func isComplete(_ directory: URL, matching key: MeshKey) -> Bool {
        guard let kept = readKey(directory), kept.hasSameInputs(as: key) else { return false }
        return Self.fileSize(directory.appendingPathComponent(Self.meshFile)) > 0
            && Self.fileSize(directory.appendingPathComponent(Self.inputsFile)) > 0
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// SHA-256 of a file, read in 1 MiB pieces.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return MeshKey.hex(hasher.finalize())
    }
}
