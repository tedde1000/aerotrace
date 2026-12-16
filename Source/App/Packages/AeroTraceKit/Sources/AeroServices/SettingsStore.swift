import AeroModel
import Foundation

/// Where global values are kept: the app's UserDefaults, or memory in tests.
public protocol KeyValueBackend: Sendable {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

public final class UserDefaultsBackend: KeyValueBackend, @unchecked Sendable {
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func object(forKey key: String) -> Any? { defaults.object(forKey: key) }
    public func set(_ value: Any?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

public final class MemoryBackend: KeyValueBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any]
    public init(_ values: [String: Any] = [:]) { self.values = values }
    public func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    public func set(_ value: Any?, forKey key: String) { lock.withLock { values[key] = value } }
}

public enum SettingSource: Equatable, Sendable {
    case project, user, defaultValue, unset
}

public enum SettingError: Error, Equatable, LocalizedError, Sendable {
    case unknown(String)
    case invalid(String)
    public var errorDescription: String? {
        switch self {
        case .unknown(let key): return "There is no setting \(key)."
        case .invalid(let why): return why
        }
    }
}

/// Global setting values and their resolution: project override (scope permitting) > the user's value > default
/// (`Documentation/reports/app-shell.md`, section 5). A stored value of the wrong kind or out of range is ignored and
/// reported through `onInvalidValue`.
public final class SettingsStore: @unchecked Sendable {
    public let registry: SettingsRegistry
    private let backend: KeyValueBackend
    private let onInvalidValue: @Sendable (String, String) -> Void

    public init(registry: SettingsRegistry, backend: KeyValueBackend,
                onInvalidValue: @escaping @Sendable (String, String) -> Void = { _, _ in }) {
        self.registry = registry
        self.backend = backend
        self.onInvalidValue = onInvalidValue
    }

    /// The user's stored value, if it is valid.
    public func userValue(_ key: String) -> SettingValue? {
        guard let definition = registry.definition(key), let raw = backend.object(forKey: key) else { return nil }
        let value: SettingValue?
        switch definition.kind {
        case .bool: value = (raw as? Bool).map(SettingValue.bool)
        case .integer: value = (raw as? Int).map(SettingValue.integer)
        case .choice, .directory: value = (raw as? String).map(SettingValue.string)
        }
        guard let value else {
            onInvalidValue(key, "the stored value \(raw) has the wrong kind; the default is used")
            return nil
        }
        if let problem = definition.problem(with: value) {
            onInvalidValue(key, "the stored value is not usable (\(problem)); the default is used")
            return nil
        }
        return value
    }

    public func value(_ key: String, project: ProjectManifest? = nil) -> SettingValue? {
        resolved(key, project: project).value
    }

    public func source(_ key: String, project: ProjectManifest? = nil) -> SettingSource {
        resolved(key, project: project).source
    }

    public func resolved(_ key: String, project: ProjectManifest?) -> (value: SettingValue?, source: SettingSource) {
        guard let definition = registry.definition(key) else { return (nil, .unset) }
        if definition.scope == .globalAndProject, let override = project?.settings[key] {
            if definition.problem(with: override) == nil { return (override, .project) }
            onInvalidValue(key, "the project's value \(override) is not usable; it is ignored")
        }
        if let user = userValue(key) { return (user, .user) }
        if let fallback = definition.defaultValue { return (fallback, .defaultValue) }
        return (nil, .unset)
    }

    public func integer(_ key: String, project: ProjectManifest? = nil) -> Int? { value(key, project: project)?.integerValue }
    public func bool(_ key: String, project: ProjectManifest? = nil) -> Bool? { value(key, project: project)?.boolValue }
    public func string(_ key: String, project: ProjectManifest? = nil) -> String? { value(key, project: project)?.stringValue }

    /// Stores the user's value after checking it against the registry.
    public func set(_ key: String, to value: SettingValue) throws {
        guard let definition = registry.definition(key) else { throw SettingError.unknown(key) }
        if let problem = definition.problem(with: value) { throw SettingError.invalid(problem) }
        switch value {
        case .bool(let v): backend.set(v, forKey: key)
        case .integer(let v): backend.set(v, forKey: key)
        case .number(let v): backend.set(v, forKey: key)
        case .string(let v): backend.set(v, forKey: key)
        }
    }

    /// Removes the user's value; the default applies again.
    public func reset(_ key: String) {
        backend.set(nil, forKey: key)
    }
}

/// Recently opened projects and the one open at quit, kept with the user's preferences (section 4, rule 7).
public struct RecentProjects: Sendable {
    public static let listKey = "projects.recent"
    public static let lastOpenKey = "projects.lastOpen"
    private let backend: KeyValueBackend

    public init(backend: KeyValueBackend) { self.backend = backend }

    public func list(limit: Int) -> [URL] {
        let paths = backend.object(forKey: Self.listKey) as? [String] ?? []
        return paths.prefix(max(0, limit)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    public func add(_ url: URL, limit: Int) {
        var paths = backend.object(forKey: Self.listKey) as? [String] ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        backend.set(Array(paths.prefix(max(0, limit))), forKey: Self.listKey)
    }

    public func remove(_ url: URL) {
        var paths = backend.object(forKey: Self.listKey) as? [String] ?? []
        paths.removeAll { $0 == url.path }
        backend.set(paths, forKey: Self.listKey)
    }

    public var lastOpen: URL? {
        get { (backend.object(forKey: Self.lastOpenKey) as? String).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        nonmutating set { backend.set(newValue?.path, forKey: Self.lastOpenKey) }
    }
}
