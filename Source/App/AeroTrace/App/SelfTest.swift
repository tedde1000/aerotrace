import AeroApp
import AeroModel
import AeroServices
import Foundation

/// Headless checks of the app binary: the embedded core through the bridge, and the shell's services as the app
/// links them (`Documentation/reports/app-shell.md`, section 10). Prints one JSON document; returns the exit code.
/// DIR must be a folder F-Secure DeepGuard does not watch, such as the temp folder: it blocks AeroTrace from writing
/// in the home folder and from using other drives (D-023).
@MainActor
enum SelfTest {
    private struct Check {
        var name: String
        var ok: Bool
        var detail: String
    }

    static func run(arguments: [String]) async -> Int32 {
        guard let first = arguments.first, first.hasPrefix("/") else {
            FileHandle.standardError.write(Data("usage: AeroTrace --self-test DIR [--report-storage PATH]\n".utf8))
            return 2
        }
        let directory = URL(fileURLWithPath: first, isDirectory: true)
        var reportPath: String?
        if let index = arguments.firstIndex(of: "--report-storage"), index + 1 < arguments.count {
            reportPath = arguments[index + 1]
        }
        var checks: [Check] = []
        func check(_ name: String, _ body: () async throws -> String) async {
            do {
                checks.append(Check(name: name, ok: true, detail: try await body()))
            } catch {
                checks.append(Check(name: name, ok: false, detail: "\(error)"))
            }
        }
        struct Failed: Error, CustomStringConvertible { let description: String }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw Failed(description: message) } }

        let core = CoreBridge()
        await check("core.version") {
            try require(!core.version().isEmpty, "empty version")
            return core.version()
        }
        await check("core.buildInfo") { String(decoding: try core.buildInfoJSON(), as: UTF8.self) }
        await check("core.defaultCaseValidates") {
            let result = CaseValidation.parse(try core.validateCaseJSON(try core.defaultCaseJSON()))
            try require(result.ok && result.failure == nil, "default case: \(result)")
            return "ok, \(result.warnings) warning(s)"
        }

        let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "self-test")
        await check("storage.selfTestFolder") {
            let status = StorageMonitor().check(path: directory.path, lowSpaceBytes: 0, checkAccess: true)
            try require(status.isUsable, status.summary)
            return status.summary
        }
        await check("project.create") {
            try require(await model.newProject(named: "Self test", in: directory), model.alert?.message ?? "not created")
            let project = try model.project.unwrap("no project open")
            try require(model.cases.count == 1 && model.cases[0].validation?.ok == true, "\(model.cases)")
            return project.url.path
        }
        await check("project.casesAndReopen") {
            await model.addCase(named: "Second")
            let second = try model.cases.last.unwrap("no second case").id
            await model.renameCase(second, to: "Renamed")
            let project = try model.project.unwrap("no project open")
            let reopened = try ProjectStore().open(project.url)
            try require(reopened.0 == project && reopened.1.isEmpty, "reopened project differs")
            return reopened.0.manifest.cases.map(\.name).joined(separator: ", ")
        }
        await check("settings.projectOverride") {
            model.setProjectOverride(SettingKey.lowSpaceWarningGB, to: .integer(20))
            let manifest = try model.project.unwrap("no project open").manifest
            let resolved = model.settings.resolved(SettingKey.lowSpaceWarningGB, project: manifest)
            try require(resolved.value == .integer(20) && resolved.source == .project, "\(resolved)")
            return "project value used"
        }
        await check("mesh.keepAndReuse") {
            let project = try model.project.unwrap("no project open")
            let store = CaseMeshStore(caseDirectory: project.caseDirectory(project.manifest.cases[0].id))
            func stage(_ domain: String) throws {
                let staging = try store.prepareStaging()
                try Data("solid s\nendsolid s\n".utf8).write(to: staging.appendingPathComponent("surface.stl"))
                try Data(domain.utf8).write(to: staging.appendingPathComponent("domain.geo"))
            }
            try stage("Merge \"surface.stl\";")
            guard case .mesh(let id, .noKeptMesh) = try store.decide(mesher: "self-test") else { throw Failed(description: "no mesh decision") }
            try Data("NDIME= 3\n".utf8).write(to: store.stagingDirectory.appendingPathComponent("mesh.su2"))
            try require(try store.commit(mesher: "self-test").id == id, "commit gave another ID")
            try stage("Merge \"surface.stl\";")
            try require(try store.decide(mesher: "self-test") == .reuse(meshID: id), "same inputs not reused")
            try stage("Mesh.MeshSizeMax = 1;")
            guard case .mesh(let other, _) = try store.decide(mesher: "self-test"), other != id else {
                throw Failed(description: "changed domain.geo reused the mesh")
            }
            try store.discardStaging()
            return id
        }

        var reported: [String: String] = [:]
        if let reportPath {
            let status = StorageMonitor().check(path: reportPath, lowSpaceBytes: 0, checkAccess: true)
            reported["storage"] = "\(reportPath): \(status.state) — \(status.summary)"
        }
        model.closeProject()

        let ok = checks.allSatisfy(\.ok)
        let document: [String: Any] = [
            "ok": ok,
            "checks": checks.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] },
            "reported": reported,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        return ok ? 0 : 1
    }
}

private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped {
        guard let value = self else { throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        return value
    }
}
