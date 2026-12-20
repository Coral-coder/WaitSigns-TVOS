import MapKit
import SwiftUI

/// The chosen park on Apple Maps, with every ride's live wait on its pin.
struct ParkMapView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var position: MapCameraPosition = .automatic
    @State private var selection: String?
    @State private var layers: Set<MapLayer> = Set(MapLayer.allCases)
    @State private var hybrid = false
    @State private var fittedPark: String?
    @State private var route: MKRoute?
    @State private var routeFor: String?
    @State private var routing = false
    @State private var routeError: String?
    @State private var heat = false
    @State private var heatSpots: [HeatSpot] = []
    /// The heat as one smooth thermal field, built from heatSpots.
    @State private var heatField: HeatField?
    /// Bumped as Apple Maps moves, so the heat field follows it.
    @State private var cameraTick = 0
    @State private var heatNote: String?
    /// Minutes ahead for the crowd heat: 0 is now, else the ride model's prediction.
    @State private var heatAhead = 0
    /// The clean park map (drawn from OpenStreetMap, or your own picture) in place of Apple Maps. On unless turned off.
    @AppStorage("map.useParkMap") private var useParkMap = true
    @State private var drawn: ParkMaps.Drawn?
    @State private var drawnFor: String?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let b = model.currentBoard {
                    let pins = pins(for: b)
                    if pins.isEmpty {
                        ContentUnavailableView("No places yet",
                                               systemImage: "map",
                                               description: Text("Park Pulse is still reading where everything is in \(b.name)."))
                    } else if useParkMap, drawnFor != b.id {
                        ProgressView("Drawing the park map")
                            .task(id: b.id) {
                                drawn = await ParkMaps.drawn(for: pins.filter { $0.layer == .rides }
                                    .map { (lat: $0.point.latitude, lon: $0.point.longitude) })
                                drawnFor = b.id
                            }
                    } else if useParkMap, drawn != nil || ParkPicture.hasImage(b.id) {
                        picture(b, pins)
                    } else {
                        map(b, pins)
                    }
                } else if let e = model.parks.lastError {
                    ContentUnavailableView("Can't reach the parks", systemImage: "wifi.exclamationmark", description: Text(e))
                } else {
                    ProgressView("Getting live waits")
                }
            }
            .navigationTitle(model.currentBoard?.name ?? "Map")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem { ParkPicker() }
                ToolbarItem {
                    Menu {
                        ForEach(MapLayer.allCases) { l in
                            Toggle(isOn: Binding(
                                get: { layers.contains(l) },
                                set: { on in if on { layers.insert(l) } else { layers.remove(l) } })) {
                                Label(l.label, systemImage: l.symbol)
                            }
                            .keepMenuOpen()
                        }
                        Toggle(isOn: $heat) { Label("Crowd heat", systemImage: "flame") }
                            .keepMenuOpen()
                        if heat {
                            Picker(selection: $heatAhead) {
                                Text("Now").tag(0)
                                Text("In 30 min").tag(30)
                                Text("In 60 min").tag(60)
                            } label: {
                                Label("Heat for", systemImage: "clock")
                            }
                        }
                        Divider()
                        Toggle(isOn: $useParkMap) { Label("Park map", systemImage: "map") }
                            .keepMenuOpen()
                        if !useParkMap {
                            Toggle(isOn: $hybrid) { Label("Satellite", systemImage: "globe.americas") }
                                .keepMenuOpen()
                        }
                    } label: {
                        Label("Layers", systemImage: "square.3.layers.3d")
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                if let b = model.currentBoard { RideDetailView(rideId: id, parkId: b.id) }
            }
        }
        #if os(iOS)
        .onAppear { if model.location.status != .notDetermined { model.location.begin() } }
        #endif
        #if DEBUG
        // Screen check only (debug builds): start with the heat on, or with every layer off.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-shotHeat") { heat = true }
            if args.contains("-shotNoLayers") { layers = [] }
        }
        #endif
    }

    // MARK: - Your map picture

    private func picture(_ b: ParkBoard, _ pins: [MapPin]) -> some View {
        ParkPictureView(board: b, pins: pins.filter { layers.contains($0.layer) }, heat: heat ? heatField : nil,
                        closures: layers.contains(.shows) ? model.soon[b.id]?.closures ?? [] : [],
                        builtIn: drawn) { id in path.append(id) }
            .id(b.id)
            .safeAreaInset(edge: .top) {
                if heat, let heatNote { Text(heatNote).font(.caption2).foregroundStyle(Theme.dim).padding(.horizontal) }
            }
            .task(id: HeatKey(on: heat, park: b.id, updated: b.liveUpdated, ahead: heatAhead)) { if heat { await loadHeat(b) } }
            .task(id: b.id) { model.refreshSoon(force: true) }
    }

    // MARK: - Map

    @ViewBuilder
    private func map(_ b: ParkBoard, _ pins: [MapPin]) -> some View {
        let shown = pins.filter { layers.contains($0.layer) }
        MapReader { proxy in
        Map(position: $position, selection: $selection) {
            #if os(iOS)
            UserAnnotation()
            #endif
            // Show times and the areas closed for them belong to the Shows layer.
            if layers.contains(.shows), let s = model.soon[b.id] {
                ForEach(s.closures, id: \.key) { c in
                    MapCircle(center: .init(latitude: c.lat, longitude: c.lon), radius: c.radiusM)
                        .foregroundStyle(Theme.rose.opacity(0.22))
                        .stroke(Theme.rose, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    Annotation("Closed for \(c.show ?? "the show")", coordinate: .init(latitude: c.lat, longitude: c.lon), anchor: .bottom) {
                        Image(systemName: "nosign").font(.caption.weight(.bold)).padding(5)
                            .background(Theme.rose, in: Circle()).foregroundStyle(.white)
                    }
                }
                ForEach(s.shows.filter { $0.lat != nil && $0.lon != nil }, id: \.key) { sh in
                    Annotation(sh.name ?? "Show", coordinate: .init(latitude: sh.lat!, longitude: sh.lon!), anchor: .center) {
                        Image(systemName: Self.showSymbol(sh.kind)).font(.caption.weight(.bold)).padding(6)
                            .background(Theme.gold, in: Circle()).foregroundStyle(.black)
                    }
                }
            }
            ForEach(shown) { p in
                Annotation(p.name, coordinate: p.coordinate, anchor: .center) {
                    PinMark(pin: p, selected: selection == p.id, favorite: model.isFavorite(p.id))
                }
                .tag(p.id)
                .annotationTitles(selection == p.id ? .visible : .hidden)
            }
            if let route, routeFor != nil {
                MapPolyline(route.polyline)
                    .stroke(Theme.gold, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
        .overlay {
            // The heat sits on the map as one smooth field; it follows the map as it moves.
            if heat, let f = heatField, cameraTick >= 0,
               let nw = proxy.convert(.init(latitude: f.n, longitude: f.w), to: .local),
               let ne = proxy.convert(.init(latitude: f.n, longitude: f.e), to: .local),
               let sw = proxy.convert(.init(latitude: f.s, longitude: f.w), to: .local) {
                HeatFieldLayer(field: f, nw: nw, ne: ne, sw: sw)
            }
        }
        .onMapCameraChange(frequency: .continuous) { cameraTick &+= 1 }
        .mapStyle(hybrid
                  ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
                  : .standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls {
            #if os(iOS)
            MapUserLocationButton()
            #endif
            MapCompass()
            MapPitchToggle()
            MapScaleView()
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let id = selection, let p = pins.first(where: { $0.id == id }) {
                    card(p, b)
                } else {
                    legend(b, pins)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .onAppear { fit(b, pins) }
        .task(id: HeatKey(on: heat, park: b.id, updated: b.liveUpdated, ahead: heatAhead)) { if heat { await loadHeat(b) } }
        .task(id: b.id) { model.refreshSoon(force: true) }
        .onChange(of: b.id) { _, _ in
            selection = nil
            clearRoute()
            fit(b, pins)
        }
        .onChange(of: pins.count) { _, _ in if fittedPark != b.id { fit(b, pins) } }
        .onChange(of: selection) { _, new in if new != routeFor { clearRoute() } }
        }
    }

    private func fit(_ b: ParkBoard, _ pins: [MapPin]) {
        guard !pins.isEmpty else { return }
        var rect = MKMapRect.null
        for p in pins {
            let mp = MKMapPoint(p.coordinate)
            rect = rect.union(MKMapRect(x: mp.x, y: mp.y, width: 1, height: 1))
        }
        let padX = max(rect.size.width * 0.12, 200)
        let padY = max(rect.size.height * 0.18, 200)
        position = .rect(rect.insetBy(dx: -padX, dy: -padY))
        fittedPark = b.id
    }

    // MARK: - Bottom panels

    private func legend(_ b: ParkBoard, _ pins: [MapPin]) -> some View {
        let rides = pins.filter { $0.layer == .rides }
        let open = rides.filter { $0.ride?.status == .operating }.count
        let short = rides.compactMap(\.ride).filter { $0.status == .operating && ($0.wait ?? 99) <= 20 }
            .sorted { ($0.wait ?? 0) < ($1.wait ?? 0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(open) of \(rides.count) rides running")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(Fmt.ago(b.liveUpdated)).font(.caption).foregroundStyle(.secondary)
            }
            if heat, let heatNote { Text(heatNote).font(.caption2).foregroundStyle(.secondary) }
            if let c = model.soon[b.id]?.closures.first {
                Text("Red dashed circle: \(c.what), during \(c.show ?? "the show"). Approximate, from \(c.source).")
                    .font(.caption2).foregroundStyle(Theme.rose)
            }
            if !short.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(short.prefix(8)) { r in
                            Button {
                                selection = r.id
                                if let p = pins.first(where: { $0.id == r.id }) {
                                    withAnimation { position = .camera(MapCamera(centerCoordinate: p.coordinate, distance: 700)) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("\(r.wait ?? 0)").font(.caption.weight(.heavy).monospacedDigit())
                                        .foregroundStyle(Theme.waitColor(r.wait ?? 0))
                                    Text(r.name).font(.caption).lineLimit(1)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.card, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("Short lines right now").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func card(_ p: MapPin, _ b: ParkBoard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.headline)
                    Text(p.subtitle(model: model, board: b)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.toggleFavorite(p.id)
                } label: {
                    Image(systemName: model.isFavorite(p.id) ? "star.fill" : "star")
                        .foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isFavorite(p.id) ? "Remove favorite" : "Add favorite")
                Button { selection = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if let r = p.ride {
                HStack(spacing: 12) {
                    WaitBadge(ride: r)
                    VStack(alignment: .leading, spacing: 2) {
                        if let u = model.usualNow(r.id, board: b) {
                            Text("Usual now \(Fmt.minutes(u)) min").font(.caption)
                        }
                        if model.showReturnTimes, let lane = r.returnLane { ReturnChip(title: "Return", window: lane, tz: b.timeZone) }
                        if model.showReturnTimes, let lane = r.paidLane { ReturnChip(title: "Paid return", window: lane, tz: b.timeZone) }
                        if let sr = r.singleRider { Text("Single rider \(sr) min").font(.caption) }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            if let route, routeFor == p.id {
                Label("\(max(1, Int((route.expectedTravelTime / 60).rounded()))) min walk, \(distance(route.distance))",
                      systemImage: "figure.walk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.gold)
            } else if let walk = model.walkMinutes(to: p.id) {
                Label("About \(max(1, Int(walk.rounded()))) min walk", systemImage: "figure.walk")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let e = routeError, routeFor == p.id {
                Text(e).font(.caption).foregroundStyle(Theme.rose)
            }
            HStack {
                #if os(iOS)
                Button {
                    Task { await walkRoute(to: p) }
                } label: {
                    if routing { ProgressView() } else { Label("Route", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                }
                .buttonStyle(.bordered)
                .disabled(routing)
                #endif
                Button {
                    p.mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                } label: {
                    Label("Walk there", systemImage: "figure.walk")
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                if p.layer == .dining {
                    Menu {
                        Button("Join the walk-up list") { openURL(DisneyBooking.walkUp) }
                        Button("Make a reservation") { openURL(DisneyBooking.reserve) }
                    } label: { Label("Book", systemImage: "fork.knife") }
                        .buttonStyle(.bordered)
                }
                if p.ride != nil {
                    NavigationLink(value: p.id) { Label("Details", systemImage: "chart.xyaxis.line") }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func distance(_ meters: CLLocationDistance) -> String {
        let f = MeasurementFormatter()
        f.unitOptions = .naturalScale
        f.numberFormatter.maximumFractionDigits = meters < 1000 ? 0 : 1
        return f.string(from: Measurement(value: meters, unit: UnitLength.meters))
    }

    private func clearRoute() {
        route = nil
        routeFor = nil
        routeError = nil
    }

    private func walkRoute(to p: MapPin) async {
        routing = true
        defer { routing = false }
        routeFor = p.id
        routeError = nil
        let req = MKDirections.Request()
        req.source = MKMapItem.forCurrentLocation()
        req.destination = p.mapItem
        req.transportType = .walking
        do {
            let r = try await MKDirections(request: req).calculate()
            route = r.routes.first
            if route == nil { routeError = "Apple Maps found no walking route." }
        } catch {
            route = nil
            routeError = "Apple Maps couldn't make a walking route (\(error.localizedDescription))."
        }
    }

    // MARK: - Pins

    /// Crowd heat: the home server's reading when it's set up (live, or its forecast when the park is closed),
    /// otherwise this device's live waits.
    private func loadHeat(_ b: ParkBoard) async {
        if model.homeServer.isSetUp {
            do {
                let h = try await model.homeServer.heatmap(park: b.id, ahead: heatAhead == 0 ? nil : heatAhead)
                await setHeat(h.points.map { HeatSpot(id: $0.id, coordinate: .init(latitude: $0.lat, longitude: $0.lon), minutes: $0.minutes) })
                if heatAhead > 0 {
                    heatNote = h.source.hasPrefix("predicted")
                        ? "Heat: predicted \(heatAhead) min from now by your home server's ride model."
                        : "The ride model isn't ready yet, so this heat is for now."
                } else {
                    heatNote = h.source == "live" ? "Heat: live waits from your home server." : "Heat: home server estimate for now."
                }
                return
            } catch {
                heatNote = ServerError.describe(error) + " Heat is from this device's live waits."
            }
        } else {
            heatNote = "Heat: live waits."
        }
        let points = model.parks.places
        await setHeat(b.rides.compactMap { r in
            guard r.status == .operating, let w = r.wait, let pt = points[r.id] else { return nil }
            return HeatSpot(id: r.id, coordinate: .init(latitude: pt.latitude, longitude: pt.longitude), minutes: Double(w))
        })
    }

    private func setHeat(_ spots: [HeatSpot]) async {
        heatSpots = spots
        heatField = await Task.detached(priority: .userInitiated) { HeatField.make(spots) }.value
    }

    private func pins(for b: ParkBoard) -> [MapPin] {
        let info = model.parks.placeInfo
        let points = model.parks.places
        var out: [MapPin] = []
        var used = Set<String>()
        for r in b.rides {
            guard let pt = points[r.id] else { continue }
            out.append(MapPin(id: r.id, name: r.name, layer: .rides, point: pt, ride: r))
            used.insert(r.id)
        }
        for r in b.greetings {
            guard let pt = points[r.id] else { continue }
            out.append(MapPin(id: r.id, name: r.name, layer: .meets, point: pt, ride: r))
            used.insert(r.id)
        }
        let dining = Dictionary(b.dining.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for place in info.values where place.parkId == b.id && !used.contains(place.id) {
            switch place.kind {
            case "SHOW":
                let next = b.showsToday.first { $0.name.caseInsensitiveCompare(place.name) == .orderedSame && $0.start > Date() }
                out.append(MapPin(id: place.id, name: place.name, layer: .shows, point: place.point, nextShow: next?.start))
            case "RESTAURANT":
                out.append(MapPin(id: place.id, name: place.name, layer: .dining, point: place.point, dining: dining[place.id]))
            default:
                break
            }
        }
        return out.sorted { $0.name < $1.name }
    }
}

enum MapLayer: String, CaseIterable, Identifiable {
    case rides, meets, shows, dining
    var id: String { rawValue }

    var label: String {
        switch self {
        case .rides: return "Rides"
        case .meets: return "Character meets"
        case .shows: return "Shows"
        case .dining: return "Dining"
        }
    }

    var symbol: String {
        switch self {
        case .rides: return "figure.roll.runningpace"
        case .meets: return "person.2.fill"
        case .shows: return "theatermasks.fill"
        case .dining: return "fork.knife"
        }
    }
}

struct MapPin: Identifiable {
    let id: String
    let name: String
    let layer: MapLayer
    let point: GeoPoint
    var ride: RideWait? = nil
    var nextShow: Date? = nil
    var dining: DiningWait? = nil

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    var mapItem: MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = name
        return item
    }

    @MainActor
    func subtitle(model: PlannerModel, board b: ParkBoard) -> String {
        switch layer {
        case .rides, .meets:
            guard let r = ride else { return layer.label }
            if r.status == .operating, let w = r.wait {
                return r.projectedIn.map { "About \(w) min standby in \($0) min" } ?? "\(w) min standby"
            }
            if r.status == .operating, let n = r.note { return n }
            return r.status.label
        case .shows:
            if let t = nextShow { return "Next show \(Fmt.time(t, tz: b.timeZone))" }
            return "No more show times listed today"
        case .dining:
            if let d = dining, let w = d.wait {
                return "Walk-up wait \(w) min" + (d.partySize.map { " for \($0)" } ?? "")
            }
            return "Dining"
        }
    }
}

/// One pin on the park map: the wait for rides, an icon for the rest.
private struct PinMark: View {
    let pin: MapPin
    let selected: Bool
    let favorite: Bool

    var body: some View {
        let size: CGFloat = selected ? 44 : 32
        ZStack(alignment: .topTrailing) {
            ZStack {
                Circle().fill(fill)
                Circle().stroke(Color.white.opacity(selected ? 0.95 : 0.6), lineWidth: selected ? 3 : 1.5)
                content
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            if favorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.gold)
                    .offset(x: 4, y: -4)
            }
        }
        .animation(.spring(duration: 0.25), value: selected)
    }

    private var fill: Color {
        switch pin.layer {
        case .rides, .meets:
            guard let r = pin.ride else { return Theme.dim }
            if r.status == .operating, let w = r.wait { return Theme.waitColor(w).opacity(0.92) }
            return r.status == .operating ? Theme.teal.opacity(0.85) : Color.gray.opacity(0.75)
        case .shows: return Theme.deep
        case .dining: return Theme.card
        }
    }

    @ViewBuilder
    private var content: some View {
        switch pin.layer {
        case .rides, .meets:
            if let r = pin.ride, r.status == .operating, let w = r.wait {
                Text("\(w)")
                    .font(.system(size: selected ? 16 : 12, weight: .heavy).monospacedDigit())
                    .foregroundStyle(.black)
                    .minimumScaleFactor(0.6)
            } else if let r = pin.ride, r.status != .operating {
                Image(systemName: "pause.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            } else {
                Image(systemName: pin.layer.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
            }
        case .shows, .dining:
            Image(systemName: pin.layer.symbol)
                .font(.system(size: selected ? 17 : 13, weight: .semibold))
                .foregroundStyle(pin.layer == .shows ? Theme.gold : Theme.teal)
        }
    }
}

/// A return-time window, as a small line.
struct ReturnChip: View {
    let title: String
    let window: ReturnWindow
    let tz: TimeZone

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: window.isAvailable ? "bolt.fill" : "bolt.slash")
            if window.isAvailable, let s = window.start {
                Text("\(title) \(Fmt.time(s, tz: tz))" + (window.price.map { " · \($0)" } ?? ""))
            } else {
                Text("\(title): \(window.stateLabel)")
            }
        }
        .font(.caption)
        .foregroundStyle(window.isAvailable ? Theme.gold : Theme.dim)
    }
}

struct HeatSpot: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let minutes: Double

    /// Thermal-camera colours: blue for short lines through green and yellow to red for long ones.
    static func thermal(_ m: Double) -> Color {
        let stops: [(Double, Double, Double, Double)] = [
            (0, 0.15, 0.30, 1.00), (15, 0.10, 0.85, 0.95), (30, 0.30, 0.95, 0.35),
            (45, 1.00, 0.90, 0.20), (65, 1.00, 0.50, 0.10), (90, 0.95, 0.10, 0.20),
        ]
        guard m > stops[0].0 else { return Color(red: stops[0].1, green: stops[0].2, blue: stops[0].3) }
        for (a, b) in zip(stops, stops.dropFirst()) where m <= b.0 {
            let f = (m - a.0) / (b.0 - a.0)
            return Color(red: a.1 + (b.1 - a.1) * f, green: a.2 + (b.2 - a.2) * f, blue: a.3 + (b.3 - a.3) * f)
        }
        let l = stops[stops.count - 1]
        return Color(red: l.1, green: l.2, blue: l.3)
    }
    /// Longer waits spread wider, from 30 m up to about 150 m.
    var radius: CLLocationDistance { 30 + min(minutes, 120) }
}

private struct HeatKey: Equatable {
    let on: Bool
    let park: String
    let updated: Date?
    let ahead: Int
}

extension ParkMapView {
    static func showSymbol(_ kind: String?) -> String {
        switch kind {
        case "fireworks": return "sparkles"
        case "parade": return "flag.2.crossed.fill"
        case "night show": return "moon.stars.fill"
        default: return "theatermasks.fill"
        }
    }
}
