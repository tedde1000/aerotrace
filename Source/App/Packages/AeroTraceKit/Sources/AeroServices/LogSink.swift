import Foundation
import os

public enum LogLevel: String, CaseIterable, Comparable, Sendable {
    case debug, info, warning, error

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rank < rhs.rank }
}

/// The app log file: one line per message in `<directory>/aerotrace-YYYYMMDD.log` (UTC day), messages below the
/// minimum level dropped (`Documentation/reports/app-shell.md`, sections 5 and 6).
public final class LogFileWriter: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()
    private var minimum: LogLevel
    private let now: @Sendable () -> Date

    public init(directory: URL, minimum: LogLevel, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.minimum = minimum
        self.now = now
    }

    public var minimumLevel: LogLevel {
        get { lock.withLock { minimum } }
        set { lock.withLock { minimum = newValue } }
    }

    public static func fileName(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "aerotrace-%04d%02d%02d.log", parts.year!, parts.month!, parts.day!)
    }

    /// Appends the line; returns false (and writes nothing) below the minimum level. Throws when the file cannot be
    /// written.
    @discardableResult
    public func write(_ level: LogLevel, category: String, message: String) throws -> Bool {
        try lock.withLock {
            guard level >= minimum else { return false }
            let time = now()
            let line = "\(AeroLogFormat.timestamp(time)) \(level.rawValue.uppercased()) \(category): \(message)\n"
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(Self.fileName(for: time))
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path])
                }
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
            return true
        }
    }
}

enum AeroLogFormat {
    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

/// Unified logging always; the file as well when a writable log folder is set. Never falls back to another folder.
public final class AppLog: @unchecked Sendable {
    public static let subsystem = "local.aerotrace.AeroTrace"
    private let lock = NSLock()
    private var file: LogFileWriter?
    private var fileState = "File log off: no workspace folder."

    public init() {}

    /// Starts writing to `directory` (or stops with `nil`, giving the reason shown in the status line).
    public func setFile(_ directory: URL?, minimum: LogLevel, offReason: String? = nil) {
        lock.withLock {
            if let directory {
                file = LogFileWriter(directory: directory, minimum: minimum)
                fileState = "File log: \(directory.path)"
            } else {
                file = nil
                fileState = "File log off: \(offReason ?? "no workspace folder.")"
            }
        }
    }

    public var fileStatus: String { lock.withLock { fileState } }

    public func setMinimum(_ level: LogLevel) {
        lock.withLock { file?.minimumLevel = level }
    }

    public func log(_ level: LogLevel, _ category: String, _ message: String) {
        let logger = Logger(subsystem: Self.subsystem, category: category)
        switch level {
        case .debug: logger.debug("\(message, privacy: .public)")
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
        let writer = lock.withLock { file }
        guard let writer else { return }
        do {
            try writer.write(level, category: category, message: message)
        } catch {
            lock.withLock {
                file = nil
                fileState = "File log off: \(error.localizedDescription)"
            }
            logger.error("file log stopped: \(error.localizedDescription, privacy: .public)")
        }
    }
}
