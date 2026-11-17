import Foundation
import Testing
@testable import AeroModel

@Test func meshIDFollowsEveryInput() throws {
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    let key = MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.2", created: time)
    #expect(MeshKey.isValidMeshID(key.meshID))
    #expect(key.meshID == MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.2", created: .now).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "ab", domainSHA256: "bb", mesher: "gmsh 4.15.2", created: time).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "aa", domainSHA256: "bc", mesher: "gmsh 4.15.2", created: time).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.3", created: time).meshID)
    // The separator keeps "a"+"ab" and "aa"+"b" apart.
    #expect(MeshKey.meshID(surfaceSHA256: "a", domainSHA256: "ab", mesher: "m")
        != MeshKey.meshID(surfaceSHA256: "aa", domainSHA256: "b", mesher: "m"))
    let decoded = try AeroJSON.decoder().decode(MeshKey.self, from: AeroJSON.encoder().encode(key))
    #expect(decoded == key)
    #expect(!MeshKey.isValidMeshID("mesh-XYZ"))
}
