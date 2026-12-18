import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: Error, Equatable {
    case wrongPassphrase
    case unsupportedVersion(Int)
    case unsupportedFormat
    case corrupted
    case keyDerivationFailed
    case keyMismatch
    case alreadyExists
}

public struct VaultKey: Sendable {
    let keyData: Data
    public let salt: Data
    public let iterations: Int

    var symmetricKey: SymmetricKey { SymmetricKey(data: keyData) }
}

public struct VaultPayload: Codable, Equatable, Sendable {
    public var entries: [OTPEntry]
    public var updatedAt: Date
    public var deletedIDs: [UUID]

    public init(entries: [OTPEntry], updatedAt: Date = Date(), deletedIDs: [UUID] = []) {
        self.entries = entries
        self.updatedAt = updatedAt
        self.deletedIDs = deletedIDs
    }

    private enum CodingKeys: String, CodingKey {
        case entries, updatedAt, deletedIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decode([OTPEntry].self, forKey: .entries)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deletedIDs = try c.decodeIfPresent([UUID].self, forKey: .deletedIDs) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(entries, forKey: .entries)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(deletedIDs, forKey: .deletedIDs)
    }
}

struct VaultEnvelope: Codable {
    struct KDF: Codable {
        var name: String
        var iterations: Int
        var salt: String
    }

    var version: Int
    var kdf: KDF
    var cipher: String
    var data: String
}

public enum VaultCrypto {
    public static let defaultIterations = 600_000
    static let iterationRange = 10_000...10_000_000
    static let minSaltLength = 16
    static let kdfName = "PBKDF2-HMAC-SHA256"
    static let cipherName = "AES-256-GCM"
    static let aad = Data("otpvault-v1".utf8)

    public static func deriveKey(passphrase: String, salt: Data, iterations: Int = defaultIterations) throws -> VaultKey {
        guard iterations >= 1, iterations <= Int(UInt32.max) else { throw VaultError.keyDerivationFailed }
        var derived = [UInt8](repeating: 0, count: 32)
        let pass = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        let status = pass.withUnsafeBufferPointer { passPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) },
                    pass.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { throw VaultError.keyDerivationFailed }
        return VaultKey(keyData: Data(derived), salt: salt, iterations: iterations)
    }

    public static func newKey(passphrase: String, iterations: Int = defaultIterations) throws -> VaultKey {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard status == errSecSuccess else { throw VaultError.keyDerivationFailed }
        return try deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
    }

    public static func encrypt(_ payload: VaultPayload, key: VaultKey) throws -> Data {
        let plain = try payloadEncoder().encode(payload)
        let sealed = try AES.GCM.seal(plain, using: key.symmetricKey, authenticating: aad)
        guard let combined = sealed.combined else { throw VaultError.corrupted }
        let envelope = VaultEnvelope(
            version: 1,
            kdf: .init(name: kdfName, iterations: key.iterations, salt: key.salt.base64EncodedString()),
            cipher: cipherName,
            data: combined.base64EncodedString()
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(envelope)
    }

    public static func decrypt(_ file: Data, passphrase: String) throws -> (VaultKey, VaultPayload) {
        let (envelope, salt) = try parse(file)
        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: envelope.kdf.iterations)
        return (key, try open(envelope, key: key, authFailure: .wrongPassphrase))
    }

    public static func decrypt(_ file: Data, key: VaultKey) throws -> VaultPayload {
        let (envelope, salt) = try parse(file)
        guard salt == key.salt, envelope.kdf.iterations == key.iterations else {
            throw VaultError.keyMismatch
        }
        return try open(envelope, key: key, authFailure: .corrupted)
    }

    private static func parse(_ file: Data) throws -> (VaultEnvelope, Data) {
        let envelope: VaultEnvelope
        do {
            envelope = try JSONDecoder().decode(VaultEnvelope.self, from: file)
        } catch {
            throw VaultError.corrupted
        }
        guard envelope.version == 1 else { throw VaultError.unsupportedVersion(envelope.version) }
        guard envelope.kdf.name == kdfName, envelope.cipher == cipherName else {
            throw VaultError.unsupportedFormat
        }
        guard let salt = Data(base64Encoded: envelope.kdf.salt) else { throw VaultError.corrupted }
        guard iterationRange.contains(envelope.kdf.iterations), salt.count >= minSaltLength else {
            throw VaultError.unsupportedFormat
        }
        return (envelope, salt)
    }

    private static func open(_ envelope: VaultEnvelope, key: VaultKey, authFailure: VaultError) throws -> VaultPayload {
        guard let combined = Data(base64Encoded: envelope.data) else { throw VaultError.corrupted }
        let box: AES.GCM.SealedBox
        do { box = try AES.GCM.SealedBox(combined: combined) } catch { throw VaultError.corrupted }
        let plain: Data
        do {
            plain = try AES.GCM.open(box, using: key.symmetricKey, authenticating: aad)
        } catch {
            throw authFailure
        }
        do {
            return try payloadDecoder().decode(VaultPayload.self, from: plain)
        } catch {
            throw VaultError.corrupted
        }
    }

    private static func payloadEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private static func payloadDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
