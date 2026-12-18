import Foundation
import Testing
@testable import OTPCore

private func entry(_ ascii: String, _ algo: OTPAlgorithm, digits: Int = 8) -> OTPEntry {
    OTPEntry(name: "t", secret: Base32.encode(Data(ascii.utf8)), algorithm: algo, digits: digits)
}

@Suite struct TOTPTests {
    static let vectors: [(Int, String, String, String)] = [
        (59, "94287082", "46119246", "90693936"),
        (1_111_111_109, "07081804", "68084774", "25091201"),
        (1_111_111_111, "14050471", "67062674", "99943326"),
        (1_234_567_890, "89005924", "91819424", "93441116"),
        (2_000_000_000, "69279037", "90698825", "38618901"),
        (20_000_000_000, "65353130", "77737706", "47863826"),
    ]

    @Test func rfc6238Vectors() throws {
        let s1 = entry("12345678901234567890", .sha1)
        let s256 = entry("12345678901234567890123456789012", .sha256)
        let s512 = entry(String(repeating: "1234567890", count: 6) + "1234", .sha512)
        for (t, a, b, c) in Self.vectors {
            let date = Date(timeIntervalSince1970: TimeInterval(t))
            #expect(try TOTP.code(for: s1, at: date) == a)
            #expect(try TOTP.code(for: s256, at: date) == b)
            #expect(try TOTP.code(for: s512, at: date) == c)
        }
    }

    @Test func defaultSixDigits() throws {
        let e = entry("12345678901234567890", .sha1, digits: 6)
        #expect(try TOTP.code(for: e, at: Date(timeIntervalSince1970: 59)) == "287082")
    }

    @Test func remaining() {
        #expect(TOTP.remainingSeconds(period: 30, at: Date(timeIntervalSince1970: 60)) == 30)
        #expect(TOTP.remainingSeconds(period: 30, at: Date(timeIntervalSince1970: 59)) == 1)
    }

    @Test func invalidSecret() {
        #expect(!TOTP.validate(secret: "!!!"))
        #expect(TOTP.validate(secret: "JBSWY3DPEHPK3PXP"))
        #expect(throws: TOTPError.self) {
            try TOTP.code(for: OTPEntry(name: "x", secret: "1"), at: Date())
        }
    }

    @Test func entryDecodeDefaults() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","secret":"AAAA"}"#
        let e = try JSONDecoder().decode(OTPEntry.self, from: Data(json.utf8))
        #expect(e.algorithm == .sha1 && e.digits == 6 && e.period == 30)
    }
}

@Suite struct Base32Tests {
    @Test func knownValues() throws {
        #expect(try Base32.decode("MZXW6YTBOI======") == Data("foobar".utf8))
        #expect(try Base32.decode("MZXW6") == Data("foo".utf8))
        #expect(Base32.encode(Data("foobar".utf8)) == "MZXW6YTBOI")
    }

    @Test func lenientInput() throws {
        #expect(try Base32.decode("mzxw 6ytb-oi") == Data("foobar".utf8))
        #expect(try Base32.decode("MZXW6YTBOI") == Base32.decode("MZXW6YTBOI======"))
    }

    @Test func invalid() {
        #expect(throws: Base32Error.self) { try Base32.decode("MZXW1") }
        #expect(throws: Base32Error.self) { try Base32.decode("") }
    }
}

@Suite struct OTPAuthURITests {
    @Test func parses() throws {
        let u = try #require(OTPAuthURI.parse(
            "otpauth://totp/Example%3Aalice%40x.com?secret=JBSWY3DPEHPK3PXP&issuer=Example&algorithm=SHA256&digits=8&period=60"))
        #expect(u.name == "Example:alice@x.com")
        #expect(u.secret == "JBSWY3DPEHPK3PXP")
        #expect(u.algorithm == .sha256 && u.digits == 8 && u.period == 60)
    }

    @Test func decodesPercentOnce() throws {
        let u = try #require(OTPAuthURI.parse("otpauth://totp/a%2541?secret=JBSWY3DPEHPK3PXP"))
        #expect(u.name == "a%41")
    }

    @Test func defaultsAndRejects() throws {
        let u = try #require(OTPAuthURI.parse("otpauth://totp/foo?secret=ABCD"))
        #expect(u.algorithm == .sha1 && u.digits == 6 && u.period == 30)
        #expect(OTPAuthURI.parse("otpauth://hotp/foo?secret=ABCD") == nil)
        #expect(OTPAuthURI.parse("otpauth://totp/foo") == nil)
        #expect(OTPAuthURI.parse("JBSWY3DPEHPK3PXP") == nil)
    }
}

@Suite struct VaultCryptoTests {
    static let iters = 10_000
    let entries = [OTPEntry(name: "a", secret: "JBSWY3DPEHPK3PXP")]

    @Test func roundTrip() throws {
        let key = try VaultCrypto.newKey(passphrase: "hunter22", iterations: Self.iters)
        let file = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        let (_, payload) = try VaultCrypto.decrypt(file, passphrase: "hunter22")
        #expect(payload.entries == entries)
        #expect(try VaultCrypto.decrypt(file, key: key).entries == entries)
        let file2 = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        #expect(file != file2)
    }

    @Test func wrongPassphrase() throws {
        let key = try VaultCrypto.newKey(passphrase: "hunter22", iterations: Self.iters)
        let file = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        #expect(throws: VaultError.wrongPassphrase) {
            try VaultCrypto.decrypt(file, passphrase: "nope-nope")
        }
    }

    @Test func tampered() throws {
        let key = try VaultCrypto.newKey(passphrase: "hunter22", iterations: Self.iters)
        let file = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        var obj = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
        var raw = try #require(Data(base64Encoded: obj["data"] as! String))
        raw[raw.count - 1] ^= 0x01
        obj["data"] = raw.base64EncodedString()
        let bad = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: VaultError.wrongPassphrase) { try VaultCrypto.decrypt(bad, passphrase: "hunter22") }
        #expect(throws: VaultError.corrupted) { try VaultCrypto.decrypt(bad, key: key) }
    }

    @Test func truncatedData() throws {
        let key = try VaultCrypto.newKey(passphrase: "hunter22", iterations: Self.iters)
        let file = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        var obj = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
        obj["data"] = Data([1, 2, 3]).base64EncodedString()
        let bad = try JSONSerialization.data(withJSONObject: obj)
        #expect(throws: VaultError.corrupted) { try VaultCrypto.decrypt(bad, passphrase: "hunter22") }
        #expect(throws: VaultError.corrupted) { try VaultCrypto.decrypt(bad, key: key) }
    }

    @Test func rejectsOutOfRangeKDFParams() {
        func envelope(iterations: Int, salt: String) -> Data {
            Data(#"{"version":1,"kdf":{"name":"PBKDF2-HMAC-SHA256","iterations":\#(iterations),"salt":"\#(salt)"},"cipher":"AES-256-GCM","data":"AA=="}"#.utf8)
        }
        let goodSalt = Data(count: 16).base64EncodedString()
        for file in [
            envelope(iterations: 5_000_000_000, salt: goodSalt),
            envelope(iterations: 0, salt: goodSalt),
            envelope(iterations: 600_000, salt: ""),
            envelope(iterations: 600_000, salt: Data(count: 8).base64EncodedString()),
        ] {
            #expect(throws: VaultError.unsupportedFormat) { try VaultCrypto.decrypt(file, passphrase: "x") }
        }
    }

    @Test func deriveKeyRejectsHugeIterations() {
        #expect(throws: VaultError.keyDerivationFailed) {
            try VaultCrypto.deriveKey(passphrase: "x", salt: Data(count: 16), iterations: 5_000_000_000)
        }
        #expect(throws: VaultError.keyDerivationFailed) {
            try VaultCrypto.deriveKey(passphrase: "x", salt: Data(count: 16), iterations: 0)
        }
    }

    @Test func normalizesPassphrase() throws {
        let nfc = "\u{304C}passphrase"
        let nfd = "\u{304B}\u{3099}passphrase"
        let key = try VaultCrypto.newKey(passphrase: nfd, iterations: Self.iters)
        let file = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        let (_, payload) = try VaultCrypto.decrypt(file, passphrase: nfc)
        #expect(payload.entries == entries)
    }

    @Test func unknownVersion() throws {
        let json = #"{"version":2,"kdf":{"name":"PBKDF2-HMAC-SHA256","iterations":1,"salt":"AA=="},"cipher":"AES-256-GCM","data":"AA=="}"#
        #expect(throws: VaultError.unsupportedVersion(2)) {
            try VaultCrypto.decrypt(Data(json.utf8), passphrase: "x")
        }
    }
}

@Suite struct VaultStoreTests {
    @Test func lifecycle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("sub/vault.otpvault")

        let first = OTPEntry(name: "a", secret: "JBSWY3DPEHPK3PXP")
        _ = try VaultStore.create(at: url, passphrase: "passphrase1", entries: [first], iterations: 10_000)

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let (key, loaded) = try VaultStore.unlock(at: url, passphrase: "passphrase1")
        #expect(loaded == [first])

        let store = VaultStore(url: url, key: key)
        let second = OTPEntry(name: "b", secret: "JBSWY3DPEHPK3PXP")
        try store.mutate { $0 + [second] }
        try store.mutate { $0.filter { $0.id != first.id } }

        let (_, again) = try VaultStore.unlock(at: url, passphrase: "passphrase1")
        #expect(again == [second])
        #expect(try store.load() == [second])
        let attrs2 = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs2[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func createDoesNotOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vault.otpvault")
        _ = try VaultStore.create(at: url, passphrase: "passphrase1", entries: [], iterations: 10_000)
        let original = try Data(contentsOf: url)
        #expect(throws: VaultError.alreadyExists) {
            try VaultStore.create(at: url, passphrase: "other-pass", entries: [], iterations: 10_000)
        }
        #expect(try Data(contentsOf: url) == original)
    }
}

@Suite struct VaultMergeTests {
    static let iters = 10_000
    let a = OTPEntry(name: "a", secret: "JBSWY3DPEHPK3PXP")
    let b = OTPEntry(name: "b", secret: "JBSWY3DPEHPK3PXP")
    let c = OTPEntry(name: "c", secret: "JBSWY3DPEHPK3PXP")

    @Test func decodesLegacyPayload() throws {
        let json = #"{"entries":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","secret":"AAAA"}],"updatedAt":"2024-01-01T00:00:00Z"}"#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let p = try dec.decode(VaultPayload.self, from: Data(json.utf8))
        #expect(p.entries.count == 1 && p.deletedIDs.isEmpty)
    }

    @Test func mergeKeepsBothAdditionsInOrder() {
        let base = VaultPayload(entries: [a, b])
        let other = VaultPayload(entries: [a, c])
        #expect(VaultMerge.merge(base, [other]).entries == [a, b, c])
    }

    @Test func mergeAppliesDeletions() {
        let base = VaultPayload(entries: [a], deletedIDs: [b.id])
        let other = VaultPayload(entries: [a, b, c], deletedIDs: [a.id])
        let m = VaultMerge.merge(base, [other])
        #expect(m.entries == [c])
        #expect(m.deletedIDs == [b.id, a.id])
    }

    @Test func mergePrefersBase() {
        var changed = a
        changed.name = "changed"
        let m = VaultMerge.merge(VaultPayload(entries: [a]), [VaultPayload(entries: [changed])])
        #expect(m.entries == [a])
    }

    @Test func mutateRecordsDeletion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vault.otpvault")
        let key = try VaultStore.create(at: url, passphrase: "passphrase1", entries: [a, b], iterations: Self.iters)
        let store = VaultStore(url: url, key: key)
        try store.mutate { $0.filter { $0.id != a.id } }
        let payload = try VaultCrypto.decrypt(Data(contentsOf: url), key: key)
        #expect(payload.entries == [b])
        #expect(payload.deletedIDs == [a.id])

        try store.mutate { $0.filter { $0.id != b.id } }
        let second = try VaultCrypto.decrypt(Data(contentsOf: url), key: key)
        #expect(second.entries.isEmpty)
        #expect(second.deletedIDs == [a.id, b.id])
    }

    @Test func identicalAliasDoesNotRewrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vault.otpvault")
        let key = try VaultStore.create(at: url, passphrase: "passphrase1", entries: [a, b], iterations: Self.iters)
        let store = VaultStore(url: url, key: key, discardsToTrash: false)
        let before = try Data(contentsOf: url)

        let alias = dir.appendingPathComponent("vault 2.otpvault")
        try VaultCrypto.encrypt(VaultPayload(entries: [b]), key: key).write(to: alias)

        let result = try store.resolveConflicts()
        #expect(result.merged == 1)
        #expect(try Data(contentsOf: url) == before)
        #expect(!FileManager.default.fileExists(atPath: alias.path))
    }

    @Test func resolvesAliasFilesOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vault.otpvault")
        let key = try VaultStore.create(at: url, passphrase: "passphrase1", entries: [a, b], iterations: Self.iters)
        let store = VaultStore(url: url, key: key, discardsToTrash: false)

        let alias = dir.appendingPathComponent("vault 2.otpvault")
        let other = VaultPayload(entries: [a, c], deletedIDs: [b.id])
        try VaultCrypto.encrypt(other, key: key).write(to: alias)

        let foreignKey = try VaultCrypto.newKey(passphrase: "other-pass", iterations: Self.iters)
        let foreign = dir.appendingPathComponent("vault 3.otpvault")
        try VaultCrypto.encrypt(VaultPayload(entries: []), key: foreignKey).write(to: foreign)

        let ignored = ["vault copy.otpvault", "other 2.otpvault"].map { dir.appendingPathComponent($0) }
        for u in ignored { try VaultCrypto.encrypt(VaultPayload(entries: [OTPEntry(name: "x", secret: "AAAA")]), key: key).write(to: u) }

        let result = try store.resolveConflicts()
        #expect(result.merged == 1)
        #expect(result.unreadable == 1)
        #expect(try store.load() == [a, c])
        #expect(!FileManager.default.fileExists(atPath: alias.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        for u in ignored { #expect(FileManager.default.fileExists(atPath: u.path)) }
    }
}

@Suite struct LegacyYAMLTests {
    @Test func parses() {
        let yml = """
        generators:
        - name: aws-foo
          secret: ABCDEFGH
        - secret: "QRSTUVWX"
          name: 'quoted name'
        """
        let e = LegacyYAMLImporter.parse(yml)
        #expect(e.map(\.name) == ["aws-foo", "quoted name"])
        #expect(e.map(\.secret) == ["ABCDEFGH", "QRSTUVWX"])
    }
}
