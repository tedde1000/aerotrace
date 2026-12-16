import CryptoKit
import Foundation

/// What a kept mesh was made from: the mesher's two inputs, the mesher and, since schema 2, the case's reference mode
/// (D-020, D-022, D-027; `Documentation/reports/app-shell.md` section 7, `app-meshing.md` section 3). Stored as
/// `mesh-key.json` next to the mesh.
public struct MeshKey: Codable, Equatable, Sendable {
    public static let fileName = "mesh-key.json"
    public static let currentSchema = 2

    public var schema: Int
    public var surfaceSHA256: String
    public var domainSHA256: String
    /// The host's description of the Gmsh it ran (version and command); two different strings never match.
    public var mesher: String
    /// `case.reference.mode` as `aero_meshing_prepare` recorded it in `mesh-inputs.json` ("auto" or "manual"); nil in
    /// schema-1 keys, which were written before D-027.
    public var referenceMode: String?
    public var created: Date

    public init(surfaceSHA256: String, domainSHA256: String, mesher: String, referenceMode: String?, created: Date) {
        self.schema = referenceMode == nil ? 1 : Self.currentSchema
        self.surfaceSHA256 = surfaceSHA256
        self.domainSHA256 = domainSHA256
        self.mesher = mesher
        self.referenceMode = referenceMode
        self.created = AeroJSON.stored(created)
    }

    /// Equal inputs, whatever the creation time.
    public func hasSameInputs(as other: MeshKey) -> Bool {
        surfaceSHA256 == other.surfaceSHA256 && domainSHA256 == other.domainSHA256 && mesher == other.mesher
            && referenceMode == other.referenceMode
    }

    /// `mesh-` plus the first 16 hex digits of SHA-256 over the inputs, one per line: the three of schema 1 and, when
    /// known, `reference <mode>` (D-027). A schema-1 key keeps its ID.
    public var meshID: String {
        Self.meshID(surfaceSHA256: surfaceSHA256, domainSHA256: domainSHA256, mesher: mesher, referenceMode: referenceMode)
    }

    public static func meshID(surfaceSHA256: String, domainSHA256: String, mesher: String,
                              referenceMode: String? = nil) -> String {
        var text = surfaceSHA256 + "\n" + domainSHA256 + "\n" + mesher
        if let referenceMode { text += "\nreference " + referenceMode }
        return "mesh-" + String(hex(SHA256.hash(data: Data(text.utf8))).prefix(16))
    }

    public static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func isValidMeshID(_ id: String) -> Bool {
        guard id.hasPrefix("mesh-"), id.count == 21 else { return false }
        return id.dropFirst(5).allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}
