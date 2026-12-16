import Foundation
import Testing
@testable import AeroServices

@Test func usableFolder() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    _ = try tmp.file("a.txt", "x")
    let status = StorageMonitor().check(path: tmp.url.path, lowSpaceBytes: 1, checkAccess: true)
    #expect(status.state == .ok)
    #expect(status.accessChecked)
    #expect(status.volumeIsInternal == true)
    #expect((status.freeBytes ?? 0) > 0)
    #expect(status.summary.hasPrefix("Ready"))
    #expect(!FileManager.default.fileExists(atPath: tmp.url.appendingPathComponent(StorageMonitor.probeName).path))
    // An empty folder is checked with the probe file alone.
    let empty = tmp.url.appendingPathComponent("empty", isDirectory: true)
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
    #expect(StorageMonitor().check(path: empty.path, lowSpaceBytes: 1, checkAccess: true).state == .ok)
}

@Test func statesWithoutAFolder() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let monitor = StorageMonitor()
    #expect(monitor.check(path: nil, lowSpaceBytes: 1, checkAccess: true).state == .notSet)
    #expect(monitor.check(path: "", lowSpaceBytes: 1, checkAccess: true).state == .notSet)
    #expect(monitor.check(path: tmp.url.appendingPathComponent("gone").path, lowSpaceBytes: 1, checkAccess: true).state == .missing)
    let file = try tmp.file("f", "x")
    #expect(monitor.check(path: file.path, lowSpaceBytes: 1, checkAccess: true).state == .notADirectory)
}

@Test func lowSpaceAndPreflight() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let monitor = StorageMonitor()
    let huge: Int64 = 1 << 60
    let low = monitor.check(path: tmp.url.path, lowSpaceBytes: huge, checkAccess: false)
    #expect(low.state == .lowSpace)
    #expect(low.isUsable)
    let fine = monitor.check(path: tmp.url.path, lowSpaceBytes: 1, checkAccess: false)
    #expect(monitor.preflight(fine, requiredBytes: 1024, lowSpaceBytes: 1) == .allowed)
    if case .refused(let why) = monitor.preflight(fine, requiredBytes: huge, lowSpaceBytes: 1) {
        #expect(why.contains("Needs"))
    } else { Issue.record("expected a refusal") }
    let missing = monitor.check(path: "/no/such/folder", lowSpaceBytes: 1, checkAccess: false)
    #expect(monitor.preflight(missing, requiredBytes: 0, lowSpaceBytes: 1) == .refused(missing.summary))
}

@Test func refusedFolders() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let closed = tmp.url.appendingPathComponent("closed", isDirectory: true)
    try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: false)
    _ = try tmp.file("closed/a.txt", "x")
    try setMode(0o000, closed)
    let monitor = StorageMonitor(deepGuardInstalled: { false })
    guard case .notAccessible(let why) = monitor.check(path: closed.path, lowSpaceBytes: 1, checkAccess: true).state else {
        Issue.record("mode 000 should not be accessible"); return
    }
    #expect(why == "AeroTrace may not use files in this folder.")
    // Where DeepGuard is installed, every refusal names it as the likely cause (D-023).
    let guarded = StorageMonitor(deepGuardInstalled: { true })
    #expect(guarded.check(path: closed.path, lowSpaceBytes: 1, checkAccess: true).state
        == .notAccessible(StorageMonitor.deepGuardReason))
    let readOnly = tmp.url.appendingPathComponent("readonly", isDirectory: true)
    try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: false)
    _ = try tmp.file("readonly/a.txt", "x")
    try setMode(0o555, readOnly)
    #expect(monitor.check(path: readOnly.path, lowSpaceBytes: 1, checkAccess: true).state
        == .notAccessible("The folder is read-only for AeroTrace."))
    #expect(guarded.check(path: readOnly.path, lowSpaceBytes: 1, checkAccess: true).state
        == .notAccessible(StorageMonitor.deepGuardReason))
    // Timer checks keep the access verdict.
    let first = monitor.check(path: readOnly.path, lowSpaceBytes: 1, checkAccess: true)
    let again = monitor.recheck(first, lowSpaceBytes: 1)
    #expect(again.state == first.state)
    #expect(again.accessChecked)
    // Without the access check the same folder looks fine: listing proves nothing.
    #expect(monitor.check(path: readOnly.path, lowSpaceBytes: 1, checkAccess: false).state == .ok)
}

@Test func aFolderThatAppearsLaterIsAccessChecked() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let later = tmp.url.appendingPathComponent("later", isDirectory: true)
    let monitor = StorageMonitor(deepGuardInstalled: { false })
    let first = monitor.check(path: later.path, lowSpaceBytes: 1, checkAccess: true)
    #expect(first.state == .missing && !first.accessChecked)
    try FileManager.default.createDirectory(at: later, withIntermediateDirectories: false)
    _ = try tmp.file("later/a.txt", "x")
    try setMode(0o555, later)
    let next = monitor.recheck(first, lowSpaceBytes: 1)
    #expect(next.state == .notAccessible("The folder is read-only for AeroTrace."))
    #expect(next.accessChecked)
}

@Test func permissionErrorsAreRecognised() {
    #expect(StorageMonitor.isPermission(CocoaError(.fileReadNoPermission)))
    #expect(StorageMonitor.isPermission(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
    #expect(StorageMonitor.isPermission(NSError(domain: NSCocoaErrorDomain, code: 4,
        userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])))
    #expect(!StorageMonitor.isPermission(CocoaError(.fileNoSuchFile)))
}

@Test func aLeftoverProbeIsRemovedWhereAllowed() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let probe = try tmp.file(StorageMonitor.probeName, "left over")
    #expect(StorageMonitor().check(path: tmp.url.path, lowSpaceBytes: 1, checkAccess: true).state == .ok)
    #expect(!FileManager.default.fileExists(atPath: probe.path))
    // Where it cannot be removed, the folder is not accessible and the reason says why.
    _ = try tmp.file(StorageMonitor.probeName, "left over")
    try setMode(0o555, tmp.url)
    guard case .notAccessible(let why) = StorageMonitor().check(path: tmp.url.path, lowSpaceBytes: 1, checkAccess: true).state
    else { Issue.record("expected not accessible"); return }
    #expect(why.contains("left by an earlier check"))
    // Where DeepGuard is installed the reason names it whatever step was refused (D-023); elsewhere it does not.
    #expect(StorageMonitor.accessProblem(directory: tmp.url, deepGuardInstalled: true)?
        .hasPrefix(StorageMonitor.deepGuardReason) == true)
    #expect(StorageMonitor.accessProblem(directory: tmp.url, deepGuardInstalled: false)?.contains("DeepGuard") == false)
}
