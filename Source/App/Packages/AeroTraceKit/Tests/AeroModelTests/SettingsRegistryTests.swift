import Foundation
import Testing
@testable import AeroModel

@Test func standardRegistryIsConsistent() {
    let registry = SettingsRegistry.standard(environment: [:])
    #expect(registry.definitions.map(\.key) == [SettingKey.appearanceTheme, SettingKey.workspaceRoot, SettingKey.lowSpaceWarningGB,
                                                 SettingKey.checkIntervalSeconds, SettingKey.recentLimit,
                                                 SettingKey.reopenLast, SettingKey.loggingLevel])
    for definition in registry.definitions {
        if let value = definition.defaultValue { #expect(definition.problem(with: value) == nil, "\(definition.key)") }
    }
    #expect(registry.definition(SettingKey.workspaceRoot)?.defaultValue == nil)
    #expect(registry.definition(SettingKey.lowSpaceWarningGB)?.scope == .globalAndProject)
    #expect(registry.definitions.filter { $0.scope == .globalAndProject }.count == 1)
}

@Test func workspaceRootDefaultComesFromTheEnvironment() {
    #expect(SettingsRegistry.standard(environment: ["AEROTRACE_ROOT": "/Volumes/X/aerotrace"])
        .definition(SettingKey.workspaceRoot)?.defaultValue == .string("/Volumes/X/aerotrace"))
    #expect(SettingsRegistry.standard(environment: ["AEROTRACE_ROOT": "relative"])
        .definition(SettingKey.workspaceRoot)?.defaultValue == nil)
}

@Test func settingProblems() throws {
    let registry = SettingsRegistry.standard(environment: [:])
    let low = try #require(registry.definition(SettingKey.lowSpaceWarningGB))
    #expect(low.problem(with: .integer(10)) == nil)
    #expect(low.problem(with: .integer(0))?.contains("between 1 and 1000 GB") == true)
    #expect(low.problem(with: .string("10")) != nil)
    let level = try #require(registry.definition(SettingKey.loggingLevel))
    #expect(level.problem(with: .string("warning")) == nil)
    #expect(level.problem(with: .string("loud")) != nil)
    let root = try #require(registry.definition(SettingKey.workspaceRoot))
    #expect(root.problem(with: .string("/tmp")) == nil)
    #expect(root.problem(with: .string("tmp")) != nil)
    #expect(root.problem(with: .string("")) != nil)
    #expect(registry.definition(SettingKey.reopenLast)?.problem(with: .integer(1)) != nil)
}

@Test func settingsSearch() {
    let registry = SettingsRegistry.standard(environment: [:])
    #expect(registry.search("").count == registry.definitions.count)
    #expect(registry.search("free space").map(\.key).contains(SettingKey.lowSpaceWarningGB))
    #expect(registry.search("GB").map(\.key) == [SettingKey.lowSpaceWarningGB])
    #expect(registry.search("LÖG level").map(\.key) == [SettingKey.loggingLevel])
    #expect(registry.search("storage interval").map(\.key) == [SettingKey.checkIntervalSeconds])
    #expect(registry.search("nothing-like-this").isEmpty)
}

@Test func settingValueJSON() {
    #expect(SettingValue(json: .number(3)) == .integer(3))
    #expect(SettingValue(json: .number(2.5)) == .number(2.5))
    #expect(SettingValue(json: .null) == nil)
    #expect(SettingValue.integer(4).json == .number(4))
}
