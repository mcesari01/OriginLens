import CryptoKit
import Foundation
import OriginLensCore

/// A signed knowledge pack: the pack bytes plus an Ed25519 signature over them.
///
/// Only packs signed by a key this build trusts are ever installed. The bundled pack does not need
/// an envelope because it is covered by the application's own code signature.
public struct KnowledgePackEnvelope: Codable, Sendable, Hashable {
    public static let supportedFormatVersion = 1
    public static let algorithm = "ed25519"

    public let formatVersion: Int
    public let algorithm: String
    /// Which trusted key signed the pack.
    public let keyIdentifier: String
    /// The knowledge pack, as UTF-8 JSON (base64 in the file).
    public let payload: Data
    public let signature: Data

    public init(formatVersion: Int = KnowledgePackEnvelope.supportedFormatVersion, algorithm: String = KnowledgePackEnvelope.algorithm, keyIdentifier: String, payload: Data, signature: Data) {
        self.formatVersion = formatVersion
        self.algorithm = algorithm
        self.keyIdentifier = keyIdentifier
        self.payload = payload
        self.signature = signature
    }

    /// SHA-256 of the payload, shown to users who want to compare it with a published checksum.
    public var payloadChecksum: String {
        SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> KnowledgePackEnvelope {
        do {
            return try JSONDecoder().decode(KnowledgePackEnvelope.self, from: data)
        } catch {
            throw KnowledgePackError.notSigned
        }
    }
}

/// The public keys a build accepts for knowledge packs.
///
/// Configured through the `ORIGINLENS_KNOWLEDGE_KEYS` build setting (`keyIdentifier:base64PublicKey`,
/// separated by commas). An empty policy means this build cannot install packs at all — which is the
/// safe default for unconfigured builds.
public struct KnowledgeTrustPolicy: Sendable, Hashable {
    public let trustedKeys: [String: Data]

    public init(trustedKeys: [String: Data] = [:]) {
        self.trustedKeys = trustedKeys
    }

    /// Parses `["main:BASE64", …]`. Malformed descriptors are ignored rather than trusted.
    public init(descriptors: [String]) {
        var keys: [String: Data] = [:]
        for descriptor in descriptors {
            let parts = descriptor.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let identifier = String(parts[0]).trimmingCharacters(in: .whitespaces)
            guard let raw = Data(base64Encoded: String(parts[1]).trimmingCharacters(in: .whitespaces)), raw.count == 32 else { continue }
            keys[identifier] = raw
        }
        trustedKeys = keys
    }

    public init(descriptorList: String) {
        self.init(descriptors: descriptorList.split(separator: ",").map(String.init))
    }

    public static let none = KnowledgeTrustPolicy()
    public var isEmpty: Bool { trustedKeys.isEmpty }
}

/// Verifies and produces signed packs. The private half of the key never lives in the app.
public enum KnowledgePackSignature {
    /// Domain separation: a signature only counts for OriginLens knowledge packs.
    static let domainSeparator = Data("OriginLens knowledge pack v1\n".utf8)
    /// Packs are small; anything larger is rejected before it is parsed.
    public static let maximumPackBytes = 8 * 1_048_576

    public static func signedBytes(for payload: Data) -> Data {
        domainSeparator + payload
    }

    /// Returns the pack bytes carried by the envelope, or throws when the signature cannot be trusted.
    public static func verifiedPayload(of envelope: KnowledgePackEnvelope, trust: KnowledgeTrustPolicy) throws -> Data {
        guard envelope.formatVersion == KnowledgePackEnvelope.supportedFormatVersion else {
            throw KnowledgePackError.unsupportedFormat(envelope.formatVersion)
        }
        guard envelope.algorithm == KnowledgePackEnvelope.algorithm else {
            throw KnowledgePackError.malformed("unsupported signature algorithm “\(envelope.algorithm)”")
        }
        guard envelope.payload.count <= maximumPackBytes else {
            throw KnowledgePackError.tooLarge(envelope.payload.count)
        }
        guard !trust.isEmpty else { throw KnowledgePackError.noTrustedKeys }
        guard let rawKey = trust.trustedKeys[envelope.keyIdentifier] else {
            throw KnowledgePackError.untrustedKey(envelope.keyIdentifier)
        }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else {
            throw KnowledgePackError.untrustedKey(envelope.keyIdentifier)
        }
        guard key.isValidSignature(envelope.signature, for: signedBytes(for: envelope.payload)) else {
            throw KnowledgePackError.invalidSignature
        }
        return envelope.payload
    }

    /// Used by the knowledge pipeline (and by tests) to produce a signed pack file.
    public static func sign(payload: Data, with privateKey: Curve25519.Signing.PrivateKey, keyIdentifier: String) throws -> KnowledgePackEnvelope {
        let signature = try privateKey.signature(for: signedBytes(for: payload))
        return KnowledgePackEnvelope(keyIdentifier: keyIdentifier, payload: payload, signature: signature)
    }

    public static func publicKeyDescriptor(for privateKey: Curve25519.Signing.PrivateKey, keyIdentifier: String) -> String {
        "\(keyIdentifier):\(privateKey.publicKey.rawRepresentation.base64EncodedString())"
    }
}
