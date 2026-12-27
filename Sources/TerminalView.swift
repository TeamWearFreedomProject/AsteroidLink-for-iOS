import SwiftUI

/// PTY-backed line-oriented transcript; not a full VT screen emulator.
struct TerminalView: View {
    @ObservedObject var bluetooth: BluetoothManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var command = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(bluetooth.terminalStatus, systemImage: bluetooth.terminalActive ? "checkmark.circle.fill" : "terminal")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(bluetooth.terminalActive ? Color.green : Color.secondary)
                Spacer()
                if bluetooth.terminalActive || bluetooth.terminalStarting {
                    Button("終了", role: .destructive) { bluetooth.stopTerminal() }
                        .buttonStyle(.bordered)
                } else {
                    Button("接続") { bluetooth.startTerminal() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!bluetooth.terminalAvailable)
                }
            }
            if !bluetooth.terminalAvailable {
                Text("時計との接続と、r8以降の時計側サービスが必要です。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !bluetooth.terminalActive {
                Text("時計側で明示的に許可した ceres ユーザーのシェルです。root権限はありません。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading) {
                        Text(bluetooth.terminalOutput.isEmpty ? "$ " : bluetooth.terminalOutput)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("terminal-end")
                    }
                    .padding(12)
                }
                .background(Color(red: 0.055, green: 0.07, blue: 0.09), in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: bluetooth.terminalOutput) { _, _ in
                    proxy.scrollTo("terminal-end", anchor: .bottom)
                }
            }

            HStack(spacing: 8) {
                Button("Ctrl+C") { bluetooth.sendTerminal("\u{03}") }
                Button("Tab") { bluetooth.sendTerminal("\t") }
                Button { bluetooth.sendTerminal("\u{1B}[A") } label: { Image(systemName: "arrow.up") }
                    .accessibilityLabel("上矢印")
                Button { bluetooth.sendTerminal("\u{1B}[B") } label: { Image(systemName: "arrow.down") }
                    .accessibilityLabel("下矢印")
                Spacer(minLength: 0)
                Button { bluetooth.clearTerminalOutput() } label: { Image(systemName: "trash") }
                    .accessibilityLabel("出力を消去")
            }
            .buttonStyle(.bordered)
            .font(.caption)
            .disabled(!bluetooth.terminalActive)

            HStack {
                TextField("コマンド", text: $command)
                    .font(.system(.body, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .accessibilityLabel("コマンドを送信")
            }
            .disabled(!bluetooth.terminalActive)
            Text("前景のみ・行ベースの表示。全画面型TUIは未対応。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onDisappear { bluetooth.stopTerminal() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { bluetooth.stopTerminal() }
        }
    }

    private func send() {
        guard bluetooth.terminalActive else { return }
        bluetooth.sendTerminal(command + "\n")
        command = ""
    }
}
