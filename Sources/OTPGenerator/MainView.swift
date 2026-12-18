import OTPCore
import SwiftUI

struct CountdownHeader: View {
    let date: Date

    var body: some View {
        let period = 30
        let remaining = TOTP.remainingSeconds(period: period, at: date)
        HStack(spacing: 10) {
            Gauge(value: Double(remaining), in: 0...Double(period)) { EmptyView() }
                .gaugeStyle(.accessoryCircularCapacity)
                .scaleEffect(0.6)
                .frame(width: 32, height: 32)
            Text("残り \(remaining) 秒").monospacedDigit()
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            LabeledContent("vault の場所") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(model.vaultURL.path)
                        .font(.caption).textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                    Button("変更…") { model.changeVaultViaPanel() }
                        .disabled(model.isBusy)
                }
            }
            Toggle("Touch ID を要求する", isOn: Binding(
                get: { model.requireTouchID },
                set: { value in Task { await model.setRequireTouchID(value) } }
            ))
            Toggle("ログイン時に起動", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            Button("この Mac に記憶したパスフレーズを削除") { model.forgetPassphrase() }
            if let message = model.settingsMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            model.settingsMessage = nil
            model.refreshLaunchAtLogin()
        }
    }
}
