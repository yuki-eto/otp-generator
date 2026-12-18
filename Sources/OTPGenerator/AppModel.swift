import AppKit
import LocalAuthentication
import Observation
import OTPCore
import ServiceManagement

enum AppState: Equatable {
    case loading
    case setup
    case locked
    case unlocked
}

private enum AppModelError: LocalizedError {
    case vaultUnavailable

    var errorDescription: String? { "vault が開かれていません" }
}

@MainActor @Observable
final class AppModel {
    static let defaultVaultPath = "~/Library/Mobile Documents/com~apple~CloudDocs/OTPGenerator/vault.otpvault"
    private static let vaultPathKey = "vaultPath"
    private static let touchIDKey = "requireTouchID"

    private(set) var state: AppState = .loading
    private(set) var entries: [OTPEntry] = []
    private(set) var isBusy = false
    private(set) var launchAtLogin = false
    private(set) var hasRememberedPassphrase = false
    var errorMessage: String?
    var notice: String?
    var settingsMessage: String?

    var vaultPath: String {
        didSet { UserDefaults.standard.set(vaultPath, forKey: Self.vaultPathKey) }
    }
    private(set) var requireTouchID: Bool {
        didSet { UserDefaults.standard.set(requireTouchID, forKey: Self.touchIDKey) }
    }

    private var store: VaultStore?
    private var presenter: VaultPresenter?
    private(set) var started = false
    private var lockObservers: [NSObjectProtocol] = []
    private var generation = 0
    private var lastUnreadableNotified = 0
    private var reloading = false
    private var reloadPending = false

    init() {
        let d = UserDefaults.standard
        vaultPath = d.string(forKey: Self.vaultPathKey) ?? Self.defaultVaultPath
        requireTouchID = d.object(forKey: Self.touchIDKey) as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        observeAutoLock()
    }

    private func observeAutoLock() {
        let lockIfUnlocked: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .unlocked else { return }
                self.lock()
            }
        }
        let ws = NSWorkspace.shared.notificationCenter
        lockObservers = [
            ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lockIfUnlocked),
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: lockIfUnlocked),
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: lockIfUnlocked),
        ]
    }

    func refreshLaunchAtLogin() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            settingsMessage = "ログイン時起動の設定に失敗しました: \(error.localizedDescription)"
        }
        refreshLaunchAtLogin()
    }

    var vaultURL: URL {
        URL(fileURLWithPath: (vaultPath as NSString).expandingTildeInPath)
    }

    var isUnlocked: Bool { state == .unlocked }

    var legacyEntries: [OTPEntry] {
        let url = LegacyYAMLImporter.defaultLegacyPath()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return (try? LegacyYAMLImporter.load(from: url)) ?? []
    }

    func start() async {
        guard !started else { return }
        started = true
        await resolveInitialState()
    }

    private func resolveInitialState() async {
        errorMessage = nil
        guard VaultStore.exists(at: vaultURL) else {
            enterSetup()
            return
        }
        refreshRemembered()
        guard hasRememberedPassphrase else {
            state = .locked
            return
        }
        await unlockWithRemembered()
    }

    func unlockWithRemembered() async {
        guard !isBusy else { return }
        let gen = generation
        let account = vaultURL.path
        isBusy = true
        errorMessage = nil
        defer { if gen == generation { isBusy = false } }
        if requireTouchID {
            let ok = await authenticate(reason: "OTP を表示するためにロックを解除")
            guard gen == generation else { return }
            guard ok else {
                state = .locked
                return
            }
        }
        guard let saved = PassphraseKeychain.load(account: account) else {
            state = .locked
            refreshRemembered()
            return
        }
        await unlock(passphrase: saved, remember: false, fromKeychain: true)
    }

    private func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    func setRequireTouchID(_ value: Bool) async {
        if value {
            requireTouchID = true
            return
        }
        if await authenticate(reason: "Touch ID 要求を解除") {
            requireTouchID = false
        }
    }

    func setup(passphrase: String, remember: Bool, importLegacy: Bool) async {
        let url = vaultURL
        let gen = generation
        let initial = importLegacy ? legacyEntries : []
        isBusy = true
        errorMessage = nil
        defer { if gen == generation { isBusy = false } }
        do {
            let key = try await Task.detached {
                try VaultStore.create(at: url, passphrase: passphrase, entries: initial)
            }.value
            guard gen == generation else { return }
            let saved = remember ? rememberPassphrase(passphrase, url: url) : true
            attach(VaultStore(url: url, key: key), entries: initial)
            if !saved { notice = "パスフレーズの記憶に失敗しました" }
        } catch VaultError.alreadyExists {
            guard gen == generation else { return }
            detach()
            state = .locked
            refreshRemembered()
            errorMessage = "この場所には既に vault があります（他の Mac から同期された可能性があります）。パスフレーズで開いてください。"
        } catch {
            guard gen == generation else { return }
            errorMessage = "作成に失敗しました: \(error.localizedDescription)"
        }
    }

    func unlock(passphrase: String, remember: Bool, fromKeychain: Bool = false) async {
        let url = vaultURL
        let gen = generation
        isBusy = true
        errorMessage = nil
        defer { if gen == generation { isBusy = false } }
        do {
            let (key, loaded) = try await Task.detached {
                try VaultStore.unlock(at: url, passphrase: passphrase)
            }.value
            guard gen == generation else { return }
            let saved = remember ? rememberPassphrase(passphrase, url: url) : true
            attach(VaultStore(url: url, key: key), entries: loaded)
            if !saved { notice = "パスフレーズの記憶に失敗しました" }
        } catch VaultError.wrongPassphrase {
            guard gen == generation else { return }
            if fromKeychain {
                forgetRemembered(url: url)
                errorMessage = "記憶していたパスフレーズが無効になりました。再入力してください。"
            } else {
                errorMessage = "パスフレーズが違います"
            }
            state = .locked
        } catch {
            guard gen == generation else { return }
            errorMessage = "開けませんでした: \(error.localizedDescription)"
            state = .locked
        }
    }

    private func rememberPassphrase(_ passphrase: String, url: URL) -> Bool {
        defer { refreshRemembered() }
        do {
            try PassphraseKeychain.save(passphrase: passphrase, account: url.path)
            return true
        } catch {
            return false
        }
    }

    private func forgetRemembered(url: URL) {
        PassphraseKeychain.delete(account: url.path)
        refreshRemembered()
    }

    private func refreshRemembered() {
        hasRememberedPassphrase = PassphraseKeychain.exists(account: vaultURL.path)
    }

    private func attach(_ store: VaultStore, entries: [OTPEntry]) {
        detach()
        self.store = store
        self.entries = entries
        startPresenter(url: store.url)
        state = .unlocked
        reload()
    }

    private func startPresenter(url: URL) {
        let p = VaultPresenter(url: url) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        p.start()
        presenter = p
    }

    private func detach() {
        generation += 1
        presenter?.stop()
        presenter = nil
        store = nil
        entries = []
        isBusy = false
        lastUnreadableNotified = 0
        reloading = false
        reloadPending = false
    }

    private func enterSetup() {
        detach()
        state = .setup
        startPresenter(url: vaultURL)
    }

    func lock() {
        detach()
        errorMessage = nil
        if VaultStore.exists(at: vaultURL) {
            state = .locked
            refreshRemembered()
        } else {
            enterSetup()
        }
    }

    func reload() {
        if state == .setup {
            if !isBusy, VaultStore.exists(at: vaultURL) {
                detach()
                refreshRemembered()
                state = .locked
            }
            return
        }
        guard let store, state == .unlocked else { return }
        // 同時に複数走らせず、実行中に来た要求は終了後に 1 回だけまとめて再実行する
        guard !reloading else {
            reloadPending = true
            return
        }
        reloading = true
        let gen = generation
        Task {
            defer {
                if gen == generation {
                    reloading = false
                    if reloadPending {
                        reloadPending = false
                        reload()
                    }
                }
            }
            do {
                let (resolution, loaded) = try await Task.detached {
                    let resolution = try? store.resolveConflicts()
                    return (resolution, try store.load())
                }.value
                guard gen == generation else { return }
                if loaded != entries { entries = loaded }
                if let resolution {
                    var messages: [String] = []
                    if resolution.merged > 0 {
                        messages.append("他の Mac との競合を \(resolution.merged) 件マージしました")
                    }
                    if resolution.unreadable > 0, resolution.unreadable != lastUnreadableNotified {
                        messages.append("開けない競合ファイルが \(resolution.unreadable) 件あります（別のパスフレーズの可能性）")
                    }
                    lastUnreadableNotified = resolution.unreadable
                    if !messages.isEmpty { notice = messages.joined(separator: "\n") }
                }
            } catch VaultError.keyMismatch {
                guard gen == generation else { return }
                handleKeyMismatch(url: store.url)
            } catch {
                // 破損・一時的な読み込み失敗（同期途中など）は次回の通知で再試行する
            }
        }
    }

    private func handleKeyMismatch(url: URL) {
        PassphraseKeychain.delete(account: url.path)
        lock()
        errorMessage = "別の端末でパスフレーズが変更されました。再入力してください。"
    }

    func add(_ entry: OTPEntry) async throws {
        try await mutate { ($0 + [entry], ()) }
    }

    func delete(_ entry: OTPEntry) async {
        do {
            try await mutate { ($0.filter { $0.id != entry.id }, ()) }
        } catch {
            errorMessage = "削除に失敗しました: \(error.localizedDescription)"
        }
    }

    private func mutate<T: Sendable>(
        _ transform: @escaping @Sendable ([OTPEntry]) throws -> ([OTPEntry], T)
    ) async throws -> T {
        guard let store else { throw AppModelError.vaultUnavailable }
        let gen = generation
        do {
            let (result, extra) = try await Task.detached {
                var extra: T?
                let result = try store.mutate { current in
                    let (updated, value) = try transform(current)
                    extra = value
                    return updated
                }
                return (result, extra)
            }.value
            if gen == generation { entries = result }
            guard let extra else { throw AppModelError.vaultUnavailable }
            return extra
        } catch VaultError.keyMismatch {
            if gen == generation { handleKeyMismatch(url: store.url) }
            throw VaultError.keyMismatch
        }
    }

    func copy(code: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(code, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }

    func importLegacyViaPanel() {
        guard store != nil else {
            notice = "vault が開かれていないため取り込めません"
            return
        }
        let panel = NSOpenPanel()
        panel.message = "旧設定ファイル (.yml) を選択"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = LegacyYAMLImporter.defaultLegacyPath().deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let incoming = try LegacyYAMLImporter.load(from: url)
                let added = try await mutate { current in
                    var result = current
                    var count = 0
                    for e in incoming where !result.contains(where: { $0.name == e.name && $0.secret == e.secret }) {
                        result.append(e)
                        count += 1
                    }
                    return (result, count)
                }
                notice = "\(added) 件取り込みました（重複 \(incoming.count - added) 件をスキップ）"
            } catch {
                notice = "取り込みに失敗しました: \(error.localizedDescription)"
            }
        }
    }

    func changeVaultViaPanel() {
        guard !isBusy else { return }
        let panel = NSSavePanel()
        panel.message = "既存の vault を選ぶか、新しい保存場所を指定してください"
        panel.nameFieldStringValue = "vault.otpvault"
        panel.canCreateDirectories = true
        panel.directoryURL = vaultURL.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        detach()
        errorMessage = nil
        state = .loading
        vaultPath = url.path
        Task { await resolveInitialState() }
    }

    func forgetPassphrase() {
        forgetRemembered(url: vaultURL)
        settingsMessage = "記憶したパスフレーズを削除しました"
    }
}
