import AeroModel
import Foundation

/// A model in a project's `geometry/` folder (`Documentation/reports/app-geometry.md`, section 4, rule 1).
public struct ModelFile: Equatable, Sendable {
    /// Relative to the project, as a case stores it: `geometry/wing.stl`, `geometry/wing/wing.gltf`.
    public var relativePath: String
    /// Relative to `geometry/`.
    public var name: String
    public var url: URL
    public var bytes: Int64?
    public var modified: Date?
}

/// Something in `geometry/` that is not a model (listed, not checked).
public struct GeometryOtherItem: Equatable, Sendable {
    public var name: String
    public var bytes: Int64?
}

public struct GeometryListing: Equatable, Sendable {
    public var models: [ModelFile] = []
    public var others: [GeometryOtherItem] = []
}

public enum GeometryImportError: Error, Equatable, LocalizedError, Sendable {
    case unsupported(name: String, formats: String)
    case hiddenName(String)
    case notAFile(String)
    case unreadable(path: String, reason: String)
    case copyFailed(reason: String)
    case bufferRefused(file: String, uri: String, why: String)

    public var errorDescription: String? {
        switch self {
        case .unsupported(let name, let formats): return "\(name): AeroTrace reads \(formats) files."
        case .hiddenName(let name): return "\(name) starts with \".\": rename it before importing."
        case .notAFile(let path): return "\(path) is not a file."
        case .unreadable(let path, let reason): return "AeroTrace could not read \(path): \(reason)"
        case .copyFailed(let reason): return "The geometry could not be copied into the project: \(reason)"
        case .bufferRefused(let file, let uri, let why): return "\(file) needs its buffer \"\(uri)\", which \(why)."
        }
    }
}

/// What an import copies, and where to (section 3, rule 3).
public struct ImportPlan: Equatable, Sendable {
    public var source: URL
    /// The name in `geometry/`: a file name, or a folder name when `files` holds more than the model.
    public var destinationName: String
    /// The model's path relative to the project once copied.
    public var modelRelativePath: String
    /// A glTF's external buffers, relative to its folder; when present the import is a folder (section 3, rule 3).
    public var extraFiles: [String] = []
    /// Total bytes to copy.
    public var bytes: Int64
}

/// Copies picked files into a project's `geometry/` folder and lists the models there (section 3). No core.
public struct GeometryImporter: Sendable {
    public static let folderName = "geometry"

    /// Lowercase extensions without the dot, from the core's capabilities.
    public let extensions: Set<String>
    /// How the formats are named in messages ("STL, Wavefront OBJ, …").
    public let formatNames: String
    private let deepGuardInstalled: @Sendable () -> Bool

    public init(extensions: Set<String>, formatNames: String,
                deepGuardInstalled: @escaping @Sendable () -> Bool = {
                    FileManager.default.fileExists(atPath: StorageMonitor.deepGuardDaemonPath)
                }) {
        self.extensions = Set(extensions.map { $0.lowercased() })
        self.formatNames = formatNames
        self.deepGuardInstalled = deepGuardInstalled
    }

    // MARK: listing

    public static func list(geometryDirectory: URL, extensions: Set<String>) -> GeometryListing {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        func entries(_ directory: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        func model(_ url: URL, name: String) -> ModelFile? {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()) else { return nil }
            return ModelFile(relativePath: folderName + "/" + name, name: name, url: url,
                             bytes: values?.fileSize.map(Int64.init), modified: values?.contentModificationDate)
        }
        var listing = GeometryListing()
        for url in entries(geometryDirectory) {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                let inside = entries(url).compactMap { model($0, name: name + "/" + $0.lastPathComponent) }
                if inside.isEmpty { listing.others.append(GeometryOtherItem(name: name + "/", bytes: nil)) }
                listing.models += inside
            } else if let found = model(url, name: name) {
                listing.models.append(found)
            } else {
                listing.others.append(GeometryOtherItem(name: name, bytes: values?.fileSize.map(Int64.init)))
            }
        }
        return listing
    }

    // MARK: plan and copy

    public func plan(source: URL, geometryDirectory: URL) throws -> ImportPlan {
        let name = source.lastPathComponent
        guard extensions.contains(source.pathExtension.lowercased()) else {
            throw GeometryImportError.unsupported(name: name, formats: formatNames)
        }
        guard !name.hasPrefix(".") else { throw GeometryImportError.hiddenName(name) }
        let values: URLResourceValues
        do { values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) } catch {
            throw unreadable(source, error)
        }
        guard values.isRegularFile == true else { throw GeometryImportError.notAFile(source.path) }
        let buffers = source.pathExtension.lowercased() == "gltf" ? try Self.externalBuffers(of: source) : []
        guard !buffers.isEmpty else {
            let destination = Self.uniqueName(name, in: geometryDirectory)
            return ImportPlan(source: source, destinationName: destination,
                              modelRelativePath: Self.folderName + "/" + destination, bytes: Int64(values.fileSize ?? 0))
        }
        let folder = Self.uniqueName(source.deletingPathExtension().lastPathComponent, in: geometryDirectory)
        let bufferBytes = buffers.reduce(Int64(0)) { total, path in
            let size = try? source.deletingLastPathComponent().appendingPathComponent(path)
                .resourceValues(forKeys: [.fileSizeKey]).fileSize
            return total + Int64(size ?? 0)
        }
        return ImportPlan(source: source, destinationName: folder,
                          modelRelativePath: Self.folderName + "/" + folder + "/" + name, extraFiles: buffers,
                          bytes: Int64(values.fileSize ?? 0) + bufferBytes)
    }

    /// A glTF's buffers that are separate files: each `buffers[i].uri` that is not a `data:` URI, percent-decoded. Each
    /// must be a relative path inside the glTF's folder naming an existing file. Images are not needed (the core never
    /// reads them). A file that is not JSON has none: the core's check reports what it finds.
    public static func externalBuffers(of gltf: URL) throws -> [String] {
        guard let data = try? Data(contentsOf: gltf),
              case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .array(let buffers)? = root["buffers"] else { return [] }
        let name = gltf.lastPathComponent
        var result: [String] = []
        for buffer in buffers {
            guard case .object(let entry) = buffer, case .string(let uri)? = entry["uri"], !uri.hasPrefix("data:") else {
                continue
            }
            func refuse(_ why: String) -> GeometryImportError { .bufferRefused(file: name, uri: uri, why: why) }
            if let scheme = URL(string: uri)?.scheme, !scheme.isEmpty { throw refuse("is not a file next to it") }
            guard let path = uri.removingPercentEncoding, !path.isEmpty else { throw refuse("is not a valid file name") }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            if path.hasPrefix("/") || parts.contains("..") || parts.contains("") {
                throw refuse("lies outside the file's folder")
            }
            let file = gltf.deletingLastPathComponent().appendingPathComponent(path)
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw refuse("is not next to it")
            }
            if !result.contains(path) { result.append(path) }
        }
        return result
    }

    /// Copies under a hidden name in `geometry/`, then renames it into place, so a model appears complete or not at all
    /// (section 3, rule 4). Returns the model's path relative to the project.
    public func perform(_ plan: ImportPlan, geometryDirectory: URL) throws -> String {
        // Read first, so a refusal names the source rather than the project.
        do {
            let handle = try FileHandle(forReadingFrom: plan.source)
            _ = try handle.read(upToCount: 1)
            try? handle.close()
        } catch {
            throw unreadable(plan.source, error)
        }
        let fm = FileManager.default
        let staging = geometryDirectory.appendingPathComponent(
            ".import-" + String(format: "%08x", UInt32.random(in: 0...UInt32.max)) + "-" + plan.destinationName)
        do {
            try fm.createDirectory(at: geometryDirectory, withIntermediateDirectories: true)
            if plan.extraFiles.isEmpty {
                try fm.copyItem(at: plan.source, to: staging)
            } else {
                // A glTF and its buffers, at their relative paths, in one folder.
                try fm.createDirectory(at: staging, withIntermediateDirectories: false)
                try fm.copyItem(at: plan.source, to: staging.appendingPathComponent(plan.source.lastPathComponent))
                for path in plan.extraFiles {
                    let target = staging.appendingPathComponent(path)
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: plan.source.deletingLastPathComponent().appendingPathComponent(path), to: target)
                }
            }
            try fm.moveItem(at: staging, to: geometryDirectory.appendingPathComponent(plan.destinationName))
        } catch {
            var reason = describe(error)
            if fm.fileExists(atPath: staging.path) {
                do { try fm.removeItem(at: staging) } catch {
                    reason += " The partial copy \(staging.lastPathComponent) could not be removed: \(describe(error))"
                }
            }
            throw GeometryImportError.copyFailed(reason: reason)
        }
        return plan.modelRelativePath
    }

    /// `name`, or `name 2`, `name 3`, … before the extension, whichever is free in `directory`.
    public static func uniqueName(_ name: String, in directory: URL) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.appendingPathComponent(name).path) { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            if !fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) { return candidate }
            number += 1
        }
    }

    // MARK: errors

    /// EPERM or EACCES, however Foundation wraps them.
    public static func isPermissionRefusal(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(ns.code) {
            return true
        }
        if ns.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(ns.code) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isPermissionRefusal(underlying) }
        return false
    }

    private func describe(_ error: Error) -> String {
        var text = (error as NSError).localizedDescription
        if Self.isPermissionRefusal(error), deepGuardInstalled() {
            text += " F-Secure DeepGuard may be blocking AeroTrace: copy the file into the workspace first (D-023)."
        }
        return text
    }

    private func unreadable(_ url: URL, _ error: Error) -> GeometryImportError {
        .unreadable(path: url.path, reason: describe(error))
    }
}
