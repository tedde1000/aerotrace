import AeroModel
import Foundation

/// An open `.aerotrace` package.
public struct Project: Equatable, Sendable {
    public let url: URL
    public var manifest: ProjectManifest

    public init(url: URL, manifest: ProjectManifest) {
        self.url = url
        self.manifest = manifest
    }

    public var casesDirectory: URL { url.appendingPathComponent("cases", isDirectory: true) }
    public var geometryDirectory: URL { url.appendingPathComponent("geometry", isDirectory: true) }
    public func caseDirectory(_ id: String) -> URL { casesDirectory.appendingPathComponent(id, isDirectory: true) }
    public func caseFile(_ id: String) -> URL { caseDirectory(id).appendingPathComponent("case.json") }
    public var manifestURL: URL { url.appendingPathComponent(ProjectManifest.fileName) }
}

/// Something open found and reported (section 4, rule 2).
public enum ProjectIssue: Equatable, Sendable, CustomStringConvertible {
    case missingCase(id: String, name: String)
    case unlistedCaseDirectory(name: String)
    case repairedMeshCommit(caseID: String, meshID: String)

    public var description: String {
        switch self {
        case .missingCase(let id, let name): return "Case \"\(name)\" (\(id)) has no case.json."
        case .unlistedCaseDirectory(let name): return "cases/\(name) is not in the manifest."
        case .repairedMeshCommit(let caseID, let meshID):
            return "Finished an interrupted mesh commit (\(caseID)/meshes/\(meshID))."
        }
    }
}

public enum ProjectError: Error, Equatable, LocalizedError, Sendable {
    case invalidName(String)
    case alreadyExists(String)
    case notADirectory(String)
    case notAProject(String)
    case unknownCase(String)
    case lastCase
    case settingNotOverridable(String)
    case invalidSetting(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let why): return why
        case .alreadyExists(let path): return "\(path) already exists."
        case .notADirectory(let path): return "\(path) is not a folder."
        case .notAProject(let path): return "\(path) is not an AeroTrace project (no manifest.json)."
        case .unknownCase(let id): return "The project has no case \(id)."
        case .lastCase: return "A project keeps at least one case."
        case .settingNotOverridable(let key): return "\(key) cannot be set per project."
        case .invalidSetting(let why): return why
        }
    }
}

/// Creates, opens and changes projects on disk (`Documentation/reports/app-shell.md`, section 4). Every change is
/// written at once; `manifest.json` is replaced atomically.
public struct ProjectStore: Sendable {
    public typealias Trash = @Sendable (URL) throws -> Void
    public static let fileExtension = "aerotrace"

    private let trash: Trash
    private let now: @Sendable () -> Date

    public init(trash: @escaping Trash = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.trash = trash
        self.now = now
    }

    /// The trimmed name, or why it cannot be used.
    public static func validatedName(_ name: String, what: String = "A project name") throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw ProjectError.invalidName("\(what) cannot be empty.") }
        if trimmed.count > 100 { throw ProjectError.invalidName("\(what) has at most 100 characters.") }
        if trimmed.contains("/") || trimmed.contains(":") {
            throw ProjectError.invalidName("\(what) cannot contain \"/\" or \":\".")
        }
        if trimmed.hasPrefix(".") { throw ProjectError.invalidName("\(what) cannot start with \".\".") }
        return trimmed
    }

    /// Creates `<parent>/<name>.aerotrace` with one case, "Case 1", whose `case.json` is `firstCaseJSON` as given.
    public func create(name: String, in parent: URL, createdBy: String, firstCaseJSON: Data) throws -> Project {
        let name = try Self.validatedName(name)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectError.notADirectory(parent.path)
        }
        let url = parent.appendingPathComponent("\(name).\(Self.fileExtension)", isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) { throw ProjectError.alreadyExists(url.path) }

        let time = now()
        let caseID = CaseEntry.makeID(avoiding: [])
        let manifest = ProjectManifest(name: name, created: time, createdBy: createdBy,
                                       cases: [CaseEntry(id: caseID, name: "Case 1", created: time, modified: time)])
        let project = Project(url: url, manifest: manifest)
        var created = false
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            created = true
            for folder in ["geometry", "cases", "views", "exports"] {
                try FileManager.default.createDirectory(at: url.appendingPathComponent(folder, isDirectory: true),
                                                        withIntermediateDirectories: false)
            }
            try FileManager.default.createDirectory(at: project.caseDirectory(caseID), withIntermediateDirectories: false)
            try firstCaseJSON.write(to: project.caseFile(caseID), options: .atomic)
            try manifest.encoded().write(to: project.manifestURL, options: .atomic)
        } catch {
            if created { try? FileManager.default.removeItem(at: url) }  // only what this call created
            throw error
        }
        return project
    }

    /// Opens a package and reports what does not match the manifest. The only change it makes is finishing an
    /// interrupted mesh commit (section 7).
    public func open(_ url: URL) throws -> (Project, [ProjectIssue]) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectError.notAProject(url.path)
        }
        let manifestURL = url.appendingPathComponent(ProjectManifest.fileName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw ProjectError.notAProject(url.path) }
        let manifest = try ProjectManifest.decode(Data(contentsOf: manifestURL), file: manifestURL.path)
        let project = Project(url: url, manifest: manifest)

        var issues: [ProjectIssue] = []
        for entry in manifest.cases where !FileManager.default.fileExists(atPath: project.caseFile(entry.id).path) {
            issues.append(.missingCase(id: entry.id, name: entry.name))
        }
        let listed = Set(manifest.cases.map(\.id))
        let directories = (try? FileManager.default.contentsOfDirectory(
            at: project.casesDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for directory in directories.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = directory.lastPathComponent
            guard !name.hasPrefix("."), (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { continue }
            if !listed.contains(name) { issues.append(.unlistedCaseDirectory(name: name)) }
        }
        for entry in manifest.cases {
            let store = CaseMeshStore(caseDirectory: project.caseDirectory(entry.id))
            for meshID in (try? store.repairInterruptedCommit()) ?? [] {
                issues.append(.repairedMeshCommit(caseID: entry.id, meshID: meshID))
            }
        }
        return (project, issues)
    }

    /// Writes the manifest (atomic replace) with `modified` set to now. On failure the in-memory project keeps the
    /// change and the caller offers to save again (section 4, rule 4).
    public func save(_ project: inout Project) throws {
        project.manifest.modified = AeroJSON.stored(now())
        try project.manifest.encoded().write(to: project.manifestURL, options: .atomic)
    }

    public func rename(_ project: inout Project, to name: String) throws {
        project.manifest.name = try Self.validatedName(name)
        try save(&project)
    }

    @discardableResult
    public func addCase(named name: String, caseJSON: Data, to project: inout Project) throws -> CaseEntry {
        let name = try Self.validatedName(name, what: "A case name")
        let id = CaseEntry.makeID(avoiding: Set(project.manifest.cases.map(\.id))
            .union(existingCaseDirectoryNames(project)))
        try FileManager.default.createDirectory(at: project.caseDirectory(id), withIntermediateDirectories: true)
        do {
            try caseJSON.write(to: project.caseFile(id), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: project.caseDirectory(id))
            throw error
        }
        let time = now()
        let entry = CaseEntry(id: id, name: name, created: time, modified: time)
        project.manifest.cases.append(entry)
        try save(&project)
        return entry
    }

    public func renameCase(_ id: String, to name: String, in project: inout Project) throws {
        let name = try Self.validatedName(name, what: "A case name")
        guard let index = project.manifest.cases.firstIndex(where: { $0.id == id }) else {
            throw ProjectError.unknownCase(id)
        }
        project.manifest.cases[index].name = name
        project.manifest.cases[index].modified = AeroJSON.stored(now())
        try save(&project)
    }

    /// Replaces a case's `case.json` atomically (app-geometry.md, section 5, rule 7). The manifest is not touched.
    public func writeCaseFile(_ id: String, json: Data, in project: Project) throws {
        guard project.manifest.cases.contains(where: { $0.id == id }) else { throw ProjectError.unknownCase(id) }
        try json.write(to: project.caseFile(id), options: .atomic)
    }

    /// Records that a case changed: its `modified` in the manifest, then the manifest written.
    public func touchCase(_ id: String, in project: inout Project) throws {
        guard let index = project.manifest.cases.firstIndex(where: { $0.id == id }) else {
            throw ProjectError.unknownCase(id)
        }
        project.manifest.cases[index].modified = AeroJSON.stored(now())
        try save(&project)
    }

    /// Moves `cases/<id>` to the Trash, then drops the case from the manifest. The last case cannot be removed.
    public func removeCase(_ id: String, from project: inout Project) throws {
        guard let index = project.manifest.cases.firstIndex(where: { $0.id == id }) else {
            throw ProjectError.unknownCase(id)
        }
        guard project.manifest.cases.count > 1 else { throw ProjectError.lastCase }
        let directory = project.caseDirectory(id)
        if FileManager.default.fileExists(atPath: directory.path) { try trash(directory) }
        project.manifest.cases.remove(at: index)
        try save(&project)
    }

    /// Sets (or, with `nil`, clears) a project override; the registry decides whether the setting allows one.
    public func setOverride(_ key: String, to value: SettingValue?, registry: SettingsRegistry,
                            in project: inout Project) throws {
        guard let definition = registry.definition(key), definition.scope == .globalAndProject else {
            throw ProjectError.settingNotOverridable(key)
        }
        if let value {
            if let problem = definition.problem(with: value) { throw ProjectError.invalidSetting(problem) }
            project.manifest.settings[key] = value
        } else {
            project.manifest.settings[key] = nil
        }
        try save(&project)
    }

    private func existingCaseDirectoryNames(_ project: Project) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: project.casesDirectory.path)) ?? [])
    }
}
