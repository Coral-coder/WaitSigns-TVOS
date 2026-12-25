import CoreBluetooth
import Foundation
import Observation

/// Bluetooth link to the ESP32 transmitter, the same way Magic Maker's iPhone app links it
/// (ios/MagicMaker/BLE/AndroidRelayGattClient.swift): the relay service A7830001, and a write of
/// "<hex>|<ms>" to the TX characteristic A7830002 puts that packet on air for that many
/// milliseconds (firmware relay_proto.h: ms clamped to 60...12000; the newest write wins).
@MainActor
@Observable
final class TransmitterLink: NSObject {
    enum State: Equatable {
        case off
        case unauthorized
        case idle
        case searching
        case connecting(String)
        case ready(String)
        case failed(String)

        var label: String {
            switch self {
            case .off: return "Bluetooth is off"
            case .unauthorized: return "Bluetooth not allowed for Park Pulse"
            case .idle: return "Not linked"
            case .searching: return "Looking for the transmitter…"
            case .connecting(let n): return "Linking to \(n)…"
            case .ready(let n): return "Linked to \(n)"
            case .failed(let why): return why
            }
        }

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    nonisolated static let serviceUUID = CBUUID(string: "A7830001-0000-1000-8000-00805F9B34FB")
    nonisolated static let transmitUUID = CBUUID(string: "A7830002-0000-1000-8000-00805F9B34FB")
    /// Names the ESP32 firmware advertises ("MM_ESP"; older builds "MagicMaker-ESP32").
    nonisolated static let esp32Names = ["MM_ESP", "MagicMaker-ESP32"]
    /// Service-data tag the Android relay uses on the same service; never linked here.
    nonisolated static let androidTag = "MM_AND"

    private(set) var state: State = .idle
    private(set) var lastSent: String?
    private(set) var sentCount = 0

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var txCharacteristic: CBCharacteristic?
    private var wantLink = false
    private var searchTimeout: Task<Void, Never>?
    private static let savedIdKey = "transmitter.peripheral"

    var savedPeripheralId: UUID? {
        UserDefaults.standard.string(forKey: Self.savedIdKey).flatMap(UUID.init(uuidString:))
    }

    /// Starts Bluetooth and links to the transmitter (the remembered one first).
    func connect() {
        wantLink = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        beginLink()
    }

    func disconnect(forget: Bool = false) {
        wantLink = false
        searchTimeout?.cancel()
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        txCharacteristic = nil
        if forget { UserDefaults.standard.removeObject(forKey: Self.savedIdKey) }
        state = .idle
    }

    /// Puts one packet on air. Returns false when the link isn't ready.
    @discardableResult
    func send(hex: String, durationMs: Int) -> Bool {
        guard let peripheral, let tx = txCharacteristic, peripheral.state == .connected else { return false }
        let canonical = Self.canonicalHex(hex)
        guard canonical.count >= 6 else { return false }
        let ms = min(max(durationMs, 60), 12_000)
        guard let data = "\(canonical)|\(ms)".data(using: .utf8) else { return false }
        let props = tx.properties
        let type: CBCharacteristicWriteType
        if props.contains(.writeWithoutResponse),
           data.count <= peripheral.maximumWriteValueLength(for: .withoutResponse) {
            type = .withoutResponse
        } else if props.contains(.write) {
            type = .withResponse
        } else {
            type = .withoutResponse
        }
        peripheral.writeValue(data, for: tx, type: type)
        lastSent = canonical
        sentCount += 1
        return true
    }

    /// Magic Maker's HexUtils.canonicalHex: upper-case hex digits, with the 8301 company prefix.
    nonisolated static func canonicalHex(_ hex: String) -> String {
        let clean = hex.uppercased().filter { "0123456789ABCDEF".contains($0) }
        if clean.isEmpty || clean.hasPrefix("8301") { return clean }
        return "8301" + clean
    }

    private func beginLink() {
        guard wantLink, let central else { return }
        switch central.state {
        case .poweredOn: break
        case .poweredOff: state = .off; return
        case .unauthorized: state = .unauthorized; return
        default: return
        }
        if let p = peripheral, p.state == .connected, txCharacteristic != nil { return }
        if let id = savedPeripheralId,
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            attach(known)
            return
        }
        state = .searching
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        searchTimeout?.cancel()
        searchTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if case .searching = self.state {
                self.central?.stopScan()
                self.state = .failed("No transmitter found. Make sure it's powered and not linked to a phone.")
            }
        }
    }

    private func attach(_ p: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        searchTimeout?.cancel()
        peripheral = p
        p.delegate = self
        state = .connecting(p.name ?? "MM_ESP")
        central.connect(p, options: nil)
    }

    private func scheduleRetry() {
        guard wantLink else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self?.beginLink()
        }
    }

    nonisolated static func isTransmitter(name: String?, advertisement: [String: Any]) -> Bool {
        if let data = (advertisement[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[serviceUUID] {
            let tag = String(decoding: data, as: UTF8.self)
            if tag.hasPrefix(androidTag) { return false }
            if tag.hasPrefix("MM_ESP") { return true }
        }
        let advName = advertisement[CBAdvertisementDataLocalNameKey] as? String
        for n in [advName, name].compactMap({ $0 }) where esp32Names.contains(where: { n.hasPrefix($0) }) {
            return true
        }
        return false
    }
}

extension TransmitterLink: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn: beginLink()
            case .poweredOff: state = .off; txCharacteristic = nil
            case .unauthorized: state = .unauthorized
            case .unsupported: state = .failed("This Apple TV has no Bluetooth LE")
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let match = Self.isTransmitter(name: peripheral.name, advertisement: advertisementData)
        MainActor.assumeIsolated {
            guard match, case .searching = state else { return }
            attach(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.savedIdKey)
            peripheral.discoverServices([Self.serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            state = .failed("Couldn't link: \(error?.localizedDescription ?? "unknown error")")
            self.peripheral = nil
            scheduleRetry()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            txCharacteristic = nil
            if wantLink {
                state = .connecting(peripheral.name ?? "MM_ESP")
                central.connect(peripheral, options: nil)
            } else {
                state = .idle
            }
        }
    }
}

extension TransmitterLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
                state = .failed("That device has no transmitter service")
                central?.cancelPeripheralConnection(peripheral)
                UserDefaults.standard.removeObject(forKey: Self.savedIdKey)
                return
            }
            peripheral.discoverCharacteristics([Self.transmitUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard let tx = service.characteristics?.first(where: { $0.uuid == Self.transmitUUID }) else {
                state = .failed("Transmitter has no TX characteristic")
                return
            }
            txCharacteristic = tx
            state = .ready(peripheral.name ?? "MM_ESP")
        }
    }
}
