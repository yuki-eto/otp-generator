import Foundation

public enum OTPAlgorithm: String, Codable, Sendable, Hashable, CaseIterable {
    case sha1
    case sha256
    case sha512
}

public struct OTPEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var secret: String
    public var algorithm: OTPAlgorithm
    public var digits: Int
    public var period: Int

    public init(
        id: UUID = UUID(),
        name: String,
        secret: String,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30
    ) {
        self.id = id
        self.name = name
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, secret, algorithm, digits, period
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        secret = try c.decode(String.self, forKey: .secret)
        algorithm = try c.decodeIfPresent(OTPAlgorithm.self, forKey: .algorithm) ?? .sha1
        digits = try c.decodeIfPresent(Int.self, forKey: .digits) ?? 6
        period = try c.decodeIfPresent(Int.self, forKey: .period) ?? 30
    }
}
