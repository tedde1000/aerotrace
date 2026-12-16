import Foundation
import Testing
@testable import AeroServices

@Test func logFileLevelsAndNames() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let day = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    #expect(LogFileWriter.fileName(for: day) == "aerotrace-20270115.log")
    let writer = LogFileWriter(directory: tmp.url.appendingPathComponent("Logs/app"), minimum: .info, now: { day })
    #expect(try writer.write(.debug, category: "test", message: "dropped") == false)
    #expect(try writer.write(.info, category: "test", message: "first"))
    #expect(try writer.write(.error, category: "test", message: "second"))
    let text = try String(contentsOf: tmp.url.appendingPathComponent("Logs/app/aerotrace-20270115.log"), encoding: .utf8)
    let lines = text.split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines[0].hasSuffix("INFO test: first"))
    #expect(lines[1].hasSuffix("ERROR test: second"))
    #expect(lines[0].hasPrefix("2027-01-15T08:00:00"))
    writer.minimumLevel = .error
    #expect(try writer.write(.warning, category: "test", message: "dropped") == false)
}

@Test func appLogFileState() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let log = AppLog()
    #expect(log.fileStatus.hasPrefix("File log off"))
    log.setFile(nil, minimum: .info, offReason: "the workspace is not accessible.")
    #expect(log.fileStatus == "File log off: the workspace is not accessible.")
    log.setFile(tmp.url, minimum: .info)
    log.log(.info, "test", "hello")
    #expect(log.fileStatus == "File log: \(tmp.url.path)")
    let files = try FileManager.default.contentsOfDirectory(atPath: tmp.url.path)
    #expect(files.count == 1)
    // A folder that cannot be written turns the file log off with the reason, and nothing else.
    try FileManager.default.removeItem(at: tmp.url.appendingPathComponent(files[0]))
    try setMode(0o555, tmp.url)
    log.log(.info, "test", "lost")
    #expect(log.fileStatus.hasPrefix("File log off"))
}
