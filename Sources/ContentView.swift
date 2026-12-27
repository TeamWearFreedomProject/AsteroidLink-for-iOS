import SwiftUI

struct ContentView: View {
    @StateObject private var bluetooth = BluetoothManager()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    savedWatchPanel

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Bluetooth", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.headline)
                        Text(bluetooth.bluetoothState)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button(bluetooth.isScanning ? "スキャン停止" : "デバイスを探す") {
                                if bluetooth.isScanning {
                                    bluetooth.stopScan()
                                } else {
                                    bluetooth.startScan()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .cardStyle()

                    if bluetooth.isConnected {
                        VStack(alignment: .leading, spacing: 16) {
                            Label("接続済み: \(bluetooth.connectedName ?? "AsteroidOS")", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.green)
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("WATCH BATTERY").font(.caption).foregroundStyle(.secondary)
                                    Text(bluetooth.batteryLevel.map { "\($0)%" } ?? "—")
                                        .font(.system(size: 38, weight: .bold, design: .rounded))
                                }
                                Spacer()
                                Image(systemName: "battery.100percent")
                                    .font(.system(size: 34))
                                    .foregroundStyle(.cyan)
                            }
                            if let connectedSince = bluetooth.connectedSince {
                                Text("接続開始: \(connectedSince.formatted(date: .omitted, time: .standard))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button("バッテリーを再取得", systemImage: "arrow.clockwise") {
                                bluetooth.readBattery()
                            }
                            .buttonStyle(.bordered)
                            Button(bluetooth.isSyncingTime ? "時刻同期中…" : "時計の時刻をiPhoneに合わせる", systemImage: "clock.arrow.circlepath") {
                                bluetooth.syncTime()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!bluetooth.canSyncTime || bluetooth.isSyncingTime)
                            Button("切断する", role: .destructive) {
                                bluetooth.disconnect()
                            }
                            .buttonStyle(.bordered)
                        }
                        .cardStyle()
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("周辺のデバイス", systemImage: "watch.analog")
                                .font(.headline)
                            Spacer()
                            Text("\(bluetooth.watches.count)台")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if bluetooth.watches.isEmpty {
                            Text("時計が見つからないときは、AsteroidOS側のBluetoothをONにして、近くで再スキャンしてな。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ForEach(bluetooth.watches) { watch in
                                Button {
                                    bluetooth.connect(to: watch.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "applewatch")
                                            .font(.title2)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(watch.name).font(.headline)
                                            Text("\(watch.rssi) dBm")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if watch.id != bluetooth.watches.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("STATUS").font(.caption).foregroundStyle(.secondary)
                        Text(bluetooth.status).font(.subheadline)
                    }
                    .cardStyle()

                    settingsPanel
                    notificationPanel
                    netBridgePanel
                    connectionStatsPanel
                    diagnosticsPanel
                    Text("Prototype 0.10.0 • NetBridge TCP試作。時計側デーモンの導入が必要。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("AsteroidLink")
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    @ViewBuilder
    private var savedWatchPanel: some View {
        if !bluetooth.isConnected, let name = bluetooth.savedWatchName {
            VStack(alignment: .leading, spacing: 10) {
                Label("前回の時計", systemImage: "bookmark.fill").font(.headline)
                Text(name).font(.title3.bold())
                Text("状態: \(bluetooth.connectionState)")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !bluetooth.isConnected {
                    Button("前回の時計に再接続", systemImage: "arrow.triangle.2.circlepath") {
                        bluetooth.reconnectSavedWatch()
                    }
                    .buttonStyle(.bordered)
                }
                if bluetooth.reconnectAttempts > 0 {
                    Text("再接続試行: \(bluetooth.reconnectAttempts)回")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .cardStyle()
        }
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
            Label("NetBridge · Experimental", systemImage: "network").font(.headline)
            Text("iPhoneのWi-FiをW100へ中継する試作機能。時計側に専用GATTデーモンを導入するまで利用できません。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Image(systemName: bluetooth.netBridgeAvailable ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(bluetooth.netBridgeAvailable ? .green : .secondary)
                Text(bluetooth.netBridgeAvailable ? "W100 NetBridge GATT検出済み" : "W100 NetBridge GATT未検出")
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
            ForEach(bluetooth.events.prefix(8)) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Text(entry.timestamp, format: .dateTime.hour().minute().second())
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(entry.message).font(.caption)
                    Spacer(minLength: 0)
                }
            }
            ShareLink(item: bluetooth.events.map { event in
                "\(event.timestamp.formatted(date: .abbreviated, time: .standard)) \(event.message)"
            }.joined(separator: "\n")) {
                Label("ログを共有", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
        }
        .cardStyle()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label("AsteroidOS × iOS", systemImage: "watch.analog")
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer()
                Text("v0.10.0").font(.caption.bold()).foregroundStyle(.secondary)
            }
            Text("Watch your watch. Connect your way.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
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
