import Foundation

/// A setting's value. Integral JSON numbers read as `integer`.
public enum SettingValue: Equatable, Hashable, Sendable, CustomStringConvertible {
    case bool(Bool)
    case integer(Int)
    case number(Double)
    case string(String)

    public init?(json: JSONValue) {
        switch json {
        case .bool(let value): self = .bool(value)
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 { self = .integer(Int(value)) } else { self = .number(value) }
        case .string(let value): self = .string(value)
        default: return nil
        }
    }

    public var json: JSONValue {
        switch self {
        case .bool(let value): return .bool(value)
        case .integer(let value): return .number(Double(value))
        case .number(let value): return .number(value)
        case .string(let value): return .string(value)
        }
    }

    public var description: String {
        switch self {
        case .bool(let value): return value ? "on" : "off"
        case .integer(let value): return String(value)
        case .number(let value): return String(value)
        case .string(let value): return value
        }
    }

    public var boolValue: Bool? { if case .bool(let v) = self { return v } else { return nil } }
    public var integerValue: Int? { if case .integer(let v) = self { return v } else { return nil } }
    public var stringValue: String? { if case .string(let v) = self { return v } else { return nil } }
}

public struct SettingChoice: Equatable, Hashable, Sendable {
    public let value: String
    public let title: String
    public init(_ value: String, _ title: String) {
        self.value = value
        self.title = title
    }
}

public enum SettingKind: Equatable, Sendable {
    case bool
    case integer(ClosedRange<Int>)
    case choice([SettingChoice])
    /// An absolute path of a directory.
    case directory
}

public enum SettingScope: Equatable, Sendable {
    case global
    /// Global, and a project may override it.
    case globalAndProject
}

public enum SettingCategory: String, CaseIterable, Sendable {
    case appearance, storage, projects, logging

    public var title: String {
        switch self {
        case .appearance: return "Appearance"
        case .storage: return "Storage"
        case .projects: return "Projects"
        case .logging: return "Logging"
        }
    }
}

/// A setting, declared once; the Settings section, its search, reset and project overrides come from this
/// (`Documentation/reports/app-shell.md`, section 5).
public struct SettingDefinition: Identifiable, Equatable, Sendable {
    public let key: String
    public let category: SettingCategory
    public let title: String
    public let description: String
    public let kind: SettingKind
    /// `nil` only for a directory that has no default (unset).
    public let defaultValue: SettingValue?
    public let unit: String?
    public let scope: SettingScope

    public var id: String { key }

    public init(key: String, category: SettingCategory, title: String, description: String, kind: SettingKind,
                defaultValue: SettingValue?, unit: String? = nil, scope: SettingScope = .global) {
        self.key = key
        self.category = category
        self.title = title
        self.description = description
        self.kind = kind
        self.defaultValue = defaultValue
        self.unit = unit
        self.scope = scope
    }

    /// `nil` when `value` is acceptable, otherwise why not.
    public func problem(with value: SettingValue) -> String? {
        switch (kind, value) {
        case (.bool, .bool): return nil
        case (.integer(let range), .integer(let number)):
            return range.contains(number)
                ? nil
                : "\(title) must be between \(range.lowerBound) and \(range.upperBound)\(unit.map { " " + $0 } ?? "")."
        case (.choice(let choices), .string(let text)):
            return choices.contains { $0.value == text }
                ? nil : "\(title) must be one of: \(choices.map(\.value).joined(separator: ", "))."
        case (.directory, .string(let path)):
            if path.isEmpty { return "\(title) needs a folder." }
            return path.hasPrefix("/") ? nil : "\(title) must be an absolute path."
        default:
            return "\(title) does not take the value \"\(value)\"."
        }
    }
}

/// Keys of the settings M3 declares.
public enum SettingKey {
    public static let appearanceTheme = "appearance.theme"
    public static let workspaceRoot = "storage.workspaceRoot"
    public static let lowSpaceWarningGB = "storage.lowSpaceWarningGB"
    public static let checkIntervalSeconds = "storage.checkIntervalSeconds"
    public static let recentLimit = "projects.recentLimit"
    public static let reopenLast = "projects.reopenLast"
    public static let loggingLevel = "logging.level"
}

public struct SettingsRegistry: Sendable {
    public let definitions: [SettingDefinition]
    private let byKey: [String: SettingDefinition]

    public init(_ definitions: [SettingDefinition]) {
        precondition(Set(definitions.map(\.key)).count == definitions.count, "duplicate setting key")
        self.definitions = definitions
        self.byKey = Dictionary(uniqueKeysWithValues: definitions.map { ($0.key, $0) })
    }

    public func definition(_ key: String) -> SettingDefinition? { byKey[key] }

    /// Definitions in which every word of `query` occurs in the key, title, description, category or unit
    /// (case- and diacritic-insensitive). An empty query matches everything.
    public func search(_ query: String) -> [SettingDefinition] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return definitions }
        return definitions.filter { definition in
            let text = [definition.key, definition.title, definition.description, definition.category.title,
                        definition.unit ?? ""].joined(separator: " ")
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The settings M3 uses (section 5). `environment` supplies `AEROTRACE_ROOT`, the workspace root's default.
    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> SettingsRegistry {
        let root = environment["AEROTRACE_ROOT"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        return SettingsRegistry([
            SettingDefinition(
                key: SettingKey.appearanceTheme, category: .appearance, title: "Theme",
                description: "Light or dark windows, or follow the Mac's own setting.",
                kind: .choice([SettingChoice("system", "Match System"), SettingChoice("light", "Light"),
                               SettingChoice("dark", "Dark")]),
                defaultValue: .string("system")),
            SettingDefinition(
                key: SettingKey.workspaceRoot, category: .storage, title: "Workspace folder",
                description: "Holds Projects, Logs and the engines. New projects are suggested in its Projects folder; the app log is written to its Logs/app folder.",
                kind: .directory, defaultValue: root.map(SettingValue.string)),
            SettingDefinition(
                key: SettingKey.lowSpaceWarningGB, category: .storage, title: "Low-space warning",
                description: "Warn when the free space of the workspace or project drive falls below this, and refuse operations that would go below it.",
                kind: .integer(1...1000), defaultValue: .integer(10), unit: "GB", scope: .globalAndProject),
            SettingDefinition(
                key: SettingKey.checkIntervalSeconds, category: .storage, title: "Storage check interval",
                description: "How often presence and free space of the workspace and project drives are checked. Mounting or ejecting a drive triggers a check at once.",
                kind: .integer(5...3600), defaultValue: .integer(30), unit: "s"),
            SettingDefinition(
                key: SettingKey.recentLimit, category: .projects, title: "Recent projects",
                description: "How many recently opened projects Home and the Open Recent menu list.",
                kind: .integer(0...50), defaultValue: .integer(10)),
            SettingDefinition(
                key: SettingKey.reopenLast, category: .projects, title: "Reopen last project",
                description: "Open the project that was open when AeroTrace quit.",
                kind: .bool, defaultValue: .bool(true)),
            SettingDefinition(
                key: SettingKey.loggingLevel, category: .logging, title: "Log level",
                description: "The least important messages written to the app log file.",
                kind: .choice([SettingChoice("debug", "Debug"), SettingChoice("info", "Info"),
                               SettingChoice("warning", "Warning"), SettingChoice("error", "Error")]),
                defaultValue: .string("info")),
        ])
    }
}
