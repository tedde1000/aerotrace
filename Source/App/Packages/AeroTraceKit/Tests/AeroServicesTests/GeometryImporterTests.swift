import Foundation
import Testing
@testable import AeroServices

private let formats: Set<String> = ["stl", "obj", "ply", "gltf", "glb"]

private func importer(deepGuard: Bool = false) -> GeometryImporter {
    GeometryImporter(extensions: formats, formatNames: "STL, OBJ, PLY, glTF and GLB", deepGuardInstalled: { deepGuard })
}

private func names(_ directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
}

@Test func aSingleFileIsCopiedUnderAFreeName() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let source = try dir.file("in/Wing.STL", "solid wing\nendsolid wing\n")
    let geometry = dir.url.appendingPathComponent("project/geometry")
    let first = try importer().plan(source: source, geometryDirectory: geometry)
    #expect(first.destinationName == "Wing.STL" && first.modelRelativePath == "geometry/Wing.STL" && first.bytes == 25)
    #expect(try importer().perform(first, geometryDirectory: geometry) == "geometry/Wing.STL")
    let second = try importer().plan(source: source, geometryDirectory: geometry)
    #expect(second.destinationName == "Wing 2.STL")
    #expect(try importer().perform(second, geometryDirectory: geometry) == "geometry/Wing 2.STL")
    #expect(try names(geometry) == ["Wing 2.STL", "Wing.STL"])  // no hidden leftovers
    #expect(try Data(contentsOf: geometry.appendingPathComponent("Wing 2.STL")) == Data(contentsOf: source))
}

@Test func unsupportedHiddenAndFolderSourcesAreRefused() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let geometry = dir.url.appendingPathComponent("geometry")
    let step = try dir.file("part.step", "x")
    #expect(throws: GeometryImportError.unsupported(name: "part.step", formats: "STL, OBJ, PLY, glTF and GLB")) {
        try importer().plan(source: step, geometryDirectory: geometry)
    }
    let hidden = try dir.file(".wing.stl", "x")
    #expect(throws: GeometryImportError.hiddenName(".wing.stl")) { try importer().plan(source: hidden, geometryDirectory: geometry) }
    let folder = dir.url.appendingPathComponent("folder.stl")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(throws: GeometryImportError.notAFile(folder.path)) { try importer().plan(source: folder, geometryDirectory: geometry) }
}

@Test func anUnreadableSourceIsNamedWithTheDeepGuardHintWhereItRuns() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let source = try dir.file("wing.stl", "solid\n")
    let geometry = dir.url.appendingPathComponent("geometry")
    let plan = try importer().plan(source: source, geometryDirectory: geometry)
    try setMode(0o000, source)
    do {
        _ = try importer(deepGuard: true).perform(plan, geometryDirectory: geometry)
        Issue.record("an unreadable source was imported")
    } catch let error as GeometryImportError {
        let text = error.errorDescription ?? ""
        #expect(text.hasPrefix("AeroTrace could not read \(source.path)") && text.contains("DeepGuard"))
    }
    #expect(!FileManager.default.fileExists(atPath: geometry.appendingPathComponent("wing.stl").path))
}

@Test func aNameTakenAfterPlanningIsNeverOverwritten() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let source = try dir.file("wing.stl", "new")
    let geometry = dir.url.appendingPathComponent("geometry")
    let plan = try importer().plan(source: source, geometryDirectory: geometry)
    _ = try dir.file("geometry/wing.stl", "someone else's")
    #expect(throws: GeometryImportError.self) { try importer().perform(plan, geometryDirectory: geometry) }
    #expect(try String(contentsOf: geometry.appendingPathComponent("wing.stl"), encoding: .utf8) == "someone else's")
    #expect(try names(geometry) == ["wing.stl"])  // the partial copy was removed
}

@Test func theListingShowsModelsAndOtherFiles() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let geometry = dir.url.appendingPathComponent("geometry")
    _ = try dir.file("geometry/b.STL", "x")
    _ = try dir.file("geometry/a.obj", "x")
    _ = try dir.file("geometry/notes.txt", "x")
    _ = try dir.file("geometry/.import-1234-c.stl", "partial")
    _ = try dir.file("geometry/plane/plane.gltf", "{}")
    _ = try dir.file("geometry/plane/plane.bin", "x")
    _ = try dir.file("geometry/empty/readme.md", "x")
    let listing = GeometryImporter.list(geometryDirectory: geometry, extensions: formats)
    #expect(listing.models.map(\.relativePath) == ["geometry/a.obj", "geometry/b.STL", "geometry/plane/plane.gltf"])
    #expect(listing.models.map(\.name) == ["a.obj", "b.STL", "plane/plane.gltf"])
    #expect(listing.models[0].bytes == 1 && listing.models[0].modified != nil)
    #expect(listing.others.map(\.name) == ["empty/", "notes.txt"])
    #expect(GeometryImporter.list(geometryDirectory: dir.url.appendingPathComponent("none"), extensions: formats)
        == GeometryListing())
}

@Test func permissionRefusalsAreRecognisedHoweverWrapped() {
    #expect(GeometryImporter.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
    #expect(GeometryImporter.isPermissionRefusal(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)))
    #expect(GeometryImporter.isPermissionRefusal(NSError(
        domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
        userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])))
    #expect(!GeometryImporter.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))))
}

private func gltf(_ uris: [String]) -> String {
    let buffers = uris.map { #"{"uri":"\#($0)","byteLength":1}"# }.joined(separator: ",")
    return #"{"asset":{"version":"2.0"},"buffers":[\#(buffers)],"images":[{"uri":"texture.png"}]}"#
}

@Test func aGltfWithExternalBuffersIsImportedAsAFolder() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let source = try dir.file("in/plane.gltf", gltf(["buffers/plane%20a.bin", "data:application/octet-stream;base64,AA=="]))
    _ = try dir.file("in/buffers/plane a.bin", "B")
    let geometry = dir.url.appendingPathComponent("geometry")
    _ = try dir.file("geometry/plane", "a file named like the folder")
    let plan = try importer().plan(source: source, geometryDirectory: geometry)
    #expect(plan.destinationName == "plane 2" && plan.extraFiles == ["buffers/plane a.bin"])
    #expect(plan.modelRelativePath == "geometry/plane 2/plane.gltf")
    #expect(try importer().perform(plan, geometryDirectory: geometry) == "geometry/plane 2/plane.gltf")
    #expect(try String(contentsOf: geometry.appendingPathComponent("plane 2/buffers/plane a.bin"), encoding: .utf8) == "B")
    #expect(!FileManager.default.fileExists(atPath: geometry.appendingPathComponent("plane 2/texture.png").path))
    #expect(GeometryImporter.list(geometryDirectory: geometry, extensions: formats).models.map(\.relativePath)
        == ["geometry/plane 2/plane.gltf"])
}

@Test func aGltfWithOnlyEmbeddedDataOrNoJSONIsASingleFile() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let geometry = dir.url.appendingPathComponent("geometry")
    let embedded = try dir.file("in/a.gltf", gltf(["data:application/octet-stream;base64,AA=="]))
    #expect(try importer().plan(source: embedded, geometryDirectory: geometry).extraFiles.isEmpty)
    let junk = try dir.file("in/b.gltf", "not json")
    #expect(try importer().plan(source: junk, geometryDirectory: geometry).destinationName == "b.gltf")
}

@Test func bufferPathsOutsideTheFolderOrMissingAreRefused() throws {
    let dir = try TemporaryDirectory(); defer { dir.cleanUp() }
    let geometry = dir.url.appendingPathComponent("geometry")
    _ = try dir.file("outside.bin", "x")
    for (uri, why) in [("../outside.bin", "lies outside the file's folder"), ("/etc/hosts", "lies outside the file's folder"),
                       ("https://example.com/a.bin", "is not a file next to it"), ("missing.bin", "is not next to it")] {
        let source = try dir.file("in/m.gltf", gltf([uri]))
        #expect(throws: GeometryImportError.bufferRefused(file: "m.gltf", uri: uri, why: why)) {
            try importer().plan(source: source, geometryDirectory: geometry)
        }
    }
}
