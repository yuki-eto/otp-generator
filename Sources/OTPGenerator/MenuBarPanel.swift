import AppKit
import OTPCore
import SwiftUI

private enum PanelMode: Equatable {
    case list
    case adding
    case deleting(OTPEntry)
}

struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @State private var mode: PanelMode = .list
    @State private var autoUnlockTried = false
    @State private var hideCount = 0

    var body: some View {
        VStack(spacing: 0) {
            Banner()
            content
            if mode == .list {
                Divider()
                PanelToolbar(onAdd: { mode = .adding })
            }
        }
        .frame(width: 320)
        .background(WindowVisibilityObserver(
            onShow: { handleAppear() },
            onHide: {
                autoUnlockTried = false
                hideCount += 1
                mode = .list
            }
        ))
        .onChange(of: model.state) { _, new in
            if new != .unlocked { mode = .list }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).frame(height: 120)
        case .setup:
            SetupView().frame(height: 440).id(hideCount)
        case .locked:
            LockView().id(hideCount)
        case .unlocked:
            switch mode {
            case .list:
                EntryList(onDelete: { mode = .deleting($0) })
            case .adding:
                AddEntryForm(onDone: { mode = .list })
            case .deleting(let entry):
                DeleteConfirm(entry: entry, onDone: { mode = .list })
            }
        }
    }

    private func handleAppear() {
        let first = !model.started
        if first { autoUnlockTried = true }
        model.reload()
        Task {
            await model.start()
            if model.state == .locked, model.hasRememberedPassphrase, !autoUnlockTried {
                autoUnlockTried = true
                await model.unlockWithRemembered()
            }
        }
    }
}

// MenuBarExtra(.window) はビューを保持したまま表示/非表示するため onAppear/onDisappear が毎回は呼ばれない。
// key 状態は Touch ID や NSOpenPanel でも変わるため、ホストウィンドウの可視状態（occlusion）で開閉を検知する。
private struct WindowVisibilityObserver: NSViewRepresentable {
    let onShow: () -> Void
    let onHide: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = TrackingView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onShow = onShow
        context.coordinator.onHide = onHide
    }

    final class TrackingView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator {
        weak var window: NSWindow?
        var onShow: () -> Void = {}
        var onHide: () -> Void = {}
        private var visible = false
        nonisolated(unsafe) private var token: NSObjectProtocol?

        func attach(to window: NSWindow?) {
            guard let window, self.window == nil else { return }
            self.window = window
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            update()
        }

        private func update() {
            guard let window else { return }
            let now = window.isVisible && window.occlusionState.contains(.visible)
            guard now != visible else { return }
            visible = now
            now ? onShow() : onHide()
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }
    }
}

private struct Banner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if model.state == .unlocked, let message = model.errorMessage {
                row(message, color: .red) { model.errorMessage = nil }
            }
            if let notice = model.notice {
                row(notice, color: .secondary) { model.notice = nil }
            }
        }
    }

    private func row(_ text: String, color: Color, close: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.caption).foregroundStyle(color == .red ? .red : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain).font(.caption)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(color.opacity(0.15))
    }
}

private struct EntryList: View {
    @Environment(AppModel.self) private var model
    let onDelete: (OTPEntry) -> Void
    @State private var copiedID: OTPEntry.ID?
    @State private var copyTask: Task<Void, Never>?

    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)), by: 1)) { context in
            VStack(spacing: 0) {
                CountdownHeader(date: context.date)
                Divider()
                if model.entries.isEmpty {
                    Text("＋ から追加してください")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 100)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.entries) { entry in
                                row(entry, date: context.date)
                                Divider()
                            }
                        }
                    }
                    .frame(height: min(CGFloat(model.entries.count) * 58, 380))
                }
            }
        }
    }

    private func row(_ entry: OTPEntry, date: Date) -> some View {
        let code = try? TOTP.code(for: entry, at: date)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.body).lineLimit(1)
                if let code {
                    Text(Self.format(code))
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                } else {
                    Text("エラー").foregroundStyle(.red)
                }
            }
            Spacer()
            if entry.period != 30 {
                Text("残り \(TOTP.remainingSeconds(period: entry.period, at: date)) 秒")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if copiedID == entry.id {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .frame(width: 24)
            } else {
                Button { copy(entry) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help("コピー")
                    .disabled(code == nil)
                    .frame(width: 24)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { copy(entry) }
        .contextMenu {
            Button("削除…", role: .destructive) { onDelete(entry) }
        }
    }

    private func copy(_ entry: OTPEntry) {
        guard let code = try? TOTP.code(for: entry, at: Date()) else { return }
        model.copy(code: code)
        copiedID = entry.id
        copyTask?.cancel()
        copyTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedID = nil }
        }
    }

    static func format(_ code: String) -> String {
        guard code.count == 6 || code.count == 8 else { return code }
        let mid = code.index(code.startIndex, offsetBy: code.count / 2)
        return code[..<mid] + " " + code[mid...]
    }
}

private struct DeleteConfirm: View {
    @Environment(AppModel.self) private var model
    let entry: OTPEntry
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("「\(entry.name)」を削除しますか？").font(.headline).multilineTextAlignment(.center)
            HStack {
                Button("キャンセル", action: onDone).keyboardShortcut(.cancelAction)
                Button("削除", role: .destructive) {
                    Task { await model.delete(entry) }
                    onDone()
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

private struct AddEntryForm: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void
    @State private var name = ""
    @State private var secret = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("アカウントを追加").font(.headline)
            TextField("名前", text: $name)
            TextField("シークレット（Base32 または otpauth:// URI）", text: $secret)
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("キャンセル", action: onDone).keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || secret.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
    }

    private func save() {
        let input = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = OTPEntry(name: name.trimmingCharacters(in: .whitespaces), secret: input)
        if let uri = OTPAuthURI.parse(input) {
            entry.secret = uri.secret
            entry.algorithm = uri.algorithm
            entry.digits = uri.digits
            entry.period = uri.period
            if entry.name.isEmpty { entry.name = uri.name }
        }
        guard TOTP.validate(secret: entry.secret), (try? TOTP.code(for: entry)) != nil else {
            error = "シークレットが不正です"
            return
        }
        if entry.name.isEmpty { entry.name = "名称未設定" }
        saving = true
        Task {
            do {
                try await model.add(entry)
                onDone()
            } catch {
                self.error = "保存に失敗しました: \(error.localizedDescription)"
                model.errorMessage = self.error
                saving = false
            }
        }
    }
}

private struct PanelToolbar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if model.state == .unlocked {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                }
                .help("追加")
                Button { model.lock() } label: { Image(systemName: "lock.fill") }
                    .help("ロック")
                Menu {
                    Button("旧設定ファイルから取り込む…") { model.importLegacyViaPanel() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("その他")
            }
            Spacer()
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: { Image(systemName: "gearshape") }
                .help("設定")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("終了")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}
