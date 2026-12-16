// Stand-in for the app's ParkPicture.Anchor so ParkMaps.swift builds on its own for the map check.
enum ParkPicture {
    struct Anchor { let id: String; let name: String; let x: Double; let y: Double; let lat: Double; let lon: Double }
}
