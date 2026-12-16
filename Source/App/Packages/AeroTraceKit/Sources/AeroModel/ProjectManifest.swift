import Foundation

/// Why a project's manifest could not be used.
public enum ProjectFormatError: Error, Equatable, LocalizedError, Sendable {
    case malformed(file: String, detail: String)
    case wrongFormat(String)
    case newerSchema(Int)
    case invalidField(String, String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let file, let detail): return "\(file) is not valid JSON: \(detail)"
        case .wrongFormat(let format): return "This is not an AeroTrace project (format \"\(format)\")."
        case .newerSchema(let schema):
            return "This project was made by a newer AeroTrace (project schema \(schema); this version reads schema \(ProjectManifest.currentSchema))."
        case .invalidField(let field, let detail): return "The project's manifest has an invalid \"\(field)\": \(detail)"
        }
    }
}

/// One case of a project, as listed in `manifest.json`. Unknown keys are kept in `extra`.
public struct CaseEntry: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var created: Date
    public var modified: Date
    public var extra: [String: JSONValue]

    public init(id: String, name: String, created: Date, modified: Date, extra: [String: JSONValue] = [:]) {
        self.id = id
        self.name = name
        self.created = AeroJSON.stored(created)
        self.modified = AeroJSON.stored(modified)
        self.extra = extra
    }
}

/// `manifest.json` of a `.aerotrace` package (`Documentation/reports/app-shell.md`, section 4).
public struct ProjectManifest: Equatable, Sendable {
    public static let format = "aerotrace.project"
    public static let currentSchema = 1
    public static let fileName = "manifest.json"

    public var id: UUID
    public var name: String
    public var created: Date
    public var modified: Date
    public var createdBy: String
    public var cases: [CaseEntry]
    /// Project overrides of settings whose scope allows it (section 5).
    public var settings: [String: SettingValue]
    /// Top-level keys this version does not know, written back unchanged.
    public var extra: [String: JSONValue]

    public init(id: UUID = UUID(), name: String, created: Date, createdBy: String, cases: [CaseEntry] = [],
                settings: [String: SettingValue] = [:], extra: [String: JSONValue] = [:]) {
        self.id = id
        self.name = name
        self.created = AeroJSON.stored(created)
        self.modified = AeroJSON.stored(created)
        self.createdBy = createdBy
        self.cases = cases
        self.settings = settings
        self.extra = extra
    }

    private static let knownKeys: Set<String> = ["format", "schema", "id", "name", "created", "modified", "createdBy",
                                                 "cases", "settings"]
    private static let knownCaseKeys: Set<String> = ["id", "name", "created", "modified"]

    /// Reads a manifest. `file` names it in error messages.
    public static func decode(_ data: Data, file: String = fileName) throws -> ProjectManifest {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw ProjectFormatError.malformed(file: file, detail: Self.describe(error))
        }
        guard case .object(let object) = root else {
            throw ProjectFormatError.malformed(file: file, detail: "the top level is not an object")
        }
        guard case .string(let format)? = object["format"] else {
            throw ProjectFormatError.wrongFormat(object["format"].map { "\($0)" } ?? "missing")
        }
        guard format == Self.format else { throw ProjectFormatError.wrongFormat(format) }
        guard case .number(let schemaNumber)? = object["schema"], schemaNumber == schemaNumber.rounded(),
              schemaNumber >= 1 else {
            throw ProjectFormatError.invalidField("schema", "expected a whole number of at least 1")
        }
        let schema = Int(schemaNumber)
        guard schema <= Self.currentSchema else { throw ProjectFormatError.newerSchema(schema) }

        guard case .string(let idText)? = object["id"], let id = UUID(uuidString: idText) else {
            throw ProjectFormatError.invalidField("id", "expected a UUID")
        }
        let name = try Self.string(object, "name")
        let created = try Self.date(object, "created")
        let modified = try Self.date(object, "modified")
        let createdBy = (try? Self.string(object, "createdBy")) ?? ""

        var cases: [CaseEntry] = []
        if let value = object["cases"] {
            guard case .array(let items) = value else {
                throw ProjectFormatError.invalidField("cases", "expected an array")
            }
            for (index, item) in items.enumerated() {
                guard case .object(let entry) = item else {
                    throw ProjectFormatError.invalidField("cases[\(index)]", "expected an object")
                }
                let caseID = try Self.string(entry, "id", field: "cases[\(index)].id")
                guard CaseEntry.isValidID(caseID) else {
                    throw ProjectFormatError.invalidField("cases[\(index)].id", "\"\(caseID)\" is not a case ID")
                }
                cases.append(CaseEntry(
                    id: caseID,
                    name: try Self.string(entry, "name", field: "cases[\(index)].name"),
                    created: try Self.date(entry, "created", field: "cases[\(index)].created"),
                    modified: try Self.date(entry, "modified", field: "cases[\(index)].modified"),
                    extra: entry.filter { !Self.knownCaseKeys.contains($0.key) }))
            }
            let ids = cases.map(\.id)
            if Set(ids).count != ids.count {
                throw ProjectFormatError.invalidField("cases", "a case ID appears twice")
            }
        }

        var settings: [String: SettingValue] = [:]
        if let value = object["settings"] {
            guard case .object(let entries) = value else {
                throw ProjectFormatError.invalidField("settings", "expected an object")
            }
            for (key, entry) in entries {
                guard let setting = SettingValue(json: entry) else {
                    throw ProjectFormatError.invalidField("settings.\(key)", "expected a boolean, number or string")
                }
                settings[key] = setting
            }
        }

        var manifest = ProjectManifest(id: id, name: name, created: created, createdBy: createdBy, cases: cases,
                                       settings: settings,
                                       extra: object.filter { !Self.knownKeys.contains($0.key) })
        manifest.modified = AeroJSON.stored(modified)
        return manifest
    }

    /// The manifest as written: sorted keys, pretty printed; unknown keys kept (known keys win).
    public func encoded() throws -> Data {
        var object = extra
        object["format"] = .string(Self.format)
        object["schema"] = .number(Double(Self.currentSchema))
        object["id"] = .string(id.uuidString)
        object["name"] = .string(name)
        object["created"] = .string(AeroJSON.string(from: created))
        object["modified"] = .string(AeroJSON.string(from: modified))
        object["createdBy"] = .string(createdBy)
        object["cases"] = .array(cases.map { entry in
            var item = entry.extra
            item["id"] = .string(entry.id)
            item["name"] = .string(entry.name)
            item["created"] = .string(AeroJSON.string(from: entry.created))
            item["modified"] = .string(AeroJSON.string(from: entry.modified))
            return .object(item)
        })
        object["settings"] = .object(settings.mapValues(\.json))
        return try AeroJSON.encoder().encode(JSONValue.object(object))
    }

    private static func string(_ object: [String: JSONValue], _ key: String, field: String? = nil) throws -> String {
        guard case .string(let value)? = object[key] else {
            throw ProjectFormatError.invalidField(field ?? key, "expected a string")
        }
        return value
    }

    private static func date(_ object: [String: JSONValue], _ key: String, field: String? = nil) throws -> Date {
        let text = try string(object, key, field: field)
        guard let date = AeroJSON.date(from: text) else {
            throw ProjectFormatError.invalidField(field ?? key, "\"\(text)\" is not an ISO 8601 date")
        }
        return date
    }

    private static func describe(_ error: Error) -> String {
        if case DecodingError.dataCorrupted(let context) = error {
            let underlying = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return underlying ?? context.debugDescription
        }
        return error.localizedDescription
    }
}

extension CaseEntry {
    /// `case-` plus 8 lowercase hex digits (section 4, rule 5).
    public static func isValidID(_ id: String) -> Bool {
        guard id.hasPrefix("case-"), id.count == 13 else { return false }
        return id.dropFirst(5).allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    public static func makeID(avoiding existing: Set<String>) -> String {
        while true {
            let id = "case-" + String(format: "%08x", UInt32.random(in: 0...UInt32.max))
            if !existing.contains(id) { return id }
        }
    }
}
