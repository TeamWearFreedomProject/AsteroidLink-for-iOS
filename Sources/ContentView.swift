import SwiftUI

struct ContentView: View {
    @StateObject private var bluetooth = BluetoothManager()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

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
                            Button("バッテリーを再取得", systemImage: "arrow.clockwise") {
                                bluetooth.readBattery()
                            }
                            .buttonStyle(.bordered)
                            Button("時計の時刻をiPhoneに合わせる", systemImage: "clock.arrow.circlepath") {
                                bluetooth.syncTime()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!bluetooth.canSyncTime)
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

                    Text("Prototype 0.1 • BLE battery / time sync only. 通知同期やバックグラウンド接続はまだ未実装。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("AsteroidLink")
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AsteroidOS × iOS")
                .font(.largeTitle.bold())
            Text("Watch your watch. Connect your way.")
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
