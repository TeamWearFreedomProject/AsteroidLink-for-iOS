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
    @Published private(set) var isConnecting = false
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
    @Published private(set) var requestNotificationSharing = true
    @Published private(set) var notificationSharingAuthorized: Bool?
    @Published private(set) var netBridgeAvailable = false
    @Published private(set) var netBridgeEnabled = false
    @Published private(set) var autoTunnelAvailable = false
    @Published private(set) var autoTunnelStatus = "自動制御未検出"
    @Published private(set) var autoStartNetBridge = false
    @Published private(set) var netBridgeStatus = "W100のNetBridgeサービス待ち"
    @Published private(set) var bridgeUploadedBytes = 0
    @Published private(set) var bridgeDownloadedBytes = 0

    @Published private(set) var terminalAvailable = false
    @Published private(set) var terminalActive = false
    @Published private(set) var terminalStarting = false
    @Published private(set) var terminalStatus = "時計側ターミナル未検出"
    @Published private(set) var terminalOutput = ""
    private let terminalUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290006")
    private var terminalCharacteristic: CBCharacteristic?
    private var terminalTimer: Timer?
    private var terminalWanted = false
    private var terminalReadAt: Date?
    private var terminalWriteAt: Date?
    private var terminalClosePending = false
    private var terminalInputQueue: [Data] = []
    private var terminalBytes = Data()

    func startTerminal() {
        guard isConnected, terminalAvailable, terminalWriteAt == nil,
              terminalReadAt == nil, !terminalWanted else { return }
        clearTerminalOutput()
        terminalWanted = true
        terminalStarting = true
        terminalStatus = "接続要求中…"
        terminalWrite(Data([1]))
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.pollTerminal()
        }
        terminalTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopTerminal() {
        let hadSession = terminalWanted || terminalActive || terminalStarting
        terminalWanted = false
        terminalActive = false
        terminalStarting = false
        terminalTimer?.invalidate()
        terminalTimer = nil
        terminalInputQueue.removeAll()
        if hadSession {
            terminalStatus = "停止要求中"
            if terminalWriteAt != nil { terminalClosePending = true }
            else { terminalWrite(Data([0])) }
        }
    }

    func clearTerminalOutput() {
        terminalBytes.removeAll()
        terminalOutput = ""
    }

    func sendTerminal(_ input: String) {
        guard terminalWanted, terminalActive, let peripheral = connectedPeripheral else { return }
        let bytes = Data(input.utf8)
        guard !bytes.isEmpty, bytes.count <= 1024,
              terminalInputQueue.reduce(0, { $0 + $1.count }) + bytes.count <= 4096 else {
            terminalStatus = "入力が長すぎるか、送信キューが満杯です"
            return
        }
        let chunk = max(1, min(180, peripheral.maximumWriteValueLength(for: .withResponse) - 1))
        for start in stride(from: 0, to: bytes.count, by: chunk) {
            var packet = Data([2])
            packet.append(bytes.subdata(in: start..<min(bytes.count, start + chunk)))
            terminalInputQueue.append(packet)
        }
        flushTerminalInput()
    }

    private func terminalWrite(_ packet: Data) {
        guard terminalWriteAt == nil, let peripheral = connectedPeripheral,
              peripheral.state == .connected, let characteristic = terminalCharacteristic else { return }
        terminalWriteAt = Date()
        peripheral.writeValue(packet, for: characteristic, type: .withResponse)
    }

    private func flushTerminalInput() {
        guard terminalWanted && terminalActive && terminalWriteAt == nil,
              !terminalInputQueue.isEmpty else { return }
        terminalWrite(terminalInputQueue.removeFirst())
    }

    private func readTerminal() {
        guard terminalReadAt == nil, let peripheral = connectedPeripheral,
              peripheral.state == .connected, let characteristic = terminalCharacteristic else { return }
        terminalReadAt = Date()
        peripheral.readValue(for: characteristic)
    }

    private func pollTerminal() {
        guard terminalWanted else { return }
        if [terminalReadAt, terminalWriteAt].compactMap({ $0 }).contains(where: { Date().timeIntervalSince($0) > 6 }) {
            stopTerminal()
            terminalStatus = "応答タイムアウト。時計側の20秒リースで停止します"
            return
        }
        if terminalStarting && terminalWriteAt != nil { return }
        readTerminal()
    }

    private func terminalReadResult(_ characteristic: CBCharacteristic, error: Error?) {
        guard characteristic === terminalCharacteristic else { return }
        terminalReadAt = nil
        if let error {
            stopTerminal()
            terminalStatus = "読み取り失敗: \(describe(error))"
            return
        }
        guard let value = characteristic.value, let state = value.first else { return }
        if state == 1 && terminalWanted {
            terminalActive = true
            terminalStarting = false
            terminalStatus = "接続中 · ceres"
            if value.count > 1 {
                terminalBytes.append(Data(value.dropFirst()))
                if terminalBytes.count > 65536 { terminalBytes = Data(terminalBytes.suffix(65536)) }
                terminalOutput = String(decoding: terminalBytes, as: UTF8.self)
                    .replacingOccurrences(of: "\u{001B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
            }
            return
        }
        // A read issued while the open write is pending may still report idle.
        if terminalStarting && terminalWriteAt != nil && state == 0 { return }
        terminalActive = false
        terminalStarting = false
        terminalWanted = false
        terminalTimer?.invalidate()
        terminalTimer = nil
        terminalInputQueue.removeAll()
        switch state {
        case 0: terminalStatus = "停止中"
        case 1: terminalStatus = "停止待ち（再接続してください）"
        case 2: terminalStatus = "時計側でターミナルを許可してください"
        default: terminalStatus = "時計側でシェルを起動できませんでした"
        }
    }

    private func terminalWriteResult(_ characteristic: CBCharacteristic, error: Error?) {
        guard characteristic === terminalCharacteristic else { return }
        terminalWriteAt = nil
        if terminalClosePending {
            terminalClosePending = false
            terminalWrite(Data([0]))
            return
        }
        if let error {
            stopTerminal()
            terminalStatus = "書き込み失敗: \(describe(error))"
            return
        }
        readTerminal()
        flushTerminalInput()
    }

    private func resetTerminal() {
        terminalWanted = false
        terminalActive = false
        terminalStarting = false
        terminalTimer?.invalidate()
        terminalTimer = nil
        terminalCharacteristic = nil
        terminalReadAt = nil
        terminalWriteAt = nil
        terminalClosePending = false
        terminalInputQueue.removeAll()
        terminalAvailable = false
        terminalStatus = "時計側ターミナル未検出"
    }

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
    private var didSyncThisConnection = false

    private let netBridgeServiceUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290001")
    private let watchNotifyUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290002")
    private let watchWriteUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290003")
    private let watchWideWriteUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290004")
    private let watchControlUUID = CBUUID(string: "6DAF51E0-BE17-4A9F-A02D-117718290005")
    private var watchControlCharacteristic: CBCharacteristic?
    private var leaseTimer: Timer?
    private var controlInFlight = false
    private var pendingControl: UInt8?
    private var watchNotifyCharacteristic: CBCharacteristic?
    private var watchWriteCharacteristic: CBCharacteristic?
    private var netBridgeDecoder = BridgeFrameDecoder()
    private let netBridgeProxy = NetBridgeProxy()
    private struct QueuedBridgeWrite { let data: Data; let done: (() -> Void)? }
    private var writeQueue: [QueuedBridgeWrite] = []
    private var writeCompletion: (() -> Void)?
    private var writeQueueBytes = 0
    private var writeInFlight = false

    /// Auto-start is separately opt-in; the watch uses a 35-second safety lease.
    func setAutoStartNetBridge(_ enabled: Bool) {
        autoStartNetBridge = enabled
        UserDefaults.standard.set(enabled, forKey: Defaults.autoNetBridge)
        if enabled && autoTunnelAvailable && watchNotifyCharacteristic?.isNotifying == true {
            setNetBridgeEnabled(true)
        } else if !enabled {
            setNetBridgeEnabled(false)
        }
    }

    private func sendAutoCommand(_ value: UInt8) {
        guard let peripheral = connectedPeripheral, peripheral.state == .connected,
              let characteristic = watchControlCharacteristic else { return }
        if controlInFlight {
            pendingControl = value
            return
        }
        controlInFlight = true
        peripheral.writeValue(Data([value]), for: characteristic, type: .withResponse)
    }

    private func startLease() {
        guard autoTunnelAvailable else { return }
        leaseTimer?.invalidate()
        autoTunnelStatus = "時計に起動を要求中"
        sendAutoCommand(1)
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, self.netBridgeEnabled else { return }
            self.sendAutoCommand(1)
        }
        leaseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resetAutoControl() {
        resetTerminal()
        leaseTimer?.invalidate()
        leaseTimer = nil
        pendingControl = nil
        controlInFlight = false
        watchControlCharacteristic = nil
        writeInFlight = false
        writeCompletion = nil
        autoTunnelAvailable = false
        autoTunnelStatus = "自動制御未検出"
    }

    func setNetBridgeEnabled(_ enabled: Bool) {
        if !enabled {
            autoStartNetBridge = false
            UserDefaults.standard.set(false, forKey: Defaults.autoNetBridge)
            stopNetBridge("NetBridgeを停止しました")
            return
        }
        guard !netBridgeEnabled else { return }
        guard isConnected, netBridgeAvailable,
              watchNotifyCharacteristic?.isNotifying == true,
              watchWriteCharacteristic != nil else {
            netBridgeStatus = "時計側GATTサービスの通知準備が必要"
            return
        }
        netBridgeEnabled = true
        netBridgeStatus = "Wi-Fiで外部TCP接続を中継中（実験）"
        bridgeUploadedBytes = 0
        bridgeDownloadedBytes = 0
        netBridgeDecoder.reset()
        netBridgeProxy.onSend = { [weak self] frame, completion in
            self?.sendBridgeFrame(frame, completion: completion)
        }
        netBridgeProxy.onStatus = { [weak self] message in
            self?.netBridgeStatus = message
            self?.log("NetBridge: \(message)")
        }
        netBridgeProxy.onTraffic = { [weak self] uploaded, downloaded in
            self?.bridgeUploadedBytes += uploaded
            self?.bridgeDownloadedBytes += downloaded
        }
        let chunk = connectedPeripheral.flatMap { peripheral in watchWriteCharacteristic.map { bridgeChunkSize(peripheral, characteristic: $0) } } ?? 20
        netBridgeProxy.start(maxPayload: min(512, chunk * (chunk >= 100 ? 2 : 8) - 5))
        startLease()
        if let peripheral = connectedPeripheral, let characteristic = watchWriteCharacteristic {
            log("NetBridge有効化（Wi-Fiのみ・TCP 80/443）/ BLE書き込み最大 \(bridgeChunkSize(peripheral, characteristic: characteristic)) bytes")
        }
    }

    private func stopNetBridge(_ reason: String, sendControl: Bool = true) {
        leaseTimer?.invalidate()
        leaseTimer = nil
        if netBridgeEnabled {
            if sendControl && autoTunnelAvailable {
                autoTunnelStatus = "停止を要求中"
                sendAutoCommand(0)
            }
            netBridgeProxy.stop()
        }
        netBridgeEnabled = false
        netBridgeStatus = reason
        netBridgeDecoder.reset()
        writeQueue.removeAll()
        writeQueueBytes = 0
        writeCompletion = nil
        if connectedPeripheral?.state != .connected { writeInFlight = false }
    }

    private func bridgeChunkSize(_ peripheral: CBPeripheral, characteristic: CBCharacteristic) -> Int {
        // The optional wide UUID is advertised only by compatible native daemons.
        // Bound by the smaller no-response length to avoid ATT long/prepared writes.
        let cap = characteristic.uuid == watchWideWriteUUID ? 244 : 20
        return max(1, min(cap, min(peripheral.maximumWriteValueLength(for: .withResponse),
                                   peripheral.maximumWriteValueLength(for: .withoutResponse))))
    }

    private func sendBridgeFrame(_ frame: BridgeFrame, completion: (() -> Void)? = nil) {
        guard netBridgeEnabled, let data = frame.encode(),
              let characteristic = watchWriteCharacteristic,
              let peripheral = connectedPeripheral else { return }
        let chunkSize = bridgeChunkSize(peripheral, characteristic: characteristic)
        guard writeQueueBytes + data.count <= 32768 else {
            stopNetBridge("書き込みキューが上限に達しました。再起動してください")
            return
        }
        for start in stride(from: 0, to: data.count, by: chunkSize) {
            let end = min(data.count, start + chunkSize)
            writeQueue.append(QueuedBridgeWrite(data: Data(data[start..<end]), done: end == data.count ? completion : nil))
            writeQueueBytes += end - start
        }
        if characteristic.properties.contains(.write) { flushBridgeWrites() }
    }

    private func flushBridgeWrites() {
        guard netBridgeEnabled, !writeInFlight,
              !writeQueue.isEmpty, let peripheral = connectedPeripheral,
              let characteristic = watchWriteCharacteristic else { return }
        let chunk = writeQueue.removeFirst()
        writeQueueBytes -= chunk.data.count
        writeInFlight = true
        writeCompletion = chunk.done
        peripheral.writeValue(chunk.data, for: characteristic, type: .withResponse)
    }

    /// Forget app-side CoreBluetooth cache only. This does not erase the watch bond.
    func forgetSavedWatch() {
        guard !isConnected && !isConnecting else {
            log("接続中は記憶した時計を消せません。先に切断してください")
            return
        }
        UserDefaults.standard.removeObject(forKey: Defaults.watchID)
        UserDefaults.standard.removeObject(forKey: Defaults.watchName)
        savedWatchName = nil
        userDisconnected = true
        reconnectTask?.cancel()
        reconnectTask = nil
        log("アプリ内の時計情報を削除。iOSのペアリングは保持します")
        startScan()
    }

    private enum Defaults {
        static let watchID = "asteroidlink.savedWatchID"
        static let watchName = "asteroidlink.savedWatchName"
        static let reconnect = "asteroidlink.autoReconnect"
        static let time = "asteroidlink.autoTimeSync"
        static let autoNetBridge = "asteroidlink.autoNetBridge"
        static let notificationSharing = "asteroidlink.requestNotificationSharing"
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

    /// This only controls the ANCS request on future connections, not the iOS permission itself.
    func setRequestNotificationSharing(_ enabled: Bool) {
        requestNotificationSharing = enabled
        UserDefaults.standard.set(enabled, forKey: Defaults.notificationSharing)
        log(enabled ? "次回接続時にANCS通知共有を要求" : "次回接続時のANCS要求を停止")
    }

    func centralManager(_ central: CBCentralManager,
                        didUpdateANCSAuthorizationFor peripheral: CBPeripheral) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        notificationSharingAuthorized = peripheral.ancsAuthorized
        log(peripheral.ancsAuthorized ? "ANCS通知共有が許可されました" : "ANCS通知共有が許可されていません")
    }

    func reconnectSavedWatch() {
        guard central.state == .poweredOn else {
            log("BluetoothをONにしてな")
            return
        }
        guard !isConnected && !isConnecting else { return }
        userDisconnected = false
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
        stopNetBridge("サービスの再検出待ち")
        resetAutoControl()
        connectedPeripheral = peripheral
        connectedName = watches.first(where: { $0.id == peripheral.identifier })?.name
            ?? peripheral.name ?? savedWatchName
        batteryLevel = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        canSyncTime = false
        netBridgeAvailable = false
        watchNotifyCharacteristic = nil
        watchWriteCharacteristic = nil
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
            central.connect(peripheral, options: requestNotificationSharing ? [CBConnectPeripheralOptionRequiresANCS: true] : nil)
        }
    }

    private func retryConnection(reason: String) {
        stableConnectionTask?.cancel()
        stableConnectionTask = nil
        timeWriteTimeoutTask?.cancel()
        timeWriteTimeoutTask = nil
        stopNetBridge("Bluetooth切断によりNetBridge停止", sendControl: false)
        resetAutoControl()
        netBridgeAvailable = false
        watchNotifyCharacteristic = nil
        watchWriteCharacteristic = nil
        isSyncingTime = false
        connectedSince = nil
        isConnected = false
        notificationSharingAuthorized = nil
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
        requestNotificationSharing = (defaults.object(forKey: Defaults.notificationSharing) as? Bool) ?? true
        autoStartNetBridge = defaults.bool(forKey: Defaults.autoNetBridge)
        savedWatchName = defaults.string(forKey: Defaults.watchName)
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "org.teamwearfreedom.asteroidlink.central"]
        )
        log("AsteroidLink v1.0.0 RC2 起動")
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
            connectionState = "Bluetooth OFF"
            log("iPhoneのBluetoothをONにしてください")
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
        guard !isConnected && !isConnecting else { return }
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
        guard !isConnected && !isConnecting else { return }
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
        notificationSharingAuthorized = peripheral.ancsAuthorized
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
        log(peripheral.ancsAuthorized ? "ANCS通知共有: 許可済み" : "ANCS通知共有: 未許可または確認待ち")
        peripheral.delegate = self
        peripheral.discoverServices([batteryServiceUUID, timeServiceUUID, netBridgeServiceUUID])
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
        notificationSharingAuthorized = nil
        isConnecting = false
        stopNetBridge("接続を終了しました")
        resetAutoControl()
        netBridgeAvailable = false
        watchNotifyCharacteristic = nil
        watchWriteCharacteristic = nil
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
            } else if service.uuid == netBridgeServiceUUID {
                peripheral.discoverCharacteristics(nil, for: service)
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
            if service.uuid == netBridgeServiceUUID {
                if characteristic.uuid == terminalUUID && characteristic.properties.contains(.read) && characteristic.properties.contains(.write) {
                    terminalCharacteristic = characteristic
                    terminalAvailable = true
                    readTerminal()
                }
                if characteristic.uuid == watchControlUUID && characteristic.properties.contains(.write) && characteristic.properties.contains(.read) {
                    watchControlCharacteristic = characteristic
                    autoTunnelAvailable = true
                    autoTunnelStatus = "時計側自動制御を検出"
                    peripheral.readValue(for: characteristic)
                }
                if characteristic.uuid == watchNotifyUUID &&
                   characteristic.properties.contains(.notify) {
                    watchNotifyCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                }
                if characteristic.properties.contains(.write) &&
                   (characteristic.uuid == watchWideWriteUUID ||
                    (characteristic.uuid == watchWriteUUID && watchWriteCharacteristic?.uuid != watchWideWriteUUID)) {
                    watchWriteCharacteristic = characteristic
                }
                netBridgeAvailable = watchNotifyCharacteristic != nil &&
                                     watchWriteCharacteristic != nil
                if netBridgeAvailable {
                    netBridgeStatus = "W100のNetBridgeサービスを検出。通知準備中"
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
        if characteristic.uuid == terminalUUID { terminalReadResult(characteristic, error: error); return }
        if characteristic.uuid == watchControlUUID {
            guard characteristic === watchControlCharacteristic else { return }
            if let error {
                autoTunnelStatus = "制御状態取得失敗: \(describe(error))"
                return
            }
            guard let value = characteristic.value?.first else { return }
            switch value {
            case 0: autoTunnelStatus = "TUN停止中"
            case 1: autoTunnelStatus = "TUN起動中"
            case 2: autoTunnelStatus = "TUN起動済み（試験ルートのみ）"
            case 3: autoTunnelStatus = "時計側TUN起動失敗"
            case 4: autoTunnelStatus = "TUN停止処理中"
            default: autoTunnelStatus = "不明な制御状態"
            }
            return
        }
        if let error {
            status = "読み取り失敗: \(error.localizedDescription)"
            return
        }
        if characteristic.uuid == watchNotifyUUID {
            if netBridgeEnabled, let chunk = characteristic.value {
                for frame in netBridgeDecoder.feed(chunk) {
                    netBridgeProxy.receive(frame)
                }
            }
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
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        if characteristic.uuid == terminalUUID { terminalWriteResult(characteristic, error: error); return }
        if characteristic.uuid == watchControlUUID {
            guard characteristic === watchControlCharacteristic else { return }
            controlInFlight = false
            let next = pendingControl
            pendingControl = nil
            if let error {
                autoTunnelStatus = "時計側制御失敗: \(describe(error))"
                if netBridgeEnabled { stopNetBridge("自動TUN制御失敗", sendControl: false) }
                return
            }
            if let next { sendAutoCommand(next) }
            else {
                peripheral.readValue(for: characteristic)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak peripheral, weak characteristic] in
                    guard let self, let peripheral, let characteristic,
                          characteristic === self.watchControlCharacteristic,
                          peripheral.state == .connected else { return }
                    peripheral.readValue(for: characteristic)
                }
            }
            return
        }
        if characteristic.uuid == watchWriteUUID || characteristic.uuid == watchWideWriteUUID {
            guard characteristic === watchWriteCharacteristic, writeInFlight else { return }
            writeInFlight = false
            let completion = writeCompletion
            writeCompletion = nil
            if let error {
                stopNetBridge("BLE書き込み失敗: \(describe(error))")
            } else {
                completion?()
                flushBridgeWrites()
            }
            return
        }
        guard characteristic.uuid == timeSetUUID else { return }
        timeWriteTimeoutTask?.cancel()
        timeWriteTimeoutTask = nil
        isSyncingTime = false
        log(error == nil ? "\(timeSyncOrigin)時刻同期の書き込み成功" : "\(timeSyncOrigin)時刻同期失敗: \(describe(error))")
    }
    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier,
              characteristic.uuid == watchNotifyUUID else { return }
        if let error {
            netBridgeAvailable = false
            netBridgeStatus = "通知購読失敗: \(describe(error))"
            stopNetBridge(netBridgeStatus)
            return
        }
        if characteristic.isNotifying {
            netBridgeStatus = "GATT通信準備完了。NetBridgeを開始できます"
            if autoStartNetBridge && autoTunnelAvailable { setNetBridgeEnabled(true) }
        } else if netBridgeEnabled {
            stopNetBridge("GATT通知が解除されました")
        }
    }

}
