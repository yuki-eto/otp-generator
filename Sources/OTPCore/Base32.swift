import Foundation

public enum Base32Error: Error, Equatable {
    case invalidCharacter(Character)
    case empty
}

public enum Base32 {
    private static let alphabet: [UInt8: UInt8] = {
        var map: [UInt8: UInt8] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8.enumerated() {
            map[c] = UInt8(i)
        }
        return map
    }()

    public static func decode(_ string: String) throws -> Data {
        var buffer: UInt32 = 0
        var bits = 0
        var out = Data()
        var count = 0
        for ch in string.uppercased() {
            if ch.isWhitespace || ch == "-" || ch == "=" { continue }
            guard let ascii = ch.asciiValue, let v = alphabet[ascii] else {
                throw Base32Error.invalidCharacter(ch)
            }
            count += 1
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        if count == 0 { throw Base32Error.empty }
        return out
    }

    public static func encode(_ data: Data) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(chars[Int((buffer >> UInt32(bits)) & 0x1F)])
            }
            buffer &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 {
            out.append(chars[Int((buffer << UInt32(5 - bits)) & 0x1F)])
        }
        return out
    }
}
