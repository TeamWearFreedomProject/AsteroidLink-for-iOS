import Foundation
import Combine
import CoreBluetooth

struct DiscoveredWatch: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
}

struct ConnectionEvent: Identifiable {
    let id = UUID()
    let timestamp = Date()
    let message: String
}

/// CoreBluetooth central for AsteroidOS's documented BLE GATT profiles.
/// Background handling is experimental and constrained by iOS.
final class BluetoothManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var watches: [DiscoveredWatch] = []
    @Published private(set) var bluetoothState = "Bluetoothを初期化中…"
    @Published private(set) var status = "時計を探す準備中"
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var connectedName: String?
    @Published private(set) var batteryLevel: Int?
    @Published private(set) var canSyncTime = false
    @Published private(set) var savedWatchName: String?
    @Published private(set) var connectionState = "未接続"
    @Published private(set) var autoReconnectEnabled = true
    @Published private(set) var autoTimeSyncEnabled = true
    @Published private(set) var reconnectAttempts = 0
    @Published private(set) var successfulConnections = 0
    @Published private(set) var unexpectedDisconnects = 0
    @Published private(set) var lastDisconnectReason: String?
    @Published private(set) var connectedSince: Date?
    @Published private(set) var isSyncingTime = false
    @Published private(set) var events: [ConnectionEvent] = []

    private var central: CBCentralManager!
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var batteryCharacteristic: CBCharacteristic?
    private var timeCharacteristic: CBCharacteristic?
    private var reconnectTask: DispatchWorkItem?
    private var stableConnectionTask: DispatchWorkItem?
    private var timeWriteTimeoutTask: DispatchWorkItem?
    private var lastTimeSyncAt: Date?
    private var timeSyncOrigin = "手動"
    private var userDisconnected = false
    private var isConnecting = false
    private var didSyncThisConnection = false

    private enum Defaults {
        static let watchID = "asteroidlink.savedWatchID"
        static let watchName = "asteroidlink.savedWatchName"
        static let reconnect = "asteroidlink.autoReconnect"
        static let time = "asteroidlink.autoTimeSync"
    }

    private var savedWatchID: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: Defaults.watchID) else { return nil }
        return UUID(uuidString: raw)
    }

    private func log(_ text: String) {
        status = text
        events.insert(ConnectionEvent(message: text), at: 0)
        if events.count > 40 { events.removeLast(events.count - 40) }
    }

    func setAutoReconnect(_ enabled: Bool) {
        autoReconnectEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Defaults.reconnect)
        if enabled {
            userDisconnected = false
            log("自動再接続をONにしました")
            if !isConnected && !isConnecting { reconnectSavedWatch() }
        } else {
            reconnectTask?.cancel()
            reconnectTask = nil
            log("自動再接続をOFFにしました")
        }
    }

    func setAutoTimeSync(_ enabled: Bool) {
        autoTimeSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Defaults.time)
        log(enabled ? "接続時の自動時刻同期をON" : "接続時の自動時刻同期をOFF")
    }

    func reconnectSavedWatch() {
        guard central.state == .poweredOn else {
            log("BluetoothをONにしてな")
            return
        }
        guard !isConnected && !isConnecting else { return }
        guard let id = savedWatchID else {
            startScan()
            return
        }
        if let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first {
            connectPeripheral(peripheral, reason: "保存済みの時計に再接続")
        } else {
            log("保存済みの時計がキャッシュにないためスキャン")
            startScan()
        }
    }

    private func connectPeripheral(_ peripheral: CBPeripheral, reason: String) {
        guard central.state == .poweredOn else { return }
        if let old = connectedPeripheral, old.identifier != peripheral.identifier,
           old.state != .disconnected {
            central.cancelPeripheralConnection(old)
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        stopScan()
        connectedPeripheral = peripheral
        connectedName = watches.first(where: { $0.id == peripheral.identifier })?.name
            ?? peripheral.name ?? savedWatchName
        batteryLevel = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        canSyncTime = false
        peripheral.delegate = self
        userDisconnected = false
        connectionState = "接続中"
        if peripheral.state == .connected {
            finishConnection(peripheral)
        } else if peripheral.state == .connecting {
            isConnecting = true
            log("接続待ち: \(connectedName ?? "watch")")
        } else {
            isConnecting = true
            log("\(reason): \(connectedName ?? "watch")")
            central.connect(peripheral, options: nil)
        }
    }

    private func retryConnection(reason: String) {
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        timeWriteTimeoutTask?.cancel()
        timeWriteTimeoutTask = nil
        isSyncingTime = false
        connectedSince = nil
        isConnected = false
        isConnecting = false
        unexpectedDisconnects += 1
        lastDisconnectReason = reason
        batteryLevel = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        canSyncTime = false
        connectionState = "再接続待ち"
        guard autoReconnectEnabled && !userDisconnected,
              let peripheral = connectedPeripheral else {
            log(reason)
            return
        }
        reconnectAttempts += 1
        let delays: [Double] = [2, 4, 8, 15, 30]
        let delay = delays[min(reconnectAttempts - 1, delays.count - 1)]
        log("\(reason) → \(Int(delay))秒後に再接続")
        reconnectTask?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.autoReconnectEnabled, !self.userDisconnected,
                  self.central.state == .poweredOn else { return }
            self.connectPeripheral(peripheral, reason: "自動再接続 \(self.reconnectAttempts)回目")
        }
        reconnectTask = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard autoReconnectEnabled, let id = savedWatchID,
              let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let peripheral = peripherals.first(where: { $0.identifier == id }) else { return }
        connectedPeripheral = peripheral
        peripheral.delegate = self
        connectedName = peripheral.name ?? savedWatchName
        log("Bluetooth接続状態を復元")
        if peripheral.state == .connected {
            finishConnection(peripheral)
        } else if peripheral.state == .disconnected {
            connectPeripheral(peripheral, reason: "復元後に再接続")
        } else {
            isConnecting = true
            connectionState = "接続復元中"
        }
    }

    private let asteroidAdvertisementUUID = CBUUID(string: "00000000-0000-0000-0000-00A57E401D05")
    private let batteryServiceUUID = CBUUID(string: "180F")
    private let batteryLevelUUID = CBUUID(string: "2A19")
    private let timeServiceUUID = CBUUID(string: "00005071-0000-0000-0000-00A57E401D05")
    private let timeSetUUID = CBUUID(string: "00005001-0000-0000-0000-00A57E401D05")

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        autoReconnectEnabled = (defaults.object(forKey: Defaults.reconnect) as? Bool) ?? true
        autoTimeSyncEnabled = (defaults.object(forKey: Defaults.time) as? Bool) ?? true
        savedWatchName = defaults.string(forKey: Defaults.watchName)
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "org.teamwearfreedom.asteroidlink.central"]
        )
        log("AsteroidLink v0.2 起動")
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothState = "Bluetooth ON"
            log("Bluetooth接続準備完了")
            if autoReconnectEnabled && !userDisconnected && savedWatchID != nil {
                reconnectSavedWatch()
            } else {
                startScan()
            }
        case .poweredOff:
            bluetoothState = "BluetoothがOFF"
            stopScan()
            resetConnection()
            log("iPhoneのBluetoothをONにしてな")
        case .unauthorized:
            bluetoothState = "Bluetoothの使用が許可されていません"
            isScanning = false
            status = "設定からAsteroidLinkのBluetoothアクセスを許可してな"
        case .unsupported:
            bluetoothState = "BLE非対応"
            isScanning = false
        case .resetting:
            bluetoothState = "Bluetoothを再起動中"
            isScanning = false
        case .unknown:
            bluetoothState = "Bluetoothの状態を確認中"
            isScanning = false
        @unknown default:
            bluetoothState = "不明なBluetooth状態"
            isScanning = false
        }
    }

    func startScan() {
        guard central.state == .poweredOn else {
            status = "Bluetoothが利用可能になるまで待ってな"
            return
        }
        guard !isScanning else { return }
        watches = []
        discoveredPeripherals = [:]
        isScanning = true
        status = "周辺のBLEデバイスを検索中…"
        // No UUID filter: some AsteroidOS versions advertise different subsets of services.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let advertisedServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isAsteroid = advertisedServices.contains(asteroidAdvertisementUUID)
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = localName ?? peripheral.name ?? (isAsteroid ? "AsteroidOS Watch" : nil)
        guard let name, !name.isEmpty else { return }

        discoveredPeripherals[peripheral.identifier] = peripheral
        let watch = DiscoveredWatch(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        if let index = watches.firstIndex(where: { $0.id == watch.id }) {
            watches[index] = watch
        } else {
            watches.append(watch)
        }
        watches.sort { $0.rssi > $1.rssi }
        // Reconnect only to the exact previously approved peripheral UUID.
        if autoReconnectEnabled && !userDisconnected && !isConnected && !isConnecting,
           peripheral.identifier == savedWatchID {
            connectPeripheral(peripheral, reason: "保存済みの時計を発見")
        }
    }

    func connect(to id: UUID) {
        guard let peripheral = discoveredPeripherals[id] else {
            status = "もう一度スキャンしてな"
            return
        }
        reconnectAttempts = 0
        userDisconnected = false
        connectPeripheral(peripheral, reason: "手動接続")
    }

    func disconnect() {
        userDisconnected = true
        reconnectTask?.cancel()
        reconnectTask = nil
        let peripheral = connectedPeripheral
        resetConnection()
        connectionState = "手動切断"
        log("切断しました（この起動中は自動再接続を停止）")
        if let peripheral {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        finishConnection(peripheral)
    }

    private func finishConnection(_ peripheral: CBPeripheral) {
        reconnectTask?.cancel()
        reconnectTask = nil
        isConnecting = false
        isConnected = true
        successfulConnections += 1
        connectedSince = Date()
        // Don't reset the backoff on an unstable connection that lasts only a few seconds.
        stableConnectionTask?.cancel()
        let id = peripheral.identifier
        let stableTask = DispatchWorkItem { [weak self] in
            guard let self, self.isConnected, self.connectedPeripheral?.identifier == id else { return }
            self.reconnectAttempts = 0
            self.log("安定接続30秒経過。再接続カウンターをリセット")
        }
        stableConnectionTask = stableTask
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: stableTask)
        lastTimeSyncAt = nil
        didSyncThisConnection = false
        userDisconnected = false
        connectionState = "接続済み"
        connectedName = connectedName ?? peripheral.name ?? savedWatchName ?? "AsteroidOS"
        savedWatchName = connectedName
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Defaults.watchID)
        UserDefaults.standard.set(connectedName, forKey: Defaults.watchName)
        log("接続成功: \(connectedName ?? "watch")")
        peripheral.delegate = self
        peripheral.discoverServices([batteryServiceUUID, timeServiceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        retryConnection(reason: "接続失敗: \(describe(error))")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        retryConnection(reason: error == nil ? "接続が切れました（理由なし）" : "切断: \(describe(error))")
    }

    private func describe(_ error: Error?) -> String {
        guard let error else { return "理由不明" }
        let value = error as NSError
        return "\(value.domain) (code \(value.code)): \(value.localizedDescription)"
    }

    private func resetConnection() {
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        timeWriteTimeoutTask?.cancel()
        timeWriteTimeoutTask = nil
        connectedSince = nil
        isSyncingTime = false
        isConnected = false
        isConnecting = false
        connectedName = nil
        connectedPeripheral = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        batteryLevel = nil
        canSyncTime = false
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        if let error {
            status = "サービス検索失敗: \(error.localizedDescription)"
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            status = "対象のBLEサービスが見つからへん"
            return
        }
        for service in services {
            if service.uuid == batteryServiceUUID {
                peripheral.discoverCharacteristics([batteryLevelUUID], for: service)
            } else if service.uuid == timeServiceUUID {
                peripheral.discoverCharacteristics([timeSetUUID], for: service)
            }
        }
        status = "接続済み。対応機能を確認中…"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        if let error {
            status = "Characteristic検索失敗: \(error.localizedDescription)"
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == batteryLevelUUID && service.uuid == batteryServiceUUID {
                batteryCharacteristic = characteristic
                if characteristic.properties.contains(.read) {
                    peripheral.readValue(for: characteristic)
                }
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            }
            if characteristic.uuid == timeSetUUID && service.uuid == timeServiceUUID {
                timeCharacteristic = characteristic
                canSyncTime = characteristic.properties.contains(.write) ||
                              characteristic.properties.contains(.writeWithoutResponse)
                if autoTimeSyncEnabled && canSyncTime && !didSyncThisConnection {
                    didSyncThisConnection = true
                    log("自動時刻同期を開始")
                    syncTime(manual: false)
                }
            }
        }
        if !isSyncingTime && !didSyncThisConnection {
            status = "GATT準備完了"
        }
    }

    func readBattery() {
        guard let peripheral = connectedPeripheral, let characteristic = batteryCharacteristic else {
            status = "時計のBattery Serviceがまだ利用できへん"
            return
        }
        peripheral.readValue(for: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        if let error {
            status = "読み取り失敗: \(error.localizedDescription)"
            return
        }
        guard characteristic.uuid == batteryLevelUUID,
              let value = characteristic.value?.first, value <= 100 else { return }
        let previous = batteryLevel
        batteryLevel = Int(value)
        if previous != Int(value) {
            log("バッテリー残量を取得: \(value)%")
        }
    }

    /// Write AsteroidOS time once. In-flight and rapid duplicate requests are suppressed.
    func syncTime(manual: Bool = true) {
        guard let peripheral = connectedPeripheral,
              let characteristic = timeCharacteristic, canSyncTime else {
            log("時計のTime Serviceが利用できへん")
            return
        }
        if isSyncingTime {
            log("時刻同期は処理中。重複送信を抑制")
            return
        }
        if let lastTimeSyncAt, Date().timeIntervalSince(lastTimeSyncAt) < 5 {
            log("前回の同期から5秒以内のため重複送信を抑制")
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        guard let year = parts.year, (1900...2155).contains(year),
              let month = parts.month, let day = parts.day,
              let hour = parts.hour, let minute = parts.minute, let second = parts.second else {
            log("時刻データを生成できませんでした")
            return
        }
        let payload = Data([UInt8(year - 1900), UInt8(month - 1), UInt8(day),
                            UInt8(hour), UInt8(minute), UInt8(second)])
        let writeType: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse

        timeSyncOrigin = manual ? "手動" : "自動"
        isSyncingTime = writeType == .withResponse
        lastTimeSyncAt = Date()
        peripheral.writeValue(payload, for: characteristic, type: writeType)
        if writeType == .withResponse {
            log("\(timeSyncOrigin)時刻同期を送信、確認応答待ち")
            timeWriteTimeoutTask?.cancel()
            let id = peripheral.identifier
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.isSyncingTime,
                      self.connectedPeripheral?.identifier == id else { return }
                self.isSyncingTime = false
                self.log("時刻同期の確認応答がタイムアウト（送信結果は不明）")
            }
            timeWriteTimeoutTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: task)
        } else {
            log("\(timeSyncOrigin)時刻同期データ送信済み（応答なし）")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier,
              characteristic.uuid == timeSetUUID else { return }
        timeWriteTimeoutTask?.cancel()
        timeWriteTimeoutTask = nil
        isSyncingTime = false
        log(error == nil ? "\(timeSyncOrigin)時刻同期の書き込み成功" : "\(timeSyncOrigin)時刻同期失敗: \(describe(error))")
    }
}
