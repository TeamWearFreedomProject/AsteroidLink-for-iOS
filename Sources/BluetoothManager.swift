import Foundation
import Combine
import CoreBluetooth

struct DiscoveredWatch: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
}

/// CoreBluetooth central for AsteroidOS's documented BLE GATT profiles.
/// In this first version, it runs only while the app is open.
final class BluetoothManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var watches: [DiscoveredWatch] = []
    @Published private(set) var bluetoothState = "Bluetoothを初期化中…"
    @Published private(set) var status = "時計を探す準備中"
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var connectedName: String?
    @Published private(set) var batteryLevel: Int?
    @Published private(set) var canSyncTime = false

    private var central: CBCentralManager!
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var batteryCharacteristic: CBCharacteristic?
    private var timeCharacteristic: CBCharacteristic?

    private let asteroidAdvertisementUUID = CBUUID(string: "00000000-0000-0000-0000-00A57E401D05")
    private let batteryServiceUUID = CBUUID(string: "180F")
    private let batteryLevelUUID = CBUUID(string: "2A19")
    private let timeServiceUUID = CBUUID(string: "00005071-0000-0000-0000-00A57E401D05")
    private let timeSetUUID = CBUUID(string: "00005001-0000-0000-0000-00A57E401D05")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothState = "Bluetooth ON"
            startScan()
        case .poweredOff:
            bluetoothState = "BluetoothがOFF"
            isScanning = false
            status = "iPhoneのBluetoothをONにしてな"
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
    }

    func connect(to id: UUID) {
        guard let peripheral = discoveredPeripherals[id] else {
            status = "もう一度スキャンしてな"
            return
        }
        stopScan()
        batteryLevel = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        canSyncTime = false
        if let previous = connectedPeripheral, previous.state != .disconnected {
            central.cancelPeripheralConnection(previous)
        }
        connectedPeripheral = peripheral
        connectedName = peripheral.name ?? watches.first(where: { $0.id == id })?.name
        peripheral.delegate = self
        status = "接続中…"
        central.connect(peripheral, options: nil)
    }

    func disconnect() {
        if let peripheral = connectedPeripheral {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        isConnected = true
        status = "GATTサービスを検索中…"
        peripheral.delegate = self
        peripheral.discoverServices([batteryServiceUUID, timeServiceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        resetConnection()
        status = "接続失敗: \(error?.localizedDescription ?? "不明なエラー")"
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        resetConnection()
        status = error == nil ? "切断しました" : "切断: \(error!.localizedDescription)"
    }

    private func resetConnection() {
        isConnected = false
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
            }
        }
        status = "接続済み！"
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
        batteryLevel = Int(value)
        status = "バッテリー残量の取得に成功！"
    }

    func syncTime() {
        guard let peripheral = connectedPeripheral,
              let characteristic = timeCharacteristic, canSyncTime else {
            status = "時計のTime Serviceが利用できへん"
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        guard let year = parts.year, (1900...2155).contains(year),
              let month = parts.month, let day = parts.day,
              let hour = parts.hour, let minute = parts.minute, let second = parts.second else {
            status = "時刻データを生成できませんでした"
            return
        }
        // AsteroidOS protocol: year - 1900, zero-based month, day, hour, minute, second.
        let payload = Data([UInt8(year - 1900), UInt8(month - 1), UInt8(day),
                            UInt8(hour), UInt8(minute), UInt8(second)])
        let writeType: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(payload, for: characteristic, type: writeType)
        status = writeType == .withResponse ? "時刻同期の応答を待っています…" : "時刻同期データを送信しました"
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier,
              characteristic.uuid == timeSetUUID else { return }
        status = error == nil ? "時刻同期が完了！" : "時刻同期失敗: \(error!.localizedDescription)"
    }
}
