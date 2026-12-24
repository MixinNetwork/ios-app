import CryptoKit
import Foundation

public struct Ed25519PublicKey: Equatable, Sendable {
    
    public static let keyByteCount = 32
    
    public let rawRepresentation: Data
    public let x25519Representation: Data?
    
    private let signingKey: Curve25519.Signing.PublicKey
    
    public init(rawRepresentation: Data) throws(CryptoError) {
        guard rawRepresentation.count == Self.keyByteCount else {
            throw .invalidKeyLength(
                expected: [Self.keyByteCount],
                actual: rawRepresentation.count,
            )
        }
        let signingKey: Curve25519.Signing.PublicKey
        do {
            signingKey = try Curve25519.Signing.PublicKey(rawRepresentation: rawRepresentation)
        } catch {
            throw .invalidInput
        }
        self.rawRepresentation = signingKey.rawRepresentation
        self.x25519Representation = nil
        self.signingKey = signingKey
    }
    
    init(
        signingKey: Curve25519.Signing.PublicKey,
        agreementKey: Curve25519.KeyAgreement.PublicKey,
    ) {
        self.rawRepresentation = signingKey.rawRepresentation
        self.x25519Representation = agreementKey.rawRepresentation
        self.signingKey = signingKey
    }
    
    public static func == (lhs: Ed25519PublicKey, rhs: Ed25519PublicKey) -> Bool {
        lhs.rawRepresentation == rhs.rawRepresentation
    }
    
    public func isValidSignature(_ signature: Data, for data: Data) -> Bool {
        signingKey.isValidSignature(signature, for: data)
    }
    
}

public struct Ed25519PrivateKey: Sendable {
    
    public static let keyByteCount = 32
    
    public let rawRepresentation: Data
    public let x25519Representation: Data
    public let publicKey: Ed25519PublicKey
    
    private let signingKey: Curve25519.Signing.PrivateKey
    private let agreementKey: Curve25519.KeyAgreement.PrivateKey
    
    public init() throws(CryptoError) {
        let generated = Curve25519.Signing.PrivateKey()
        try self.init(signingKey: generated)
    }
    
    public init(rawRepresentation: Data) throws(CryptoError) {
        guard rawRepresentation.count == Self.keyByteCount else {
            throw .invalidKeyLength(
                expected: [Self.keyByteCount],
                actual: rawRepresentation.count,
            )
        }
        let signingKey: Curve25519.Signing.PrivateKey
        do {
            signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation)
        } catch {
            throw .invalidInput
        }
        try self.init(signingKey: signingKey)
    }
    
    private init(signingKey: Curve25519.Signing.PrivateKey) throws(CryptoError) {
        let rawRepresentation = signingKey.rawRepresentation
        let hash = SHA512.hash(data: rawRepresentation)
        var x25519Bytes = Data(hash.prefix(Self.keyByteCount))
        x25519Bytes[0] &= 248
        x25519Bytes[31] &= 127
        x25519Bytes[31] |= 64
        let agreementKey: Curve25519.KeyAgreement.PrivateKey
        do {
            agreementKey = try Curve25519.KeyAgreement.PrivateKey(
                rawRepresentation: x25519Bytes,
            )
        } catch {
            throw .invalidInput
        }
        self.rawRepresentation = rawRepresentation
        self.x25519Representation = x25519Bytes
        self.publicKey = Ed25519PublicKey(
            signingKey: signingKey.publicKey,
            agreementKey: agreementKey.publicKey,
        )
        self.signingKey = signingKey
        self.agreementKey = agreementKey
    }
    
    public func signature(for data: Data) throws(CryptoError) -> Data {
        do {
            return try signingKey.signature(for: data)
        } catch {
            throw .signingFailed
        }
    }
    
    public func sharedSecret(with peerX25519PublicKey: Data) throws(CryptoError) -> Data {
        guard peerX25519PublicKey.count == Self.keyByteCount else {
            throw .invalidKeyLength(
                expected: [Self.keyByteCount],
                actual: peerX25519PublicKey.count,
            )
        }
        do {
            let peerKey = try Curve25519.KeyAgreement.PublicKey(
                rawRepresentation: peerX25519PublicKey,
            )
            let secret = try agreementKey.sharedSecretFromKeyAgreement(with: peerKey)
            return secret.withUnsafeBytes { Data($0) }
        } catch {
            throw .keyAgreementFailed
        }
    }
    
}
