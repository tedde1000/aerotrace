import Foundation
import Testing
@testable import AeroModel

@Test func closedCubeReportIsReadAsTheCoreGaveIt() throws {
    let check = try GeometryCheck.parse(info: Data(Fixtures.cubeInfo.utf8), validation: Data(Fixtures.cubeValidation.utf8))
    #expect(check.format == "stl")
    #expect(check.vertices == 8 && check.triangles == 12 && check.components == 1)
    #expect(check.boundsMin == [0, 0, 0] && check.boundsMax == [10, 10, 10] && check.size == [10, 10, 10])
    #expect(check.surfaceArea == 600 && check.enclosedVolume == 1000)
    #expect(check.weldTolerance == 1.7320508075688775e-08 && check.weldMerged == 0)
    #expect(check.watertight && check.meshable && check.orientation == "outward")
    #expect(!check.selfIntersectionsChecked)
    #expect(check.issues.map(\.code) == ["self_intersections_not_checked"])
}

@Test func openCubeIsNotMeshableWithAnOpenEdgesError() throws {
    let check = try GeometryCheck.parse(info: Data(Fixtures.cubeInfo.utf8),
                                        validation: Data(Fixtures.openCubeValidation.utf8))
    #expect(!check.meshable && !check.watertight && check.orientation == "open" && check.openEdges == 3)
    #expect(check.issues.first == GeometryIssue(
        severity: "error", code: "open_edges", path: "",
        message: "The surface has 3 open edges (used by only one triangle), so it does not enclose a volume. Close the holes in the modelling program."))
}

@Test func aMissingOrMistypedKeyIsNeverFilledIn() throws {
    let info = Data(Fixtures.cubeInfo.utf8)
    let noMeshable = Fixtures.cubeValidation.replacingOccurrences(of: #""meshable":true,"#, with: "")
    #expect(throws: CoreReportError.self) { try GeometryCheck.parse(info: info, validation: Data(noMeshable.utf8)) }
    let textCount = Fixtures.cubeInfo.replacingOccurrences(of: #""triangles":12"#, with: #""triangles":"12""#)
    #expect(throws: CoreReportError.self) {
        try GeometryCheck.parse(info: Data(textCount.utf8), validation: Data(Fixtures.cubeValidation.utf8))
    }
    let fraction = Fixtures.cubeInfo.replacingOccurrences(of: #""vertices":8"#, with: #""vertices":8.5"#)
    #expect(throws: CoreReportError.self) {
        try GeometryCheck.parse(info: Data(fraction.utf8), validation: Data(Fixtures.cubeValidation.utf8))
    }
    let numberAsBool = Fixtures.cubeValidation.replacingOccurrences(of: #""watertight":true"#, with: #""watertight":1"#)
    #expect(throws: CoreReportError.self) { try GeometryCheck.parse(info: info, validation: Data(numberAsBool.utf8)) }
    #expect(throws: CoreReportError.self) { try GeometryCheck.parse(info: Data("[]".utf8), validation: Data("{".utf8)) }
}

@Test func formatsComeFromTheCapabilities() throws {
    let formats = try GeometryFormat.parse(capabilities: Data(Fixtures.capabilities.utf8))
    #expect(formats.map(\.fileExtension) == ["stl", "obj", "ply", "gltf", "glb"])
    #expect(formats[1].name == "Wavefront OBJ")
    #expect(throws: CoreReportError.self) { try GeometryFormat.parse(capabilities: Data(#"{"geometryFormats":[]}"#.utf8)) }
}
