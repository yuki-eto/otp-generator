import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var passphrase = ""
    @State private var confirm = ""
    @State private var remember = true
    @State private var importLegacy = true
    @State private var legacyCount = 0

    private var validationMessage: String? {
        if passphrase.count < 8 { return "パスフレーズは 8 文字以上にしてください" }
        if passphrase != confirm { return "確認用パスフレーズが一致しません" }
        return nil
    }

    var body: some View {
        Form {
            Text("新しい vault を作成").font(.headline)
            Text(model.vaultURL.path)
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if model.vaultURL.path.contains("Mobile Documents") {
                Text("他の Mac で既に作成済みなら、iCloud の同期完了を待ってから開いてください")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SecureField("パスフレーズ", text: $passphrase)
            SecureField("パスフレーズ（確認）", text: $confirm)
            if legacyCount > 0 {
                Toggle("~/.otp_generator.yml から \(legacyCount) 件取り込む", isOn: $importLegacy)
            }
            Toggle("この Mac に記憶する", isOn: $remember)
            if let msg = model.errorMessage ?? (passphrase.isEmpty ? nil : validationMessage) {
                Text(msg).foregroundStyle(.red).font(.caption)
            }
            if model.isBusy {
                ProgressView("鍵を生成中…")
            } else {
                Button("作成") {
                    Task { await model.setup(passphrase: passphrase, remember: remember, importLegacy: importLegacy && legacyCount > 0) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(validationMessage != nil)
            }
        }
        .formStyle(.grouped)
        .disabled(model.isBusy)
        .onAppear { legacyCount = model.legacyEntries.count }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var passphrase = ""
    @State private var remember = true

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 36)).foregroundStyle(.secondary)
            Text("ロック中").font(.headline)
            SecureField("パスフレーズ", text: $passphrase)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
                .disabled(model.isBusy)
            Toggle("この Mac に記憶する", isOn: $remember)
                .disabled(model.isBusy)
            if let msg = model.errorMessage {
                Text(msg).foregroundStyle(.red).font(.caption).multilineTextAlignment(.center)
            }
            if model.isBusy {
                ProgressView("復号中…")
            } else {
                Button("ロック解除", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(passphrase.isEmpty)
                if model.hasRememberedPassphrase {
                    Button("Touch ID で解除") { Task { await model.unlockWithRemembered() } }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func submit() {
        guard !passphrase.isEmpty, !model.isBusy else { return }
        let p = passphrase
        passphrase = ""
        Task { await model.unlock(passphrase: p, remember: remember) }
    }
}
