import AeroModel
import Foundation
import Testing
@testable import AeroServices

/// Writes what `aero_meshing_prepare` would write into the staging folder.
private func stage(_ store: CaseMeshStore, surface: String = "solid wing", domain: String = "Merge \"surface.stl\";",
                   mode: String = "auto") throws {
    let staging = try store.prepareStaging()
    try Data(surface.utf8).write(to: staging.appendingPathComponent("surface.stl"))
    try Data(domain.utf8).write(to: staging.appendingPathComponent("domain.geo"))
    try Data(#"{"case":{"reference":{"mode":"\#(mode)","length":1.0}},"plan":{}}"#.utf8)
        .write(to: staging.appendingPathComponent("mesh-inputs.json"))
}

/// What Gmsh and the host would add after a successful run.
private func finishMesh(_ store: CaseMeshStore, cells: Int = 91622) throws {
    try Data("NDIME= 3\n".utf8).write(to: store.stagingDirectory.appendingPathComponent("mesh.su2"))
    try Data(#"{"ok":true,"cells":\#(cells),"verdict":"acceptable"}"#.utf8)
        .write(to: store.stagingDirectory.appendingPathComponent("mesh-report.json"))
}

private let gmsh = "gmsh 4.15.2 [python3 gmsh-run.py]"

@Test func meshOnceThenReuse() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    guard case .mesh(let id, .noKeptMesh) = try store.decide(mesher: gmsh) else { Issue.record("expected mesh"); return }
    #expect(throws: MeshStoreError.noMesh(store.stagingDirectory.appendingPathComponent("mesh.su2").path)) {
        try store.commit(mesher: gmsh)
    }
    try finishMesh(store)
    let kept = try store.commit(mesher: gmsh)
    #expect(kept.id == id)
    #expect(kept.cells == 91622)
    #expect(kept.verdict == "acceptable")
    #expect(!FileManager.default.fileExists(atPath: store.stagingDirectory.path))
    #expect(FileManager.default.fileExists(atPath: store.meshDirectory(id).appendingPathComponent("mesh-key.json").path))
    // The same inputs again: reuse, and the staging folder can go.
    try stage(store)
    #expect(try store.decide(mesher: gmsh) == .reuse(meshID: id))
    try store.discardStaging()
    #expect(store.keptMeshes().map(\.id) == [id])
    // A complete mesh is never replaced.
    try stage(store)
    try finishMesh(store, cells: 5)
    #expect(throws: MeshStoreError.alreadyKept(id)) { try store.commit(mesher: gmsh) }
    #expect(store.keptMesh(id)?.cells == 91622)
}

@Test func everyInputChangeMeshesAgain() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    try finishMesh(store)
    let first = try store.commit(mesher: gmsh).id
    try stage(store, domain: "Mesh.MeshSizeMax = 2;")
    guard case .mesh(let second, .noKeptMesh) = try store.decide(mesher: gmsh) else { Issue.record("domain"); return }
    try stage(store, surface: "solid other")
    guard case .mesh(let third, .noKeptMesh) = try store.decide(mesher: gmsh) else { Issue.record("surface"); return }
    try stage(store)
    guard case .mesh(let fourth, .noKeptMesh) = try store.decide(mesher: "gmsh 4.16.0") else { Issue.record("mesher"); return }
    #expect(Set([first, second, third, fourth]).count == 4)
    // Back to the first inputs: the first mesh is found again (an alpha polar reuses one mesh, D-022).
    try stage(store)
    #expect(try store.decide(mesher: gmsh) == .reuse(meshID: first))
}

@Test func incompleteKeptMeshIsReplaced() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    try finishMesh(store)
    let id = try store.commit(mesher: gmsh).id
    try FileManager.default.removeItem(at: store.meshDirectory(id).appendingPathComponent("mesh.su2"))
    #expect(store.keptMeshes().isEmpty)
    try stage(store)
    #expect(try store.decide(mesher: gmsh) == .mesh(meshID: id, reason: .keptMeshIncomplete))
    try finishMesh(store, cells: 7)
    #expect(try store.commit(mesher: gmsh).cells == 7)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.meshesDirectory.path).sorted() == [id])
    // A key that does not match its folder counts as incomplete too.
    try Data("{}".utf8).write(to: store.meshDirectory(id).appendingPathComponent("mesh-key.json"))
    try stage(store)
    #expect(try store.decide(mesher: gmsh) == .mesh(meshID: id, reason: .keptMeshIncomplete))
    // Its mesh.su2 is not deleted by the next commit: it is kept aside (a run may use it).
    try finishMesh(store, cells: 9)
    #expect(try store.commit(mesher: gmsh).cells == 9)
    let names = try FileManager.default.contentsOfDirectory(atPath: store.meshesDirectory.path)
    let superseded = try #require(names.first { $0.hasPrefix(".superseded-\(id)-") })
    #expect(CaseMeshStore.fileSize(store.meshesDirectory.appendingPathComponent(superseded).appendingPathComponent("mesh.su2")) > 0)
}

@Test func missingInputsAreErrors() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try store.prepareStaging()
    #expect(throws: MeshStoreError.missingInput("surface.stl")) { try store.decide(mesher: gmsh) }
}

@Test func interruptedCommitIsRepaired() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    try finishMesh(store)
    let id = try store.commit(mesher: gmsh).id
    // Crash after the new mesh was renamed into place: the aside copy is removed.
    let aside = store.meshesDirectory.appendingPathComponent(".replaced-\(id)", isDirectory: true)
    try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: false)
    #expect(try store.repairInterruptedCommit() == [id])
    #expect(!FileManager.default.fileExists(atPath: aside.path))
    // Crash before it: the aside copy is put back.
    try FileManager.default.moveItem(at: store.meshDirectory(id), to: aside)
    #expect(try store.repairInterruptedCommit() == [id])
    #expect(store.keptMesh(id) != nil)
    #expect(try store.repairInterruptedCommit().isEmpty)
}

@Test func openRepairsAndReports() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let projects = ProjectStore(trash: { try FileManager.default.removeItem(at: $0) })
    let project = try projects.create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: Data("{}".utf8))
    let caseID = project.manifest.cases[0].id
    let store = CaseMeshStore(caseDirectory: project.caseDirectory(caseID))
    try stage(store)
    try finishMesh(store)
    let id = try store.commit(mesher: gmsh).id
    try FileManager.default.moveItem(at: store.meshDirectory(id),
                                     to: store.meshesDirectory.appendingPathComponent(".replaced-\(id)"))
    let (_, issues) = try projects.open(project.url)
    #expect(issues == [.repairedMeshCommit(caseID: caseID, meshID: id)])
    #expect(store.keptMesh(id) != nil)
}

@Test func hashIsStreamed() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let big = tmp.url.appendingPathComponent("big")
    try Data(repeating: 0x61, count: 3 << 20).write(to: big)
    // sha256 of 3 MiB of "a", computed independently with shasum.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
    process.arguments = ["-a", "256", big.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    let expected = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).prefix(64)
    #expect(try CaseMeshStore.sha256(of: big) == String(expected))
}

/// D-027: equal surface.stl and domain.geo made in manual mode, then needed in auto mode (D-025 rule 2 would refuse the
/// manual mesh): a second mesh is made and kept; each mode then reuses its own.
@Test func referenceModeMeshesAgain() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store, mode: "manual")
    try finishMesh(store)
    let manual = try store.commit(mesher: gmsh).id
    try stage(store, mode: "auto")
    guard case .mesh(let auto, .noKeptMesh) = try store.decide(mesher: gmsh) else {
        Issue.record("the auto-mode inputs reused the manual-mode mesh")
        return
    }
    #expect(auto != manual)
    try finishMesh(store)
    #expect(try store.commit(mesher: gmsh).id == auto)
    #expect(Set(store.keptMeshes().map(\.id)) == [manual, auto])
    #expect(store.keptMesh(auto)?.key.referenceMode == "auto")
    try stage(store, mode: "manual")
    #expect(try store.decide(mesher: gmsh) == .reuse(meshID: manual))
}

/// The user's P6 decision 2: the commit leaves mesh-inputs.json beside mesh.su2, and a kept mesh without it is never
/// reused.
@Test func keptMeshNeedsItsInputsRecord() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    try finishMesh(store)
    let id = try store.commit(mesher: gmsh).id
    let inputs = store.meshDirectory(id).appendingPathComponent(CaseMeshStore.inputsFile)
    #expect(CaseMeshStore.referenceMode(inputs: inputs) == "auto")
    #expect(FileManager.default.fileExists(atPath: store.meshDirectory(id).appendingPathComponent("mesh.su2").path))
    try FileManager.default.removeItem(at: inputs)
    #expect(store.keptMesh(id) == nil)
    #expect(store.keptMeshes().isEmpty)
    try stage(store)
    #expect(try store.decide(mesher: gmsh) == .mesh(meshID: id, reason: .keptMeshIncomplete))
}

@Test func stagingWithoutAReferenceModeIsRefused() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let store = CaseMeshStore(caseDirectory: tmp.url)
    try stage(store)
    try Data("{}".utf8).write(to: store.stagingDirectory.appendingPathComponent(CaseMeshStore.inputsFile))
    #expect(throws: MeshStoreError.missingInput(CaseMeshStore.inputsFile)) { try store.decide(mesher: gmsh) }
    try FileManager.default.removeItem(at: store.stagingDirectory.appendingPathComponent(CaseMeshStore.inputsFile))
    #expect(throws: MeshStoreError.missingInput(CaseMeshStore.inputsFile)) { try store.decide(mesher: gmsh) }
}
