import CoreLocation

// Stand-in for the app's ParkPicture.Anchor so ParkMaps.swift builds on its own for the map check.
enum ParkPicture {
    struct Anchor { let id: String; let name: String; let x: Double; let y: Double; let lat: Double; let lon: Double }
}


// Stand-in for the app's HeatSpot (it lives in ParkMapView.swift), same fields and spread.
struct HeatSpot {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let minutes: Double
    var radius: CLLocationDistance { 30 + min(minutes, 120) }
}
