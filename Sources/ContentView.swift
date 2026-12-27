import SwiftUI

struct ContentView: View {
    @StateObject private var bluetooth = BluetoothManager()
    @State private var selectedTab: Page = .watch
    @State private var confirmForget = false

    private enum Page: Hashable { case watch, devices, network, terminal, settings }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            page("AsteroidLink") {
                watchPanel
                notificationSummary
                networkSummary
            }
            .tabItem { Label("時計", systemImage: "watch.analog") }
            .tag(Page.watch)

            page("デバイス") {
                devicesPanel
                if !bluetooth.isConnected {
                    savedWatchPanel
                    discoveryPanel
                }
            }
            .tabItem { Label("デバイス", systemImage: "antenna.radiowaves.left.and.right") }
            .tag(Page.devices)

            page("ネット共有") {
                netBridgePanel
            }
            .tabItem { Label("ネット共有", systemImage: "network") }
            .tag(Page.network)

            NavigationStack {
                TerminalView(bluetooth: bluetooth)
                    .navigationTitle("ターミナル")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("ターミナル", systemImage: "terminal") }
            .tag(Page.terminal)

            page("設定") {
                settingsPanel
                notificationPanel
                connectionStatsPanel
                NavigationLink {
                    ScrollView { diagnosticsPanel.padding() }
                        .navigationTitle("診断ログ")
                        .background(Color(uiColor: .systemGroupedBackground))
                } label: {
                    HStack {
                        Label("診断ログ", systemImage: "list.bullet.rectangle")
                            .font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(Color.primary)
                    .cardStyle()
                }
                .buttonStyle(.plain)
                aboutPanel
            }
            .tabItem { Label("設定", systemImage: "gearshape") }
            .tag(Page.settings)
        }
        .tint(.blue)
        .confirmationDialog("登録した時計を削除しますか？", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("アプリ内の登録を削除", role: .destructive) { bluetooth.forgetSavedWatch() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("iPhoneのBluetoothペアリングは削除されません。")
        }
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16, content: content)
                    .padding()
            }
            .navigationTitle(title)
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    private var watchPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "watch.analog")
                    .font(.system(size: 37, weight: .medium))
                    .foregroundStyle(Color.blue)
                    .frame(width: 66, height: 66)
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(bluetooth.connectedName ?? bluetooth.savedWatchName ?? "AsteroidOS")
                        .font(.title2.bold())
                        .lineLimit(2)
                    Label(bluetooth.connectionState, systemImage: bluetooth.isConnected ? "checkmark.circle.fill" : (bluetooth.isConnecting ? "circle.dotted" : "circle"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(bluetooth.isConnected ? Color.green : Color.secondary)
                }
                Spacer(minLength: 0)
            }
            if bluetooth.isConnected {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("バッテリー").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(bluetooth.batteryLevel.map { "\($0)%" } ?? "—")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                if let level = bluetooth.batteryLevel {
                    ProgressView(value: Double(max(0, min(100, level))), total: 100)
                        .tint(level <= 20 ? Color.orange : Color.green)
                        .accessibilityLabel("時計のバッテリー残量")
                        .accessibilityValue("\(level)%")
                } else {
                    Text("残量を取得中…").font(.caption).foregroundStyle(.secondary)
                }
                if let connectedSince = bluetooth.connectedSince {
                    Text("接続開始: \(connectedSince.formatted(date: .omitted, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(bluetooth.isSyncingTime ? "時刻同期中…" : "時刻を同期", systemImage: "clock.arrow.circlepath") {
                    bluetooth.syncTime()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!bluetooth.canSyncTime || bluetooth.isSyncingTime)

                HStack {
                    Button("残量を再取得", systemImage: "arrow.clockwise") { bluetooth.readBattery() }
                    Spacer(minLength: 8)
                    Button("切断", role: .destructive) { bluetooth.disconnect() }
                }
                .buttonStyle(.bordered)
            } else if bluetooth.isConnecting {
                ProgressView("時計に接続しています")
                Button("接続をキャンセル", role: .cancel) { bluetooth.disconnect() }
                    .buttonStyle(.bordered)
            } else {
                Text("時計を接続すると、残量や通知共有の状態を確認できます。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if bluetooth.savedWatchName != nil {
                    Button("再接続", systemImage: "arrow.triangle.2.circlepath") {
                        bluetooth.reconnectSavedWatch()
                    }.buttonStyle(.borderedProminent)
                }
                Button("デバイスを探す", systemImage: "magnifyingglass") { selectedTab = .devices }
                    .buttonStyle(.bordered)
            }
        }
        .cardStyle()
    }

    private var notificationSummary: some View {
        Button {
            selectedTab = .settings
        } label: {
            HStack {
                Image(systemName: "bell.badge").font(.title2).foregroundStyle(Color.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("通知共有").font(.headline)
                    Text(!bluetooth.isConnected ? "接続待ち" : (bluetooth.notificationSharingAuthorized == true ? "iOSで許可済み" : "未許可・確認待ち"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var networkSummary: some View {
        Button {
            selectedTab = .network
        } label: {
            HStack {
                Image(systemName: "network").font(.title2).foregroundStyle(Color.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("NetBridge").font(.headline)
                    Text(bluetooth.netBridgeEnabled ? "中継有効" : (bluetooth.netBridgeAvailable ? "利用可能" : "停止中"))
                        .font(.subheadline)
                        .foregroundStyle(bluetooth.netBridgeEnabled ? Color.green : Color.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var devicesPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Bluetooth", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
            Text(bluetooth.bluetoothState).foregroundStyle(.secondary)
            if bluetooth.isConnected {
                Label("接続中: \(bluetooth.connectedName ?? "AsteroidOS")", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                Button("時計を表示") { selectedTab = .watch }.buttonStyle(.borderedProminent)
                Button("切断する", role: .destructive) { bluetooth.disconnect() }.buttonStyle(.bordered)
            } else if bluetooth.isConnecting {
                ProgressView("接続中…")
                Button("接続をキャンセル", role: .cancel) { bluetooth.disconnect() }.buttonStyle(.bordered)
            } else {
                Button(bluetooth.isScanning ? "スキャン停止" : "デバイスを探す", systemImage: bluetooth.isScanning ? "stop.circle" : "magnifyingglass") {
                    if bluetooth.isScanning { bluetooth.stopScan() } else { bluetooth.startScan() }
                }.buttonStyle(.borderedProminent)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private var savedWatchPanel: some View {
        if let name = bluetooth.savedWatchName {
            VStack(alignment: .leading, spacing: 12) {
                Label("登録済みの時計", systemImage: "bookmark").font(.headline)
                Text(name).font(.title3.bold())
                Text(bluetooth.connectionState).font(.subheadline).foregroundStyle(.secondary)
                Button("再接続", systemImage: "arrow.triangle.2.circlepath") { bluetooth.reconnectSavedWatch() }
                    .buttonStyle(.bordered)
                    .disabled(bluetooth.isConnecting)
                Button("アプリ内の登録を削除", role: .destructive) { confirmForget = true }
                    .buttonStyle(.bordered)
                    .disabled(bluetooth.isConnecting)
            }
            .cardStyle()
        }
    }

    private var discoveryPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("周辺のBLEデバイス", systemImage: "watch.analog").font(.headline)
                Spacer()
                if bluetooth.isScanning { ProgressView() }
            }
            if bluetooth.watches.isEmpty {
                Text(bluetooth.isScanning ? "デバイスを検索しています…" : "時計のBluetoothをオンにして検索してください。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("AsteroidOSを搭載した時計を選択してください。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(bluetooth.watches) { watch in
                    Button {
                        bluetooth.connect(to: watch.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "watch.analog").font(.title2).foregroundStyle(Color.blue)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(watch.name).font(.headline)
                                Text("\(watch.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .foregroundStyle(Color.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(bluetooth.isConnecting)
                    if watch.id != bluetooth.watches.last?.id { Divider() }
                }
            }
        }
        .cardStyle()
    }

    private var aboutPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("AsteroidLink", systemImage: "info.circle").font(.headline)
            Text("バージョン \(version) · RC2").font(.subheadline)
            Text("TeamWearFreedomProject").font(.caption).foregroundStyle(.secondary)
            if let projectURL = URL(string: "https://github.com/TeamWearFreedomProject/AsteroidLink-for-iOS") {
                Link("GitHubリポジトリ", destination: projectURL).font(.subheadline)
            }
        }
        .cardStyle()
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("接続設定", systemImage: "gearshape.2").font(.headline)
            Toggle("前回の時計に自動再接続", isOn: Binding(
                get: { bluetooth.autoReconnectEnabled },
                set: { bluetooth.setAutoReconnect($0) }
            ))
            Toggle("接続時に時刻を自動同期", isOn: Binding(
                get: { bluetooth.autoTimeSyncEnabled },
                set: { bluetooth.setAutoTimeSync($0) }
            ))
            Text("手動切断した場合、アプリの次回起動まで自動再接続を停止します。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var notificationPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("通知共有 (ANCS)", systemImage: "bell.badge").font(.headline)
            Toggle("接続時に通知共有を要求", isOn: Binding(
                get: { bluetooth.requestNotificationSharing },
                set: { bluetooth.setRequestNotificationSharing($0) }
            ))
            if let authorized = bluetooth.notificationSharingAuthorized, bluetooth.isConnected {
                Label(authorized ? "iOSで通知共有が許可済み" : "通知共有が未許可・確認待ち",
                      systemImage: authorized ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(authorized ? Color.green : Color.orange)
                    .font(.subheadline)
            } else {
                Text("時計の接続後に許可状態を確認します。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("変更後は時計を切断して再接続してください。iPhoneの設定 → Bluetooth → 時計の詳細でも通知共有を確認できます。")
                .font(.caption).foregroundStyle(.secondary)
            Text("許可済みでも時計側のANCS受信処理が必要です。このアプリは通知の本文を読み取りません。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var netBridgePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("NetBridge", systemImage: "network").font(.headline)
            Text("iPhoneのWi-Fi経由で時計から対応する配布サーバーへ接続します。W100専用サービスが必要です。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Image(systemName: bluetooth.netBridgeAvailable ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(bluetooth.netBridgeAvailable ? .green : .secondary)
                Text(bluetooth.netBridgeAvailable ? "時計側サービス検出済み" : "時計側サービス未検出")
                    .font(.subheadline.bold())
            }
            Text(bluetooth.netBridgeStatus).font(.caption).foregroundStyle(.secondary)
            if bluetooth.autoTunnelAvailable || bluetooth.autoStartNetBridge {
                Toggle("接続時に自動開始", isOn: Binding(
                    get: { bluetooth.autoStartNetBridge },
                    set: { bluetooth.setAutoStartNetBridge($0) }
                ))
                Text(bluetooth.autoTunnelStatus).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("アップロード").font(.caption).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bluetooth.bridgeUploadedBytes),
                                                  countStyle: .binary))
                        .font(.headline.monospacedDigit())
                }
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("ダウンロード").font(.caption).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bluetooth.bridgeDownloadedBytes),
                                                  countStyle: .binary))
                        .font(.headline.monospacedDigit())
                }
            }
            Button(bluetooth.netBridgeEnabled ? "NetBridgeを停止" : "NetBridgeを開始") {
                bluetooth.setNetBridgeEnabled(!bluetooth.netBridgeEnabled)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!bluetooth.netBridgeEnabled && (!bluetooth.isConnected || !bluetooth.netBridgeAvailable))
            Text("Wi-Fi限定 / 許可済み4ドメイン（Entware含む） / TCP 80・443 / アプリ起動中のみ推奨。対応する時計側ではDNSを自動設定。デフォルトルートは変更しません。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var connectionStatsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("接続統計", systemImage: "chart.bar.xaxis").font(.headline)
            HStack(spacing: 12) {
                statBox("接続成功", count: bluetooth.successfulConnections)
                statBox("予期しない切断", count: bluetooth.unexpectedDisconnects)
            }
            if let reason = bluetooth.lastDisconnectReason {
                Text("直近の切断: \(reason)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .cardStyle()
    }

    private func statBox(_ title: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(count)").font(.title2.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var diagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("診断ログ", systemImage: "list.bullet.rectangle").font(.headline)
            Text(bluetooth.status).font(.subheadline)
            ForEach(bluetooth.events) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Text(entry.timestamp, format: .dateTime.hour().minute().second())
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(entry.message).font(.caption)
                    Spacer(minLength: 0)
                }
            }
            Text("ログにはデバイス名や通信先、エラー情報が含まれることがあります。共有前にご確認ください。").font(.caption).foregroundStyle(.secondary)
            ShareLink(item: bluetooth.events.map { event in
                "\(event.timestamp.formatted(date: .abbreviated, time: .standard)) \(event.message)"
            }.joined(separator: "\n")) {
                Label("ログを共有", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
        }
        .cardStyle()
    }

}

private struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}

private extension View {
    func cardStyle() -> some View { modifier(CardStyle()) }
}

#Preview {
    ContentView()
}
