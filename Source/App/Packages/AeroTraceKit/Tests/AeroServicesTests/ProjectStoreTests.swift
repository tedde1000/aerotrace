import AeroModel
import Foundation
import Testing
@testable import AeroServices

private let caseJSON = Data(#"{"schema":1,"flow":{"speed":30}}"#.utf8)

private final class TrashLog: @unchecked Sendable {
    var trashed: [URL] = []
}

private func store(_ log: TrashLog = TrashLog(), into folder: URL? = nil) -> ProjectStore {
    ProjectStore(trash: { url in
        log.trashed.append(url)
        if let folder { try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(UUID().uuidString)) }
        else { try FileManager.default.removeItem(at: url) }
    }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
}

@Test func createWritesTheTreeAndTheCoreCase() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let project = try store().create(name: "  Wing study ", in: tmp.url, createdBy: "test", firstCaseJSON: caseJSON)
    #expect(project.url.lastPathComponent == "Wing study.aerotrace")
    #expect(project.manifest.name == "Wing study")
    for folder in ["geometry", "cases", "views", "exports"] {
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent(folder).path))
    }
    let first = try #require(project.manifest.cases.first)
    #expect(first.name == "Case 1")
    #expect(try Data(contentsOf: project.caseFile(first.id)) == caseJSON)
    let (reopened, issues) = try store().open(project.url)
    #expect(reopened == project)
    #expect(issues.isEmpty)
}

@Test func createRefusesBadNamesAndPlaces() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    for bad in ["", "   ", "a/b", "a:b", ".hidden", String(repeating: "x", count: 101)] {
        #expect(throws: ProjectError.self) { try store().create(name: bad, in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON) }
    }
    _ = try store().create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    #expect(throws: ProjectError.alreadyExists(tmp.url.appendingPathComponent("P.aerotrace").path)) {
        try store().create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    }
    let file = try tmp.file("plain", "x")
    #expect(throws: ProjectError.notADirectory(file.path)) {
        try store().create(name: "Q", in: file, createdBy: "t", firstCaseJSON: caseJSON)
    }
    #expect(throws: ProjectError.notADirectory(tmp.url.appendingPathComponent("absent").path)) {
        try store().create(name: "Q", in: tmp.url.appendingPathComponent("absent"), createdBy: "t", firstCaseJSON: caseJSON)
    }
}

@Test func openReportsMissingAndUnlistedCases() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let project = try store().create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    let id = project.manifest.cases[0].id
    try FileManager.default.removeItem(at: project.caseFile(id))
    try FileManager.default.createDirectory(at: project.casesDirectory.appendingPathComponent("case-ffffffff"),
                                            withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: project.casesDirectory.appendingPathComponent(".hidden"),
                                            withIntermediateDirectories: true)
    let (_, issues) = try store().open(project.url)
    #expect(issues == [.missingCase(id: id, name: "Case 1"), .unlistedCaseDirectory(name: "case-ffffffff")])
    #expect(throws: ProjectError.notAProject(tmp.url.path)) { try store().open(tmp.url) }
    #expect(throws: ProjectError.notAProject(tmp.url.appendingPathComponent("none").path)) {
        try store().open(tmp.url.appendingPathComponent("none"))
    }
}

@Test func openRefusesANewerSchema() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let project = try store().create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    let text = try String(contentsOf: project.manifestURL, encoding: .utf8)
        .replacingOccurrences(of: "\"schema\" : 1", with: "\"schema\" : 7")
    try Data(text.utf8).write(to: project.manifestURL)
    #expect(throws: ProjectFormatError.newerSchema(7)) { try store().open(project.url) }
}

@Test func caseChangesAreWrittenAtOnce() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let trash = try TemporaryDirectory(); defer { trash.cleanUp() }
    let log = TrashLog()
    let s = store(log, into: trash.url)
    var project = try s.create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    let added = try s.addCase(named: "High alpha", caseJSON: Data("{}".utf8), to: &project)
    #expect(CaseEntry.isValidID(added.id))
    #expect(try s.open(project.url).0 == project)
    try s.renameCase(added.id, to: "Alpha 10", in: &project)
    #expect(try s.open(project.url).0.manifest.cases.map(\.name) == ["Case 1", "Alpha 10"])
    try s.rename(&project, to: "Renamed")
    #expect(try s.open(project.url).0.manifest.name == "Renamed")
    let first = project.manifest.cases[0].id
    try s.removeCase(first, from: &project)
    #expect(log.trashed.map(\.lastPathComponent) == [first])
    #expect(!FileManager.default.fileExists(atPath: project.caseDirectory(first).path))
    #expect(try s.open(project.url).0.manifest.cases.map(\.id) == [added.id])
    #expect(throws: ProjectError.lastCase) { try s.removeCase(added.id, from: &project) }
    #expect(throws: ProjectError.unknownCase("case-00000000")) { try s.renameCase("case-00000000", to: "x", in: &project) }
    #expect(throws: ProjectError.self) { try s.renameCase(added.id, to: "", in: &project) }
}

@Test func unknownKeysSurviveAChange() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let s = store()
    var project = try s.create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    let text = try String(contentsOf: project.manifestURL, encoding: .utf8)
        .replacingOccurrences(of: "\"format\"", with: "\"future\" : {\"k\" : 1},\n  \"format\"")
    try Data(text.utf8).write(to: project.manifestURL)
    project = try s.open(project.url).0
    try s.addCase(named: "Two", caseJSON: caseJSON, to: &project)
    #expect(try s.open(project.url).0.manifest.extra["future"] == .object(["k": .number(1)]))
}

@Test func overridesFollowTheRegistry() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let s = store()
    let registry = SettingsRegistry.standard(environment: [:])
    var project = try s.create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    try s.setOverride(SettingKey.lowSpaceWarningGB, to: .integer(50), registry: registry, in: &project)
    #expect(try s.open(project.url).0.manifest.settings[SettingKey.lowSpaceWarningGB] == .integer(50))
    #expect(throws: ProjectError.settingNotOverridable(SettingKey.recentLimit)) {
        try s.setOverride(SettingKey.recentLimit, to: .integer(3), registry: registry, in: &project)
    }
    #expect(throws: ProjectError.self) {
        try s.setOverride(SettingKey.lowSpaceWarningGB, to: .integer(0), registry: registry, in: &project)
    }
    try s.setOverride(SettingKey.lowSpaceWarningGB, to: nil, registry: registry, in: &project)
    #expect(try s.open(project.url).0.manifest.settings.isEmpty)
}

@Test func aFailedWriteKeepsTheChangeInMemory() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let s = store()
    var project = try s.create(name: "P", in: tmp.url, createdBy: "t", firstCaseJSON: caseJSON)
    try setMode(0o555, project.url)
    #expect(throws: (any Error).self) { try s.rename(&project, to: "New name") }
    #expect(project.manifest.name == "New name")
    try setMode(0o755, project.url)
    try s.save(&project)
    #expect(try s.open(project.url).0.manifest.name == "New name")
}
