import Foundation

public struct OTPAuthURI: Equatable, Sendable {
    public var name: String
    public var secret: String
    public var algorithm: OTPAlgorithm
    public var digits: Int
    public var period: Int

    public static func parse(_ string: String) -> OTPAuthURI? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              comps.scheme?.lowercased() == "otpauth",
              comps.host?.lowercased() == "totp"
        else { return nil }

        var params: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let v = item.value { params[item.name.lowercased()] = v }
        }
        guard let secret = params["secret"], !secret.isEmpty else { return nil }

        var label = comps.path
        if label.hasPrefix("/") { label.removeFirst() }

        let algorithm: OTPAlgorithm
        switch params["algorithm"]?.uppercased() {
        case nil, "SHA1": algorithm = .sha1
        case "SHA256": algorithm = .sha256
        case "SHA512": algorithm = .sha512
        default: return nil
        }
        let digits = params["digits"].flatMap { Int($0) } ?? 6
        let period = params["period"].flatMap { Int($0) } ?? 30

        return OTPAuthURI(name: label, secret: secret, algorithm: algorithm, digits: digits, period: period)
    }
}
