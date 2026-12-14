#if os(iOS)
import CoreLocation
import CoreMotion
import Foundation
import Observation

/// Where the phone is, while ParkWait is open, for walking distances.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private(set) var point: GeoPoint?
    private(set) var status: CLAuthorizationStatus = .notDetermined
    var onUpdate: ((GeoPoint) -> Void)?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 15
        status = manager.authorizationStatus
    }

    func begin() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    func end() { manager.stopUpdatingLocation() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 200 else { return }
        let p = GeoPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        Task { @MainActor in
            self.point = p
            self.onUpdate?(p)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            self.status = s
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.manager.startUpdatingLocation() }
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
