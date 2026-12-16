import Foundation
import Testing
@testable import AeroModel

@Test func meshIDFollowsEveryInput() throws {
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    let key = MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.2", referenceMode: "auto", created: time)
    #expect(MeshKey.isValidMeshID(key.meshID))
    #expect(key.meshID == MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.2", referenceMode: "auto", created: .now).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "ab", domainSHA256: "bb", mesher: "gmsh 4.15.2", referenceMode: "auto", created: time).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "aa", domainSHA256: "bc", mesher: "gmsh 4.15.2", referenceMode: "auto", created: time).meshID)
    #expect(key.meshID != MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "gmsh 4.15.3", referenceMode: "auto", created: time).meshID)
    // The separator keeps "a"+"ab" and "aa"+"b" apart.
    #expect(MeshKey.meshID(surfaceSHA256: "a", domainSHA256: "ab", mesher: "m")
        != MeshKey.meshID(surfaceSHA256: "aa", domainSHA256: "b", mesher: "m"))
    let decoded = try AeroJSON.decoder().decode(MeshKey.self, from: AeroJSON.encoder().encode(key))
    #expect(decoded == key)
    #expect(!MeshKey.isValidMeshID("mesh-XYZ"))
}

/// D-027: the reference mode joins the key; a schema-1 key keeps its ID and still decodes.
@Test func referenceModeJoinsTheKey() throws {
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    let auto = MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "m", referenceMode: "auto", created: time)
    let manual = MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "m", referenceMode: "manual", created: time)
    let old = MeshKey(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "m", referenceMode: nil, created: time)
    #expect(auto.schema == 2 && manual.schema == 2 && old.schema == 1)
    #expect(Set([auto.meshID, manual.meshID, old.meshID]).count == 3)
    #expect(!auto.hasSameInputs(as: manual) && !auto.hasSameInputs(as: old))
    #expect(old.meshID == MeshKey.meshID(surfaceSHA256: "aa", domainSHA256: "bb", mesher: "m"))
    let stored = try AeroJSON.encoder().encode(old)
    #expect(!String(decoding: stored, as: UTF8.self).contains("referenceMode"))
    let decoded = try AeroJSON.decoder().decode(MeshKey.self, from: stored)
    #expect(decoded.referenceMode == nil && decoded.meshID == old.meshID && decoded == old)
    #expect(try AeroJSON.decoder().decode(MeshKey.self, from: AeroJSON.encoder().encode(manual)) == manual)
}
