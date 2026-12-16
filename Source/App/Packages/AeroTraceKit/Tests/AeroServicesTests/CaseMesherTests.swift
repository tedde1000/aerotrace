import AeroModel
import Darwin
import Foundation
import Testing
@testable import AeroServices

struct FakeCoreError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// The core's meshing calls for `CaseMesher` tests. Prepare writes the three inputs, with the reference mode recorded
/// as the core does, and returns a `/bin/sh -c` job that the real `ProcessEngineRunner` runs (review, session 19:
/// no fake runner). Parse output follows `aerocore.h`'s rules for the lines the scripts print.
struct FakeMeshingCore: MeshingCore {
    var script = Script.success
    var executable = "/bin/sh"
    var mode = "auto"
    var report = Script.goodReport
    var onPrepare: @Sendable () -> Void = {}
    var record: PrepareRecord? = nil

    func meshingPrepare(file: URL, caseJSON: Data, workDirectory: URL, toolsJSON: String) throws -> Data {
        onPrepare()
        record?.set(file: file, caseJSON: caseJSON, toolsJSON: toolsJSON)
        try Data("solid wing\nendsolid wing\n".utf8).write(to: workDirectory.appendingPathComponent("surface.stl"))
        try Data("Merge \"surface.stl\";\n".utf8).write(to: workDirectory.appendingPathComponent("domain.geo"))
        try Data(#"{"case":{"reference":{"mode":"\#(mode)","length":1.0}},"plan":{}}"#.utf8)
            .write(to: workDirectory.appendingPathComponent("mesh-inputs.json"))
        let spec: [String: Any] = ["tool": "gmsh", "executable": executable, "arguments": ["-c", script],
                                   "workingDirectory": workDirectory.path, "log": "gmsh-output.log",
                                   "outputs": ["mesh": "mesh.su2", "log": "gmsh.log"]]
        return try JSONSerialization.data(withJSONObject: spec)
    }

    func meshingParseOutput(_ text: String) throws -> Data {
        let starts = ["Meshing 1D...": 0.1, "Meshing 2D...": 0.3, "Meshing 3D...": 0.6]
        let ends = ["Done meshing 1D": 0.3, "Done meshing 2D": 0.6, "Done meshing 3D": 0.9]
        var events: [[String: Any]] = []
        for line in text.split(separator: "\n").map(String.init) {
            if line.hasPrefix("Info    : ") {
                let message = String(line.dropFirst(10))
                if let f = starts[message] ?? ends.first(where: { message.hasPrefix($0.key) })?.value {
                    events.append(["kind": "progress", "message": message, "fraction": f])
                }
            } else if line.hasPrefix("Warning : ") {
                events.append(["kind": "warning", "message": String(line.dropFirst(10)), "fraction": NSNull()])
            } else if line.hasPrefix("Error   : ") {
                events.append(["kind": "error", "message": String(line.dropFirst(10)), "fraction": NSNull()])
            }
        }
        return try JSONSerialization.data(withJSONObject: ["events": events])
    }

    func meshingReport(workDirectory: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: workDirectory.appendingPathComponent("mesh.su2").path) else {
            throw FakeCoreError(message: "file error: there is no mesh.su2")
        }
        return Data(report.utf8)
    }
}

enum Script {
    /// What Gmsh prints for a wing (the probe's capture, shortened), then the files it writes.
    static let success = #"""
        printf 'Info    : Meshing 1D...\nInfo    : Done meshing 1D (Wall 0.01s, CPU 0.01s)\nWarning : 2 elements remain invalid in surface 3\nInfo    : Meshing 3D...\nInfo    : Done meshing 3D (Wall 0.17s, CPU 0.60s)\n'
        printf 'NDIME= 3\n' > mesh.su2
        printf 'Info : Done\n' > gmsh.log
        """#
    static let goodReport = #"{"ok":true,"dimension":3,"nodes":15040,"cells":76706,"cellTypes":{"tetrahedron":76706},"verdict":"acceptable","issues":[]}"#
    static let unusableReport = #"{"ok":false,"dimension":3,"nodes":4,"cells":0,"cellTypes":{},"verdict":"unusable","issues":[{"severity":"error","code":"no_cells","path":"","message":"The mesh has no volume cells."}]}"#

    /// `success`, counting each run in `counter` (outside the staging folder).
    static func counted(_ counter: URL) -> String { "echo run >> '\(counter.path)'\n" + success }
}

/// Collects every status `CaseMesher` reports.
final class StatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [MeshingStatus] = []
    func add(_ status: MeshingStatus) { lock.withLock { items.append(status) } }
    var all: [MeshingStatus] { lock.withLock { items } }
}

/// Lets a fake core reach the mesher that calls it.
final class MesherBox: @unchecked Sendable {
    var mesher: CaseMesher?
}

private let tools = MeshingTools(wrapper: URL(fileURLWithPath: "/w/MeshingTools/gmsh-run.py"), gmshVersion: "4.15.2")

private func mesher(_ core: FakeMeshingCore, _ store: CaseMeshStore) -> CaseMesher {
    CaseMesher(core: core, runner: ProcessEngineRunner(killGrace: 2), store: store,
               request: .init(modelFile: URL(fileURLWithPath: "/p/geometry/wing.stl"), caseJSON: Data("{}".utf8),
                              caseID: "case-1", project: URL(fileURLWithPath: "/p/x.aerotrace"), tools: tools),
               pollInterval: 0.05)
}

private func exists(_ url: URL, _ name: String) -> Bool {
    FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path)
}

private func lines(_ url: URL) -> Int {
    ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").count
}

@Test func meshesThenReusesWithoutGmsh() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url.appendingPathComponent("case"))
    let counter = tmp.url.appendingPathComponent("runs.txt")
    let core = FakeMeshingCore(script: Script.counted(counter))
    let log = StatusLog()
    let final = await mesher(core, store).run(update: log.add)
    guard case .kept(let kept, reused: false) = final.phase else { Issue.record("not kept: \(final.phase)"); return }
    #expect(kept.id == final.meshID && kept.cells == 76706 && kept.verdict == "acceptable")
    #expect(kept.key.referenceMode == "auto" && kept.key.mesher == tools.mesher)
    let directory = store.meshDirectory(kept.id)
    for name in ["mesh.su2", "mesh-inputs.json", "mesh-key.json", "mesh-report.json", "gmsh-output.log", "gmsh.log"] {
        #expect(exists(directory, name), "\(name) missing beside the kept mesh")
    }
    #expect(!exists(directory, EngineJobRecord.fileName))
    #expect(!FileManager.default.fileExists(atPath: store.stagingDirectory.path))
    // The core's events: the last progress event, every warning; the log's lines.
    #expect(final.progress.fraction == 0.9 && final.progress.stage == "Done meshing 3D (Wall 0.17s, CPU 0.60s)")
    #expect(final.progress.warnings == ["2 elements remain invalid in surface 3"] && final.progress.errors.isEmpty)
    #expect(final.logTail.first == "Info    : Meshing 1D..." && final.logTail.count == 5)
    #expect(final.exit?.succeeded == true && final.pid == nil && final.notes.isEmpty)
    let phases = log.all.map(\.phase)
    #expect(phases.first == .preparing && phases.contains(.meshing) && phases.contains(.reporting))
    #expect(log.all.first { $0.phase == .meshing }?.pid != nil)
    #expect(phases.last == final.phase && phases.filter(\.isFinished).count == 1)
    // The same inputs again: the kept mesh, no Gmsh run, staging gone.
    let again = await mesher(core, store).run()
    #expect(again.phase == .kept(kept, reused: true) && again.meshID == kept.id && again.exit == nil)
    #expect(lines(counter) == 1)
    #expect(!FileManager.default.fileExists(atPath: store.stagingDirectory.path))
}

@Test func aModeSwitchMeshesAnew() async throws {
    // D-027: equal surface.stl and domain.geo in auto and manual mode give two meshes, both kept.
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let auto = await mesher(FakeMeshingCore(), store).run()
    let manual = await mesher(FakeMeshingCore(mode: "manual"), store).run()
    guard case .kept(let a, false) = auto.phase, case .kept(let m, false) = manual.phase else {
        Issue.record("expected two new meshes: \(auto.phase), \(manual.phase)"); return
    }
    #expect(a.id != m.id && m.key.referenceMode == "manual")
    #expect(Set(store.keptMeshes().map(\.id)) == [a.id, m.id])
}

@Test func cancelWhileGmshRunsKeepsNothing() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let action = mesher(FakeMeshingCore(script: "printf 'Info    : Meshing 1D...\\n'; exec sleep 30"), store)
    let log = StatusLog()
    let final = await action.run { status in
        log.add(status)
        if status.phase == .meshing, status.pid != nil { action.cancel() }  // the first meshing status
    }
    #expect(final.phase == .cancelled)
    #expect(final.exit?.cancelled == true && final.exit?.signalled == true && (final.exit?.seconds ?? 99) < 5)
    #expect(store.keptMeshes().isEmpty)
    #expect(exists(store.stagingDirectory, "gmsh-output.log") && exists(store.stagingDirectory, "mesh-inputs.json"))
    #expect(!exists(store.stagingDirectory, EngineJobRecord.fileName))
}

@Test func cancelBeforeGmshStartsNeverStartsIt() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let counter = tmp.url.appendingPathComponent("runs.txt")
    let box = MesherBox()
    var core = FakeMeshingCore(script: Script.counted(counter))
    core.onPrepare = { box.mesher?.cancel() }
    let action = mesher(core, store)
    box.mesher = action
    let final = await action.run()
    #expect(final.phase == .cancelled && final.exit == nil)
    #expect(exists(store.stagingDirectory, "domain.geo") && !exists(store.stagingDirectory, "gmsh-output.log"))
    #expect(!FileManager.default.fileExists(atPath: counter.path) && store.keptMeshes().isEmpty)
}

@Test func gmshErrorsFailAndKeepTheLog() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let exitOne = await mesher(FakeMeshingCore(
        script: "printf 'Error   : Unable to recover the edge 2-7 on curve 4\\n'; exit 1"), store).run()
    #expect(exitOne.phase == .failed("Gmsh ended with exit code 1: Unable to recover the edge 2-7 on curve 4"))
    #expect(exists(store.stagingDirectory, "gmsh-output.log") && store.keptMeshes().isEmpty)
    // An error event fails the run even with exit code 0 and a mesh.su2 (aerocore.h, aero_meshing_prepare).
    let errorEvent = await mesher(FakeMeshingCore(
        script: "printf 'Error   : No elements in volume 1\\n'; printf 'NDIME= 3\\n' > mesh.su2"), store).run()
    #expect(errorEvent.phase == .failed("Gmsh reported an error: No elements in volume 1"))
    #expect(exists(store.stagingDirectory, "mesh.su2") && store.keptMeshes().isEmpty)
}

@Test func anUnusableMeshIsNotKept() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let final = await mesher(FakeMeshingCore(report: Script.unusableReport), store).run()
    #expect(final.phase == .failed("The core judged the mesh unusable: The mesh has no volume cells."))
    #expect(exists(store.stagingDirectory, "mesh-report.json") && store.keptMeshes().isEmpty)
}

@Test func aLiveEngineInStagingBlocksMeshing() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let staging = try store.prepareStaging()
    let orphan = EngineJob(tool: "gmsh", executable: "/bin/sh", arguments: ["-c", "exec sleep 30"],
                           workingDirectory: staging, log: tmp.url.appendingPathComponent("orphan.log"))
    let running = try ProcessEngineRunner(killGrace: 2).start(orphan)
    try EngineJobRecord(job: orphan, pid: running.pid, project: "/p/x.aerotrace", caseID: "case-1").write(into: staging)
    let blocked = await mesher(FakeMeshingCore(), store).run()
    guard case .failed(let why) = blocked.phase else { Issue.record("not refused: \(blocked.phase)"); return }
    #expect(why.contains("PID \(running.pid)") && why.contains("still runs"))
    #expect(exists(staging, EngineJobRecord.fileName) && !exists(staging, "domain.geo"))  // staging untouched
    running.cancel()
    _ = await running.wait()
    // The record now names a dead process: a leftover, emptied by the next prepare.
    let after = await mesher(FakeMeshingCore(), store).run()
    if case .kept = after.phase {} else { Issue.record("not meshed after the orphan ended: \(after.phase)") }
}

@Test func aStartFailureIsReported() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let final = await mesher(FakeMeshingCore(executable: tmp.url.appendingPathComponent("no-gmsh").path), store).run()
    guard case .failed(let why) = final.phase else { Issue.record("not failed: \(final.phase)"); return }
    #expect(why.contains("could not be started") && store.keptMeshes().isEmpty)
}

@Test func theLastLineCountsWithoutANewline() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let script = "printf 'Info    : Meshing 3D...\\nInfo    : Done meshing 3D (Wall 0.1s)'; printf 'NDIME= 3\\n' > mesh.su2"
    let final = await mesher(FakeMeshingCore(script: script), store).run()
    #expect(final.progress.fraction == 0.9 && final.logTail.last == "Info    : Done meshing 3D (Wall 0.1s)")
}

// MARK: - MeshingTools

@Test func locateNamesWhatIsMissing() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    #expect(throws: MeshingToolsError.noWorkspace) { try MeshingTools.locate(workspace: nil) }
    let wrapper = tmp.url.appendingPathComponent("MeshingTools/gmsh-run.py")
    #expect(throws: MeshingToolsError.wrapperMissing(wrapper.path)) { try MeshingTools.locate(workspace: tmp.url) }
    _ = try tmp.file("MeshingTools/gmsh-run.py", "print('4.15.2')\n")
    #expect(throws: MeshingToolsError.pythonMissing("/no/python3")) {
        try MeshingTools.locate(workspace: tmp.url, python: "/no/python3")
    }
    let found = try MeshingTools.locate(workspace: tmp.url, python: "/bin/sh")
    #expect(found.python == "/bin/sh" && found.wrapper.path == wrapper.path)
}

@Test func toolsForThePrepareCall() throws {
    #expect(tools.mesher == "Gmsh 4.15.2 (SDK through /usr/bin/python3 gmsh-run.py), 4 threads")
    let object = try #require(try JSONSerialization.jsonObject(with: Data(tools.toolsJSON.utf8)) as? [String: Any])
    #expect(object["gmsh"] as? [String] == ["/usr/bin/python3", "-I", "/w/MeshingTools/gmsh-run.py"])
    #expect(object["threads"] as? Int == 4 && object["su2"] == nil && object.count == 2)
    #expect(MeshingTools.versionCommand(python: "/usr/bin/python3", wrapper: tools.wrapper)
            == ["/usr/bin/python3", "-I", "/w/MeshingTools/gmsh-run.py", "-version"])
}

@Test func versionFromTheWrapper() async throws {
    // The wrapper prints the version on stdout (checked on gmsh-run.py, session 19); `sh` stands in for it here.
    #expect(try await MeshingTools.readVersion(command: ["/bin/sh", "-c", "echo 4.15.2"]) == "4.15.2")
    #expect(try await MeshingTools.readVersion(command: ["/bin/sh", "-c", "printf 'note\\n4.15.2\\n\\n'; echo x >&2"])
            == "4.15.2")
    for script in ["echo hello", "exit 3", "echo 4", "echo 4..2"] {
        await #expect(throws: MeshingToolsError.self) { try await MeshingTools.readVersion(command: ["/bin/sh", "-c", script]) }
    }
    await #expect(throws: MeshingToolsError.self) { try await MeshingTools.readVersion(command: ["/no/such/python"]) }
    let start = Date()
    await #expect(throws: MeshingToolsError.self) {
        try await MeshingTools.readVersion(command: ["/bin/sh", "-c", "exec sleep 5"], timeout: 0.3)
    }
    #expect(Date().timeIntervalSince(start) < 3)
}

// MARK: - Review, session 19

/// What the fake core's prepare was given.
final class PrepareRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var values: (file: URL, caseJSON: Data, toolsJSON: String)?
    func set(file: URL, caseJSON: Data, toolsJSON: String) { lock.withLock { values = (file, caseJSON, toolsJSON) } }
    var last: (file: URL, caseJSON: Data, toolsJSON: String)? { lock.withLock { values } }
}

final class JobRecordBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: EngineJobRecord?
    func keepFirst(_ record: EngineJobRecord?) { lock.withLock { if value == nil { value = record } } }
    var record: EngineJobRecord? { lock.withLock { value } }
}

@Test func theLogIsReadWhileGmshRuns() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let go = tmp.url.appendingPathComponent("go")
    // Gmsh's first line, then a wait (at most 5 s) until the test has seen it as progress, then the rest.
    let script = "printf 'Info    : Meshing 1D...\\n'; i=0; while [ ! -e '\(go.path)' ] && [ $i -lt 100 ]; do sleep 0.05; "
        + "i=$((i+1)); done\n" + Script.success
    let prepared = PrepareRecord()
    var core = FakeMeshingCore(script: script)
    core.record = prepared
    let during = StatusLog(), jobs = JobRecordBox()
    let final = await mesher(core, store).run { status in
        guard status.phase == .meshing else { return }
        jobs.keepFirst(EngineJobRecord.read(in: store.stagingDirectory))
        if status.progress.fraction == 0.1 {
            during.add(status)
            FileManager.default.createFile(atPath: go.path, contents: nil)
        }
    }
    #expect(final.progress.fraction == 0.9)
    // Without the poll, the first line would only be read after the exit, together with the rest.
    let first = try #require(during.all.first)
    #expect(first.exit == nil && first.progress.stage == "Meshing 1D..." && first.logTail == ["Info    : Meshing 1D..."])
    let job = try #require(jobs.record)
    #expect(job.pid == first.pid && job.tool == "gmsh" && job.project == "/p/x.aerotrace" && job.caseID == "case-1")
    let call = try #require(prepared.last)
    #expect(call.toolsJSON == tools.toolsJSON && call.caseJSON == Data("{}".utf8) && call.file.path == "/p/geometry/wing.stl")
}

@Test func aReportFailureOrALateCancelKeepsNothing() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let noMesh = await mesher(FakeMeshingCore(script: "printf 'Info    : Meshing 3D...\\n'"), store).run()
    #expect(noMesh.phase == .failed("The core could not report on the mesh: file error: there is no mesh.su2"))
    #expect(exists(store.stagingDirectory, "gmsh-output.log") && store.keptMeshes().isEmpty)
    // Cancelled after Gmsh ended well, while the core reports: nothing kept, staging stays.
    let action = mesher(FakeMeshingCore(), store)
    let late = await action.run { if $0.phase == .reporting { action.cancel() } }
    #expect(late.phase == .cancelled && late.exit?.succeeded == true)
    #expect(exists(store.stagingDirectory, "mesh-report.json") && store.keptMeshes().isEmpty)
}

@Test func aCancelDuringPrepareAlsoStopsAReuse() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    guard case .kept(let kept, false) = await mesher(FakeMeshingCore(), store).run().phase else {
        Issue.record("not kept"); return
    }
    let box = MesherBox()
    var core = FakeMeshingCore()
    core.onPrepare = { box.mesher?.cancel() }
    let action = mesher(core, store)
    box.mesher = action
    #expect(await action.run().phase == .cancelled)
    #expect(store.keptMeshes().map(\.id) == [kept.id])
}

@Test func aSecondActionOnTheSameCaseIsRefused() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    let first = mesher(FakeMeshingCore(script: "exec sleep 30"), store)
    let second = StatusLog()
    let once = OneShot()
    let final = await first.run { status in
        guard status.phase == .meshing, once.fire() else { return }
        Task {
            second.add(await mesher(FakeMeshingCore(), store).run())
            first.cancel()
        }
    }
    #expect(final.phase == .cancelled)
    #expect(second.all.first?.phase == .failed("Another Mesh action of this case is still running."))
    #expect(exists(store.stagingDirectory, "gmsh-output.log"))  // the first's staging was not emptied
}

@Test func aMeshKeptMeanwhileIsUsedNotReplaced() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    // While the core reports, another process keeps a mesh from the same inputs (D-022: the first is used).
    let final = await mesher(FakeMeshingCore(), store).run { status in
        guard status.phase == .reporting, let key = try? store.stagedKey(mesher: tools.mesher) else { return }
        let directory = store.meshDirectory(key.meshID)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["mesh.su2", "mesh-inputs.json"] {
            try? FileManager.default.copyItem(at: store.stagingDirectory.appendingPathComponent(name),
                                              to: directory.appendingPathComponent(name))
        }
        try? AeroJSON.encoder().encode(key).write(to: directory.appendingPathComponent(MeshKey.fileName))
    }
    guard case .kept(let kept, reused: true) = final.phase else { Issue.record("not reused: \(final.phase)"); return }
    #expect(kept.id == final.meshID && final.exit?.succeeded == true)
    #expect(!FileManager.default.fileExists(atPath: store.stagingDirectory.path) && store.keptMeshes().count == 1)
}

@Test func aCrashedWrapperIsNotATimeout() async {
    do {
        _ = try await MeshingTools.readVersion(command: ["/bin/sh", "-c", "kill -KILL $$"])
        Issue.record("no error")
    } catch MeshingToolsError.versionUnknown(let detail) {
        #expect(detail.contains("stopped by signal 9") && !detail.contains("no answer"))
    } catch {
        Issue.record("\(error)")
    }
}
