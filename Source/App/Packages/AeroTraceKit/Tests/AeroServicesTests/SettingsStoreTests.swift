import AeroModel
import Foundation
import Testing
@testable import AeroServices

private final class Reports: @unchecked Sendable {
    var items: [String] = []
}

@Test func resolutionOrder() throws {
    let backend = MemoryBackend()
    let reports = Reports()
    let settings = SettingsStore(registry: .standard(environment: [:]), backend: backend,
                                 onInvalidValue: { key, _ in reports.items.append(key) })
    let key = SettingKey.lowSpaceWarningGB
    #expect(settings.resolved(key, project: nil) == (.integer(10), .defaultValue))
    try settings.set(key, to: .integer(25))
    #expect(settings.resolved(key, project: nil) == (.integer(25), .user))
    var manifest = ProjectManifest(name: "P", created: .now, createdBy: "t")
    manifest.settings[key] = .integer(70)
    #expect(settings.resolved(key, project: manifest) == (.integer(70), .project))
    // A project value for a global-only setting is not used.
    manifest.settings[SettingKey.recentLimit] = .integer(2)
    #expect(settings.integer(SettingKey.recentLimit, project: manifest) == 10)
    // An unusable project value is ignored and reported.
    manifest.settings[key] = .integer(-1)
    #expect(settings.resolved(key, project: manifest) == (.integer(25), .user))
    #expect(reports.items == [key])
    settings.reset(key)
    #expect(settings.source(key) == .defaultValue)
    #expect(settings.resolved(SettingKey.workspaceRoot, project: nil) == (nil, .unset))
    #expect(settings.resolved("no.such.key", project: nil) == (nil, .unset))
}

@Test func invalidStoredValuesAreIgnored() {
    let backend = MemoryBackend([SettingKey.lowSpaceWarningGB: "ten", SettingKey.recentLimit: 99,
                                 SettingKey.loggingLevel: "loud", SettingKey.reopenLast: false])
    let reports = Reports()
    let settings = SettingsStore(registry: .standard(environment: [:]), backend: backend,
                                 onInvalidValue: { key, _ in reports.items.append(key) })
    #expect(settings.integer(SettingKey.lowSpaceWarningGB) == 10)
    #expect(settings.integer(SettingKey.recentLimit) == 10)
    #expect(settings.string(SettingKey.loggingLevel) == "info")
    #expect(settings.bool(SettingKey.reopenLast) == false)
    #expect(reports.items == [SettingKey.lowSpaceWarningGB, SettingKey.recentLimit, SettingKey.loggingLevel])
}

@Test func settingRefusals() {
    let settings = SettingsStore(registry: .standard(environment: [:]), backend: MemoryBackend())
    #expect(throws: SettingError.unknown("x")) { try settings.set("x", to: .bool(true)) }
    #expect(throws: SettingError.self) { try settings.set(SettingKey.checkIntervalSeconds, to: .integer(1)) }
    #expect(throws: SettingError.self) { try settings.set(SettingKey.workspaceRoot, to: .string("relative")) }
    #expect(throws: Never.self) { try settings.set(SettingKey.workspaceRoot, to: .string("/tmp/w")) }
    #expect(settings.string(SettingKey.workspaceRoot) == "/tmp/w")
}

@Test func userDefaultsBackendRoundTrip() throws {
    let suite = "aerotrace-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = SettingsStore(registry: .standard(environment: [:]), backend: UserDefaultsBackend(defaults))
    try settings.set(SettingKey.reopenLast, to: .bool(false))
    try settings.set(SettingKey.recentLimit, to: .integer(3))
    try settings.set(SettingKey.loggingLevel, to: .string("debug"))
    #expect(settings.bool(SettingKey.reopenLast) == false)
    #expect(settings.integer(SettingKey.recentLimit) == 3)
    #expect(settings.string(SettingKey.loggingLevel) == "debug")
}

@Test func recentProjects() {
    let recents = RecentProjects(backend: MemoryBackend())
    let a = URL(fileURLWithPath: "/p/A.aerotrace"), b = URL(fileURLWithPath: "/p/B.aerotrace")
    let c = URL(fileURLWithPath: "/p/C.aerotrace")
    recents.add(a, limit: 2)
    recents.add(b, limit: 2)
    recents.add(a, limit: 2)
    #expect(recents.list(limit: 10).map(\.path) == [a.path, b.path])
    recents.add(c, limit: 2)
    #expect(recents.list(limit: 10).map(\.path) == [c.path, a.path])
    #expect(recents.list(limit: 1).map(\.path) == [c.path])
    recents.remove(c)
    #expect(recents.list(limit: 10).map(\.path) == [a.path])
    #expect(recents.lastOpen == nil)
    recents.lastOpen = b
    #expect(recents.lastOpen?.path == b.path)
    recents.lastOpen = nil
    #expect(recents.lastOpen == nil)
}
