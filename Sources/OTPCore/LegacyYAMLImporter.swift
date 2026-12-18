import Foundation

public enum LegacyYAMLImporter {
    public static func defaultLegacyPath() -> URL {
        if let p = ProcessInfo.processInfo.environment["OTP_GENERATOR_SETTING_PATH"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".otp_generator.yml")
    }

    public static func parse(_ text: String) -> [OTPEntry] {
        var inGenerators = false
        var items: [[String: String]] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if !inGenerators {
                if line.hasPrefix("generators:") { inGenerators = true }
                continue
            }
            var body = line
            if body.hasPrefix("-") {
                items.append([:])
                body = String(body.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            guard !items.isEmpty, let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon].trimmingCharacters(in: .whitespaces)
            let value = unquote(body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            items[items.count - 1][key] = value
        }

        return items.compactMap { item in
            guard let name = item["name"], let secret = item["secret"], !name.isEmpty, !secret.isEmpty else { return nil }
            return OTPEntry(name: name, secret: secret)
        }
    }

    public static func load(from url: URL) throws -> [OTPEntry] {
        parse(try String(contentsOf: url, encoding: .utf8))
    }

    private static func unquote(_ s: String) -> String {
        guard s.count >= 2, let first = s.first, let last = s.last, first == last, first == "\"" || first == "'" else {
            return s
        }
        return String(s.dropFirst().dropLast())
    }
}
