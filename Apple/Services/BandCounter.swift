#if os(iOS)
import CoreBluetooth
import Foundation
import Observation

/// Counts the guest MagicBands near the phone from their own Bluetooth broadcasts, the way Magic Maker's
/// pager counts them: every guest band sends Disney manufacturer data (company 0x0183, bytes 83 01) whose
/// first record is C0 (telemetry) or 0F 11 (rolling device ID), nonstop, from a rotating private address.
/// One band is one sender address; the count is the distinct senders heard in the last minute.
///
/// Only the count leaves this class. Senders are held in memory for one window and then dropped.
///
/// iOS hands an app manufacturer-data-only broadcasts only from a scan with no service filter, and only
/// while the app is on screen, so the count runs while ParkWait is open and stops when it goes to the
/// background.
@MainActor
@Observable
final class BandCounter: NSObject, CBCentralManagerDelegate {
    /// Seconds of listening that one count covers.
    static let window: TimeInterval = 60

    /// The newest finished count: distinct bands heard over the last full window.
    private(set) var count: Int?
    /// When that count finished.
    private(set) var countedAt: Date?
    /// Bands heard so far in the window running now (live, for the screen).
    private(set) var live: Int = 0
    private(set) var state: CBManagerState = .unknown
    private(set) var scanning = false
    /// Called with each finished count.
    var onCount: ((Int) -> Void)?
    /// Called for every other Disney broadcast heard (park beacons, pings, cues): the sender id this phone
    /// gives it, the bytes after 83 01, and the signal strength.
    var onBeacon: ((UUID, Data, Int) -> Void)?

    private var central: CBCentralManager?
    private var wanted = false
    private var seen: [UUID: Date] = [:]
    private var windowStart: Date?
    private var timer: Timer?

    /// True when the phone has asked about Bluetooth before (so starting won't show the system prompt).
    var authorization: CBManagerAuthorization { CBManager.authorization }

    func start() {
        wanted = true
        if central == nil {
            // Created on demand: the first start is what asks for Bluetooth.
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else {
            beginIfReady()
        }
    }

    func stop() {
        wanted = false
        central?.stopScan()
        scanning = false
        timer?.invalidate()
        timer = nil
        // A partial window isn't a count: drop it.
        seen.removeAll()
        windowStart = nil
        live = 0
    }

    private func beginIfReady() {
        guard wanted, let central, central.state == .poweredOn, !scanning else { return }
        // No service filter (the bands advertise none) and duplicates on, so every band keeps being
        // heard for as long as it is near, not once per scan.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanning = true
        seen.removeAll()
        live = 0
        windowStart = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard scanning, let start = windowStart else { return }
        let now = Date()
        guard now.timeIntervalSince(start) >= Self.window else { return }
        let n = seen.count
        count = n
        countedAt = now
        seen.removeAll()
        live = 0
        windowStart = now
        onCount?(n)
    }

    /// True for a guest MagicBand's own broadcast: 83 01 then a C0 record, or 83 01 0F 11.
    nonisolated static func isBand(_ m: Data) -> Bool {
        let b = [UInt8](m.prefix(4))
        guard b.count >= 3, m.count <= 31, b[0] == 0x83, b[1] == 0x01 else { return false }
        if b[2] == 0xC0 { return true }
        return b[2] == 0x0F && b.count >= 4 && b[3] == 0x11
    }

    /// True for any other Disney broadcast (company 0x0183) that isn't a guest band: park beacons, pings, cues.
    nonisolated static func isOtherDisney(_ m: Data) -> Bool {
        let b = [UInt8](m.prefix(3))
        guard b.count >= 3, m.count <= 31, b[0] == 0x83, b[1] == 0x01 else { return false }
        return !isBand(m)
    }

    // MARK: - CBCentralManagerDelegate (main queue)

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        MainActor.assumeIsolated {
            self.state = s
            if s == .poweredOn {
                self.beginIfReady()
            } else {
                self.scanning = false
                self.timer?.invalidate()
                self.timer = nil
                self.seen.removeAll()
                self.windowStart = nil
                self.live = 0
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let m = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else { return }
        let id = peripheral.identifier
        if Self.isBand(m) {
            MainActor.assumeIsolated {
                guard self.scanning else { return }
                if self.seen.updateValue(Date(), forKey: id) == nil { self.live = self.seen.count }
            }
        } else if Self.isOtherDisney(m) {
            let body = m.dropFirst(2)
            let rssi = RSSI.intValue
            MainActor.assumeIsolated {
                guard self.scanning, rssi < 0, rssi > -127 else { return }
                self.onBeacon?(id, Data(body), rssi)
            }
        }
    }
}
#endif
