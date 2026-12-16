#if os(iOS)
import MapKit
import SwiftUI

/// Hidden screen (tap Settings five times): where the park beacons sit, from the home server's map, and what
/// the phone hears right now.
struct BeaconDebugView: View {
    @Environment(PlannerModel.self) private var model
    @State private var map: ServerBeacons?
    @State private var problem: String?
    @State private var loading = false
    @State private var showWide = false
    @State private var position: MapCameraPosition = .automatic

    private var parkId: String? { model.inParkForAlerts ?? model.currentBoard?.id }

    private var shown: [ServerBeacons.Beacon] {
        (map?.beacons ?? []).filter { showWide || $0.spreadM <= BeaconLog.usableSpread }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Park", value: parkId.map { model.parkNames[$0] ?? $0 } ?? "None")
                LabeledContent("Readings on the server", value: map.map { "\($0.stored)" } ?? "Not loaded")
                LabeledContent("Beacons placed", value: map.map { "\($0.beacons.count)" } ?? "Not loaded")
                LabeledContent("Sent from this phone", value: "\(model.beacons.sentReads)")
                LabeledContent("GPS good enough to map", value: model.location.gpsGoodForBeacons ? "Yes" : "No")
                if let a = model.location.gpsAccuracy { LabeledContent("GPS accuracy", value: "\(Int(a)) m") }
                if let f = model.beacons.fix {
                    LabeledContent("Beacon position", value: "\(f.beacons) beacons, \(Int(Date().timeIntervalSince(f.at))) s ago")
                }
                if !model.streamBeacons { Text("Sending is off in Settings.").foregroundStyle(Theme.rose) }
                if let p = model.beacons.problem ?? problem { Text(p).font(.footnote).foregroundStyle(Theme.rose) }
            }
            Section {
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(shown) { b in
                        let c = CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)
                        let good = b.spreadM <= BeaconLog.usableSpread
                        MapCircle(center: c, radius: max(b.spreadM, 3))
                            .foregroundStyle((good ? Theme.teal : Color.gray).opacity(0.25))
                            .stroke(good ? Theme.teal : Color.gray, lineWidth: 1)
                        Annotation(Self.label(b.id), coordinate: c, anchor: .center) {
                            Circle().fill(good ? Theme.teal : Color.gray).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(.white, lineWidth: 1))
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .frame(height: 340)
                .listRowInsets(EdgeInsets())
                Toggle("Show beacons that don't pin a place", isOn: $showWide)
            } footer: {
                Text("Each dot is where a beacon most likely sits; the ring is how far its readings spread.")
            }
            Section("Placed") {
                if shown.isEmpty {
                    Text(loading ? "Loading…" : "None yet").foregroundStyle(.secondary)
                }
                ForEach(shown.prefix(200)) { b in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.label(b.id)).font(.footnote.monospaced()).lineLimit(1)
                        Text("\(b.reads) readings · spread \(Int(b.spreadM)) m · best \(b.bestRssi) dBm")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Heard now") {
                let now = model.beacons.nearby.values.sorted { $0.rssi > $1.rssi }
                if now.isEmpty { Text("Nothing in the last minute").foregroundStyle(.secondary) }
                ForEach(now.prefix(100)) { h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.payload).font(.footnote.monospaced()).lineLimit(1)
                        Text("\(h.rssi) dBm · \(h.count) heard · \(String(h.id.prefix(8)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Beacons")
        .toolbar {
            ToolbarItem { Button("Reload") { Task { await load() } }.disabled(loading) }
        }
        .task { await load() }
    }

    private static func label(_ id: String) -> String {
        id.hasPrefix("payload:") ? "Sends " + String(id.dropFirst(8)) : "Sender " + String(id.prefix(8))
    }

    private func load() async {
        guard let parkId else { problem = "Pick a park first."; return }
        guard model.homeServer.isSetUp else { problem = "Pair the home server first."; return }
        loading = true
        defer { loading = false }
        do {
            map = try await model.homeServer.beacons(park: parkId)
            problem = nil
        } catch {
            problem = ServerError.describe(error)
        }
    }
}
#endif
