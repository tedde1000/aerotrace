import Foundation

public enum StorageState: Equatable, Sendable {
    case ok
    case lowSpace
    case notSet
    /// The path does not exist, or its drive is not mounted.
    case missing
    case notADirectory
    case notAccessible(String)
}

public struct StorageStatus: Equatable, Sendable {
    public var path: String?
    public var state: StorageState
    public var volumeName: String?
    public var volumeIsInternal: Bool?
    /// Free bytes, or `nil` when the system did not say (0 counts as unknown).
    public var freeBytes: Int64?
    public var totalBytes: Int64?
    public var checkedAt: Date
    /// Whether this status includes the read/write check (it does not on timer checks).
    public var accessChecked: Bool

    public var isUsable: Bool { state == .ok || state == .lowSpace }

    /// One line for Home and the status line.
    public var summary: String {
        let place = volumeName.map { " on \($0)" } ?? ""
        let free = freeBytes.map { ", " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + " free" } ?? ""
        switch state {
        case .ok: return "Ready\(place)\(free)"
        case .lowSpace: return "Low space\(place)\(free)"
        case .notSet: return "No folder chosen"
        case .missing: return "Not found (is the drive connected?)"
        case .notADirectory: return "Not a folder"
        case .notAccessible(let reason): return reason
        }
    }
}

public enum Preflight: Equatable, Sendable {
    case allowed
    case refused(String)
}

/// Presence, free space and access of a folder (`Documentation/reports/app-shell.md`, section 6).
public struct StorageMonitor: Sendable {
    public static let probeName = ".aerotrace-access"
    /// F-Secure DeepGuard's file-access daemon (XFENCE). Where it runs, it blocks programs it has no reputation for
    /// (every build of AeroTrace) from writing in the home folder and from reading or writing on other drives (D-023).
    public static let deepGuardDaemonPath = "/Library/F-Secure/bin/fscxfenced.xpc"
    public static let refusedReason = "AeroTrace may not use files in this folder."
    public static let deepGuardReason =
        "AeroTrace may not use files in this folder. F-Secure DeepGuard may be blocking it: it blocks programs it does not know (D-023)."
    private let now: @Sendable () -> Date
    private let deepGuardInstalled: @Sendable () -> Bool

    public init(now: @escaping @Sendable () -> Date = { Date() },
                deepGuardInstalled: @escaping @Sendable () -> Bool = {
                    FileManager.default.fileExists(atPath: StorageMonitor.deepGuardDaemonPath)
                }) {
        self.now = now
        self.deepGuardInstalled = deepGuardInstalled
    }

    /// Full check. `checkAccess` reads a file (and writes the fixed probe file); do it at launch, when the path
    /// changes and when drives mount, not on the timer.
    public func check(path: String?, lowSpaceBytes: Int64, checkAccess: Bool) -> StorageStatus {
        guard let path, !path.isEmpty else {
            return StorageStatus(path: nil, state: .notSet, checkedAt: now(), accessChecked: false)
        }
        var status = StorageStatus(path: path, state: .ok, checkedAt: now(), accessChecked: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            status.state = .missing
            return status
        }
        guard isDirectory.boolValue else {
            status.state = .notADirectory
            return status
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let values = try? url.resourceValues(forKeys: [
            .volumeNameKey, .volumeIsInternalKey, .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
        ])
        status.volumeName = values?.volumeName
        status.volumeIsInternal = values?.volumeIsInternal
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            status.freeBytes = important
        } else if let available = values?.volumeAvailableCapacity, available > 0 {
            status.freeBytes = Int64(available)
        }
        if let total = values?.volumeTotalCapacity, total > 0 { status.totalBytes = Int64(total) }

        if checkAccess {
            status.accessChecked = true
            if let problem = Self.accessProblem(directory: url, deepGuardInstalled: deepGuardInstalled()) {
                status.state = .notAccessible(problem)
                return status
            }
        }
        if let free = status.freeBytes, free < lowSpaceBytes { status.state = .lowSpace }
        return status
    }

    /// Timer check: presence and free space again, keeping the earlier access verdict while the path still exists.
    public func recheck(_ previous: StorageStatus, lowSpaceBytes: Int64) -> StorageStatus {
        var status = check(path: previous.path, lowSpaceBytes: lowSpaceBytes, checkAccess: false)
        if case .notAccessible = previous.state, status.isUsable {
            status.state = previous.state
            status.accessChecked = true
            return status
        }
        // A folder that appeared since (or was never read) gets its access check now, not "Ready" unchecked.
        if status.isUsable, !previous.accessChecked {
            return check(path: previous.path, lowSpaceBytes: lowSpaceBytes, checkAccess: true)
        }
        status.accessChecked = previous.accessChecked
        return status
    }

    /// Whether an operation needing `requiredBytes` may start (section 6).
    public func preflight(_ status: StorageStatus, requiredBytes: Int64, lowSpaceBytes: Int64) -> Preflight {
        guard status.isUsable else { return .refused(status.summary) }
        if let free = status.freeBytes, free - requiredBytes < lowSpaceBytes {
            let formatter = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            return .refused("Needs \(formatter(requiredBytes)) and would leave less than \(formatter(lowSpaceBytes)) free (\(formatter(free)) free now).")
        }
        return .allowed
    }

    /// Reads one byte of the first regular file; then writes, reads back and removes the fixed probe file. Listing
    /// alone proves nothing (P2, P6: on the T7 listing works, reading does not).
    public static func accessProblem(directory: URL, deepGuardInstalled: Bool) -> String? {
        // Where DeepGuard runs it is the likely cause of every refusal (D-023). It lets some reads through (in the
        // home folder all, on the T7 some: P2), so a readable sample does not make the folder "read-only" there.
        let refusal = deepGuardInstalled ? deepGuardReason : refusedReason
        let readOnly = deepGuardInstalled ? deepGuardReason : "The folder is read-only for AeroTrace."
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [])
        } catch {
            return isPermission(error) ? refusal : "The folder cannot be listed: \(error.localizedDescription)"
        }
        let probe = directory.appendingPathComponent(probeName)
        if FileManager.default.fileExists(atPath: probe.path) {
            // Left by an earlier check whose removal was refused (or that was interrupted). Only a file is ours.
            let type = (try? FileManager.default.attributesOfItem(atPath: probe.path))?[.type] as? FileAttributeType
            guard type == .typeRegular else { return "\(probeName) in this folder is not a file; AeroTrace leaves it alone." }
            do {
                try FileManager.default.removeItem(at: probe)
            } catch {
                return isPermission(error)
                    ? refusal + " (\(probeName), left by an earlier check, cannot be removed.)"
                    : "\(probeName) cannot be removed: \(error.localizedDescription)"
            }
        }
        // Ordinary files first: on the T7, Finder's hidden files (.DS_Store) can be readable while the user's are not.
        let files = entries
            .filter { $0.lastPathComponent != probeName }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let sample = files.first { !$0.lastPathComponent.hasPrefix(".") } ?? files.first
        if let sample {
            do {
                let handle = try FileHandle(forReadingFrom: sample)
                defer { try? handle.close() }
                _ = try handle.read(upToCount: 1)
            } catch {
                return isPermission(error) ? refusal : "A file in the folder cannot be read: \(error.localizedDescription)"
            }
        }
        let content = Data("AeroTrace access check\n".utf8)
        do {
            try content.write(to: probe)
        } catch {
            if isPermission(error) { return sample == nil ? refusal : readOnly }
            return "The folder cannot be written: \(error.localizedDescription)"
        }
        do {
            let back = try Data(contentsOf: probe)
            if back != content { return "A file written to the folder read back differently." }
        } catch {
            try? FileManager.default.removeItem(at: probe)
            return isPermission(error) ? refusal : "A file written to the folder cannot be read: \(error.localizedDescription)"
        }
        do {
            try FileManager.default.removeItem(at: probe)
        } catch {
            return isPermission(error)
                ? refusal + " (\(probeName) could not be removed.)"
                : "A file written to the folder cannot be removed: \(error.localizedDescription)"
        }
        return nil
    }

    static func isPermission(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           [CocoaError.fileReadNoPermission.rawValue, CocoaError.fileWriteNoPermission.rawValue].contains(nsError.code) {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(nsError.code) { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error { return isPermission(underlying) }
        return false
    }
}
