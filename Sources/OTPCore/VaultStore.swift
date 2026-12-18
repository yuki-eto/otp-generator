import Foundation

public struct ConflictResolution: Sendable {
    public var merged: Int
    public var unreadable: Int

    public init(merged: Int, unreadable: Int) {
        self.merged = merged
        self.unreadable = unreadable
    }
}

public final class VaultStore: Sendable {
    public let url: URL
    public let key: VaultKey
    let discardsToTrash: Bool

    public convenience init(url: URL, key: VaultKey) {
        self.init(url: url, key: key, discardsToTrash: true)
    }

    init(url: URL, key: VaultKey, discardsToTrash: Bool) {
        self.url = url
        self.key = key
        self.discardsToTrash = discardsToTrash
    }

    public static func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @discardableResult
    public static func create(
        at url: URL,
        passphrase: String,
        entries: [OTPEntry],
        iterations: Int = VaultCrypto.defaultIterations
    ) throws -> VaultKey {
        let key = try VaultCrypto.newKey(passphrase: passphrase, iterations: iterations)
        let data = try VaultCrypto.encrypt(VaultPayload(entries: entries), key: key)
        try coordinatedWrite(at: url, options: []) { target in
            guard !FileManager.default.fileExists(atPath: target.path) else { throw VaultError.alreadyExists }
            try write(data, to: target)
        }
        return key
    }

    public static func unlock(at url: URL, passphrase: String) throws -> (VaultKey, [OTPEntry]) {
        let file = try coordinatedRead(at: url)
        let (key, payload) = try VaultCrypto.decrypt(file, passphrase: passphrase)
        return (key, payload.entries)
    }

    public func load() throws -> [OTPEntry] {
        try Self.load(at: url, key: key)
    }

    public static func load(at url: URL, key: VaultKey) throws -> [OTPEntry] {
        let file = try coordinatedRead(at: url)
        return try VaultCrypto.decrypt(file, key: key).entries
    }

    @discardableResult
    public func mutate(_ transform: ([OTPEntry]) throws -> [OTPEntry]) throws -> [OTPEntry] {
        var result: [OTPEntry] = []
        try Self.coordinatedWrite(at: url) { target in
            let file = try Data(contentsOf: target)
            let payload = try VaultCrypto.decrypt(file, key: key)
            result = try transform(payload.entries)
            let kept = Set(result.map(\.id))
            var deleted = payload.deletedIDs
            var known = Set(deleted)
            for e in payload.entries where !kept.contains(e.id) && known.insert(e.id).inserted {
                deleted.append(e.id)
            }
            let data = try VaultCrypto.encrypt(VaultPayload(entries: result, deletedIDs: deleted), key: key)
            try Self.write(data, to: target)
        }
        return result
    }

    public func resolveConflicts() throws -> ConflictResolution {
        var unreadable = 0
        var versions: [NSFileVersion] = []
        var aliases: [URL] = []
        var candidates: [VaultPayload] = []

        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
            if let payload = Self.decryptCandidate(at: version.url, key: key) {
                versions.append(version)
                candidates.append(payload)
            } else {
                unreadable += 1
            }
        }
        for alias in conflictCopyURLs() {
            if let payload = Self.decryptCandidate(at: alias, key: key) {
                aliases.append(alias)
                candidates.append(payload)
            } else {
                unreadable += 1
            }
        }
        guard !candidates.isEmpty else { return ConflictResolution(merged: 0, unreadable: unreadable) }

        try Self.coordinatedWrite(at: url) { target in
            let file = try Data(contentsOf: target)
            let current = try VaultCrypto.decrypt(file, key: key)
            let merged = VaultMerge.merge(current, candidates)
            // 内容が同じなら書かない（自分の通知や他の Mac との解決の往復で書き込みが連鎖しないように）
            guard !VaultMerge.sameContent(current, merged) else { return }
            try Self.write(try VaultCrypto.encrypt(merged, key: key), to: target)
        }

        if !versions.isEmpty {
            var coordError: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { _ in
                for version in versions {
                    version.isResolved = true
                    try? version.remove()
                }
            }
        }
        for alias in aliases { Self.discard(alias, toTrash: discardsToTrash) }
        return ConflictResolution(merged: versions.count + aliases.count, unreadable: unreadable)
    }

    private func conflictCopyURLs() -> [URL] {
        let nfc = \String.precomposedStringWithCanonicalMapping
        let base = NSRegularExpression.escapedPattern(for: url.deletingPathExtension().lastPathComponent[keyPath: nfc])
        let ext = NSRegularExpression.escapedPattern(for: url.pathExtension[keyPath: nfc])
        let suffix = ext.isEmpty ? "" : "\\.\(ext)"
        guard let regex = try? NSRegularExpression(pattern: "^\(base) \\d+\(suffix)$") else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        return names
            .filter {
                let name = $0[keyPath: nfc]
                return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            }
            .sorted()
            .map { url.deletingLastPathComponent().appendingPathComponent($0) }
    }

    private static func decryptCandidate(at url: URL, key: VaultKey) -> VaultPayload? {
        guard let data = try? coordinatedRead(at: url) else { return nil }
        return try? VaultCrypto.decrypt(data, key: key)
    }

    private static func discard(_ url: URL, toTrash: Bool) {
        var coordError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
            if toTrash, (try? FileManager.default.trashItem(at: target, resultingItemURL: nil)) != nil { return }
            try? FileManager.default.removeItem(at: target)
        }
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func coordinatedRead(at url: URL) throws -> Data {
        var coordError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { target in
            result = Result { try Data(contentsOf: target) }
        }
        if let coordError { throw coordError }
        guard let result else { throw VaultError.corrupted }
        return try result.get()
    }

    private static func coordinatedWrite(at url: URL, options: NSFileCoordinator.WritingOptions = .forReplacing, _ body: (URL) throws -> Void) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &coordError) { target in
            do { try body(target) } catch { failure = error }
        }
        if let coordError { throw coordError }
        if let failure { throw failure }
    }
}

public final class VaultPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    public let presentedItemURL: URL?
    public let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = url
        presentedItemOperationQueue = OperationQueue()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
        self.onChange = onChange
        super.init()
    }

    public func start() {
        NSFileCoordinator.addFilePresenter(self)
    }

    public func stop() {
        NSFileCoordinator.removeFilePresenter(self)
    }

    public func presentedItemDidChange() {
        onChange()
    }

    public func presentedItemDidGain(_ version: NSFileVersion) {
        onChange()
    }

    public func presentedItemDidResolveConflict(_ version: NSFileVersion) {
        onChange()
    }
}
