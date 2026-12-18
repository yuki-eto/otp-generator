import CryptoKit
import Foundation

public enum TOTPError: Error, Equatable {
    case invalidSecret
    case invalidParameters
}

public enum TOTP {
    public static func code(for entry: OTPEntry, at date: Date = Date()) throws -> String {
        guard entry.period > 0, (1...10).contains(entry.digits) else {
            throw TOTPError.invalidParameters
        }
        let keyData: Data
        do {
            keyData = try Base32.decode(entry.secret)
        } catch {
            throw TOTPError.invalidSecret
        }
        let counter = UInt64(max(0, floor(date.timeIntervalSince1970 / Double(entry.period))))
        var message = counter.bigEndian
        let msg = Data(bytes: &message, count: 8)
        let key = SymmetricKey(data: keyData)

        let mac: [UInt8]
        switch entry.algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: msg, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: msg, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: msg, using: key))
        }

        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        var modulus: UInt64 = 1
        for _ in 0..<entry.digits { modulus *= 10 }
        let value = UInt64(binary) % modulus
        let s = String(value)
        return String(repeating: "0", count: max(0, entry.digits - s.count)) + s
    }

    public static func remainingSeconds(period: Int, at date: Date = Date()) -> Int {
        guard period > 0 else { return 0 }
        let elapsed = Int(floor(date.timeIntervalSince1970)) % period
        return period - elapsed
    }

    public static func validate(secret: String) -> Bool {
        guard let data = try? Base32.decode(secret) else { return false }
        return !data.isEmpty
    }
}
