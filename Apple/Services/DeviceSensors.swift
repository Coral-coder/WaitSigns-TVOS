#if os(iOS)
import CoreLocation
import CoreMotion
import Foundation
import Observation

/// Where the phone is: GPS while ParkWait is open (walking distances, which park you're in), and a fence
/// around each park that iOS watches with ParkWait closed (needs Always location), for in-park alerts.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private(set) var point: GeoPoint?
    private(set) var pointAt: Date?
    /// The newest GPS fix on its own (never a beacon fix), with how sure it is in metres.
    private(set) var gps: GeoPoint?
    private(set) var gpsAt: Date?
    private(set) var gpsAccuracy: Double?
    /// When `point` last came from park beacons instead of GPS.
    private(set) var beaconAt: Date?
    private(set) var status: CLAuthorizationStatus = .notDetermined
    /// Parks whose fence iOS last said the phone is inside, kept across launches.
    private(set) var fenced: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "location.fenced") ?? [])
    var onUpdate: ((GeoPoint) -> Void)?
    var onFence: (() -> Void)?
    /// Ask for Always once When In Use is granted, so the fences work with ParkWait closed.
    var wantsAlways = false
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 15
        status = manager.authorizationStatus
    }

    var fencesWork: Bool {
        status == .authorizedAlways && CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    }

    func begin() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
        askAlwaysIfWanted()
    }

    func requestAlways() {
        UserDefaults.standard.set(true, forKey: "location.askedAlways")
        manager.requestAlwaysAuthorization()
    }

    private func askAlwaysIfWanted() {
        if wantsAlways, manager.authorizationStatus == .authorizedWhenInUse,
           !UserDefaults.standard.bool(forKey: "location.askedAlways") {
            requestAlways()
        }
    }

    /// Watches a circle around each park (iOS allows 20). Parks no longer listed stop being watched.
    func fence(_ parks: [String: (center: GeoPoint, radius: Double)]) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let want = Dictionary(uniqueKeysWithValues: parks.sorted { $0.key < $1.key }.prefix(20).map { ("park:\($0.key)", $0.value) })
        for r in manager.monitoredRegions where r.identifier.hasPrefix("park:") && want[r.identifier] == nil {
            manager.stopMonitoring(for: r)
            fenced.remove(String(r.identifier.dropFirst(5)))
        }
        for (key, f) in want {
            let radius = min(f.radius, manager.maximumRegionMonitoringDistance)
            let center = CLLocationCoordinate2D(latitude: f.center.latitude, longitude: f.center.longitude)
            let old = manager.monitoredRegions.first { $0.identifier == key } as? CLCircularRegion
            if let old, abs(old.radius - radius) < 1, abs(old.center.latitude - center.latitude) < 1e-5,
               abs(old.center.longitude - center.longitude) < 1e-5 {
                continue
            }
            let region = CLCircularRegion(center: center, radius: radius, identifier: key)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
            manager.requestState(for: region)
        }
        UserDefaults.standard.set(Array(fenced), forKey: "location.fenced")
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard region.identifier.hasPrefix("park:"), state != .unknown else { return }
        let id = String(region.identifier.dropFirst(5))
        Task { @MainActor in
            if state == .inside { self.fenced.insert(id) } else { self.fenced.remove(id) }
            UserDefaults.standard.set(Array(self.fenced), forKey: "location.fenced")
            self.onFence?()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {}

    func end() { manager.stopUpdatingLocation() }

    /// GPS keeps running with Park Pulse in the background while this is on (only while you're in a park),
    /// so rides you ride are marked and the next one suggested. Needs the location background mode.
    private(set) var inBackground = false

    func keepInBackground(_ on: Bool) {
        let allowed = status == .authorizedAlways || status == .authorizedWhenInUse
        let want = on && allowed
        guard want != inBackground else { return }
        inBackground = want
        manager.allowsBackgroundLocationUpdates = want
        manager.pausesLocationUpdatesAutomatically = !want
        if want { manager.startUpdatingLocation() }
    }

    /// GPS this loose (metres) gives way to park beacons.
    static let looseGPS = 20.0

    /// True when the newest GPS fix is sure enough to tie beacon sightings to (15 m, under 10 seconds old).
    var gpsGoodForBeacons: Bool {
        guard let a = gpsAccuracy, let t = gpsAt else { return false }
        return a <= 15 && Date().timeIntervalSince(t) < 10
    }

    /// A position worked out from the park beacons heard just now. Used only while GPS is loose or stale.
    func beaconFix(_ p: GeoPoint) {
        if let a = gpsAccuracy, let t = gpsAt, a <= Self.looseGPS, Date().timeIntervalSince(t) < 30 { return }
        beaconAt = Date()
        point = p
        pointAt = Date()
        onUpdate?(p)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 200 else { return }
        let p = GeoPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        let acc = l.horizontalAccuracy
        let at = l.timestamp
        Task { @MainActor in
            self.gps = p
            self.gpsAt = at
            self.gpsAccuracy = acc
            // A beacon fix from the last 15 seconds beats a loose GPS fix.
            if let b = self.beaconAt, Date().timeIntervalSince(b) < 15, acc > Self.looseGPS { return }
            self.point = p
            self.pointAt = Date()
            self.onUpdate?(p)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            self.status = s
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.manager.startUpdatingLocation() }
            else if self.inBackground {
                self.inBackground = false
                self.manager.allowsBackgroundLocationUpdates = false
            }
            self.askAlwaysIfWanted()
        }
    }
}

/// Today's steps and walking distance from the phone's motion chip.
@MainActor
@Observable
final class StepCounter {
    private(set) var steps: Int?
    private(set) var meters: Double?
    private(set) var problem: String?
    private let pedometer = CMPedometer()
    private var running = false

    var available: Bool { CMPedometer.isStepCountingAvailable() }

    func begin() {
        guard available else { problem = "This device doesn't count steps"; return }
        guard !running else { return }
        running = true
        let start = Calendar.current.startOfDay(for: Date())
        pedometer.startUpdates(from: start) { [weak self] data, error in
            let s = data?.numberOfSteps.intValue
            let m = data?.distance?.doubleValue
            let e = error?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                if let e { self.problem = e; return }
                self.steps = s
                self.meters = m
                self.problem = nil
            }
        }
    }

    func end() {
        pedometer.stopUpdates()
        running = false
    }
}
#endif
