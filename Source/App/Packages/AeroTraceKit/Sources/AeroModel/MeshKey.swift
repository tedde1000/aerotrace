import CryptoKit
import Foundation

/// What a kept mesh was made from: the mesher's two inputs and the mesher (D-020, D-022;
/// `Documentation/reports/app-shell.md`, section 7). Stored as `mesh-key.json` next to the mesh.
public struct MeshKey: Codable, Equatable, Sendable {
    public static let fileName = "mesh-key.json"
    public static let currentSchema = 1

    public var schema: Int
    public var surfaceSHA256: String
    public var domainSHA256: String
    /// The host's description of the Gmsh it ran (version and command); two different strings never match.
    public var mesher: String
    public var created: Date

    public init(surfaceSHA256: String, domainSHA256: String, mesher: String, created: Date) {
        self.schema = Self.currentSchema
        self.surfaceSHA256 = surfaceSHA256
        self.domainSHA256 = domainSHA256
        self.mesher = mesher
        self.created = AeroJSON.stored(created)
    }

    /// Equal inputs, whatever the creation time.
    public func hasSameInputs(as other: MeshKey) -> Bool {
        surfaceSHA256 == other.surfaceSHA256 && domainSHA256 == other.domainSHA256 && mesher == other.mesher
    }

    /// `mesh-` plus the first 16 hex digits of SHA-256 over the three inputs, one per line.
    public var meshID: String {
        Self.meshID(surfaceSHA256: surfaceSHA256, domainSHA256: domainSHA256, mesher: mesher)
    }

    public static func meshID(surfaceSHA256: String, domainSHA256: String, mesher: String) -> String {
        let text = surfaceSHA256 + "\n" + domainSHA256 + "\n" + mesher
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
