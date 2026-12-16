import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Your own map picture for a park, with waits, heat, closures and you drawn on it once it's lined up.
/// Line it up by picking a ride and tapping where it is on the picture: two rides is enough, three or more
/// handles pictures that aren't drawn to scale. The picture stays on this device.
struct ParkPictureView: View {
    @Environment(PlannerModel.self) private var model
    let board: ParkBoard
    let pins: [MapPin]
    let heat: HeatField?
    let closures: [ServerSoon.Closure]
    /// The clean drawn map for this park, used when you haven't added a picture of your own.
    var builtIn: ParkMaps.Drawn? = nil
    var onSelect: (String) -> Void = { _ in }

    @State private var picture: ParkPicture
    @State private var image: Image?
    @State private var pixelSize: CGSize = .zero
    @State private var item: PhotosPickerItem?
    @State private var note: String?
    @State private var importing = false
    @State private var lining = false
    @State private var placing: MapPin?
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panBase: CGSize = .zero
    @State private var usingBuiltIn = false

    init(board: ParkBoard, pins: [MapPin], heat: HeatField?, closures: [ServerSoon.Closure],
         builtIn: ParkMaps.Drawn? = nil, onSelect: @escaping (String) -> Void = { _ in }) {
        self.board = board
        self.pins = pins
        self.heat = heat
        self.closures = closures
        self.builtIn = builtIn
        self.onSelect = onSelect
        _picture = State(initialValue: ParkPicture.load(board.id))
    }

    var body: some View {
        Group {
            if let image {
                VStack(spacing: 0) {
                    canvas(image)
                    bar
                }
            } else {
                empty
            }
        }
        .task(id: "\(board.id)|\(builtIn?.name ?? "")") { reload() }
        .onChange(of: item) { _, new in if let new { Task { await take(new) } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
            if case .success(let url) = result { takeFile(url) } else { note = "Couldn't open that file." }
        }
    }

    // MARK: Empty

    private var empty: some View {
        ContentUnavailableView {
            Label("Add your map picture", systemImage: "map")
        } description: {
            Text("Pick a map picture of \(board.name). Then tap two or three rides on it to line it up. It stays on this device.")
        } actions: {
            PhotosPicker(selection: $item, matching: .images) { Text("Pick a picture") }
                .buttonStyle(.borderedProminent)
            Button("Open a PDF map or picture file") { importing = true }
            if let note { Text(note).font(.footnote).foregroundStyle(Theme.rose) }
        }
    }

    // MARK: Picture and overlays

    private func canvas(_ image: Image) -> some View {
        GeometryReader { g in
            let rect = fitRect(in: g.size)
            ZStack(alignment: .topLeading) {
                image.resizable()
                    .frame(width: rect.width * zoom, height: rect.height * zoom)
                    .position(screen(0.5, 0.5, rect, g.size))
                if let fit = picture.fit, !lining {
                    overlays(fit, rect, g.size)
                }
                ForEach(picture.anchors) { a in
                    if lining {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title2).foregroundStyle(Theme.gold)
                            .background(Circle().fill(.black.opacity(0.5)))
                            .position(screen(a.x, a.y, rect, g.size))
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .clipped()
            .gesture(MagnifyGesture()
                .onChanged { v in zoom = min(8, max(1, zoomBase * v.magnification)) }
                .onEnded { _ in zoomBase = zoom })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .onChanged { v in pan = CGSize(width: panBase.width + v.translation.width,
                                               height: panBase.height + v.translation.height) }
                .onEnded { _ in panBase = pan })
            .onTapGesture(coordinateSpace: .local) { p in tapped(p, rect, g.size) }
        }
        .background(Color.black)
    }

    @ViewBuilder
    private func overlays(_ fit: ParkPicture.Fit, _ rect: CGRect, _ size: CGSize) -> some View {
        let perPoint = fit.perMeter * Double(rect.width) * Double(zoom)
        if let f = heat {
            // One smooth thermal field, lined up by its corners like everything else on the picture.
            let nw = fit.spot(lat: f.n, lon: f.w), ne = fit.spot(lat: f.n, lon: f.e), sw = fit.spot(lat: f.s, lon: f.w)
            HeatFieldLayer(field: f, nw: screen(nw.x, nw.y, rect, size), ne: screen(ne.x, ne.y, rect, size),
                           sw: screen(sw.x, sw.y, rect, size))
                .frame(width: size.width, height: size.height)
        }
        ForEach(closures, id: \.key) { c in
            let s = fit.spot(lat: c.lat, lon: c.lon)
            let r = max(12, c.radiusM * perPoint)
            Circle()
                .fill(Theme.rose.opacity(0.22))
                .overlay(Circle().stroke(Theme.rose, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                .frame(width: r * 2, height: r * 2)
                .position(screen(s.x, s.y, rect, size))
                .allowsHitTesting(false)
        }
        ForEach(pins.filter { $0.layer == .rides }) { p in
            let s = fit.spot(lat: p.point.latitude, lon: p.point.longitude)
            if (-0.05...1.05).contains(s.x), (-0.05...1.05).contains(s.y) {
                Button { onSelect(p.id) } label: { waitDot(p) }
                    .buttonStyle(.plain)
                    .position(screen(s.x, s.y, rect, size))
            }
        }
        // Shows, meets and dining on the drawn park map; your own picture keeps rides only, as before.
        ForEach(usingBuiltIn ? pins.filter { $0.layer != .rides } : []) { p in
            let s = fit.spot(lat: p.point.latitude, lon: p.point.longitude)
            if (-0.05...1.05).contains(s.x), (-0.05...1.05).contains(s.y) {
                Image(systemName: p.layer.symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Theme.gold.opacity(0.9)))
                    .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                    .position(screen(s.x, s.y, rect, size))
                    .allowsHitTesting(false)
            }
        }
        #if os(iOS)
        if let me = model.location.point, let at = model.location.pointAt, Date().timeIntervalSince(at) < 10 * 60 {
            let s = fit.spot(lat: me.latitude, lon: me.longitude)
            Circle().fill(Color.blue)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .frame(width: 18, height: 18)
                .shadow(radius: 3)
                .position(screen(s.x, s.y, rect, size))
                .allowsHitTesting(false)
        }
        #endif
    }

    private func waitDot(_ p: MapPin) -> some View {
        let r = p.ride
        let up = r?.status == .operating
        let fill: Color = up ? (r?.wait.map { Theme.waitColor($0) } ?? Theme.teal) : .gray
        return ZStack {
            Circle().fill(fill.opacity(0.92))
            Circle().stroke(.white.opacity(0.7), lineWidth: 1.5)
            if up, let w = r?.wait {
                Text("\(w)").font(.system(size: 11, weight: .heavy).monospacedDigit()).foregroundStyle(.black)
            } else {
                Image(systemName: up ? "figure.roll.runningpace" : "pause.fill")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(up ? .black : .white)
            }
        }
        .frame(width: 28, height: 28)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if lining {
                if let placing {
                    Text("Tap where \(placing.name) is on the picture.").font(.subheadline.weight(.semibold))
                } else {
                    Text(picture.anchors.count < 2
                         ? "Pick a ride, then tap where it is. \(2 - picture.anchors.count) more needed."
                         : "Lined up with \(picture.anchors.count) rides. More rides make it closer.")
                        .font(.subheadline)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(pins.filter { $0.layer == .rides }) { p in
                            let done = picture.anchors.contains { $0.id == p.id }
                            Button {
                                placing = p
                            } label: {
                                Label(p.name, systemImage: done ? "checkmark.circle.fill" : "mappin")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(placing?.id == p.id ? Theme.gold : (done ? Theme.teal : Color.secondary))
                        }
                    }
                }
                HStack {
                    Button("Start over", role: .destructive) {
                        picture.anchors = []
                        picture.save()
                        placing = nil
                    }
                    Spacer()
                    Button("Done") { lining = false; placing = nil }
                        .buttonStyle(.borderedProminent)
                        .disabled(picture.anchors.count < 2)
                }
            } else if usingBuiltIn {
                HStack {
                    Text("Park map. Pinch to zoom.").font(.caption).foregroundStyle(Theme.dim)
                    Spacer()
                    Menu {
                        PhotosPicker(selection: $item, matching: .images) {
                            Label("Use my own picture", systemImage: "photo")
                        }
                        Button { importing = true } label: { Label("Open a PDF map or file", systemImage: "doc") }
                    } label: {
                        Label("Picture", systemImage: "ellipsis.circle")
                    }
                }
            } else {
                HStack {
                    if let fit = picture.fit {
                        Text(fit.error > 0.03 ? "Lined up roughly. Add another ride to tighten it." : "Lined up with \(picture.anchors.count) rides.")
                            .font(.caption).foregroundStyle(Theme.dim)
                    } else {
                        Text("Not lined up yet.").font(.caption).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Menu {
                        Button { lining = true } label: { Label("Line it up", systemImage: "scope") }
                        PhotosPicker(selection: $item, matching: .images) {
                            Label("Change picture", systemImage: "photo")
                        }
                        Button { importing = true } label: { Label("Open a PDF map or file", systemImage: "doc") }
                        Button(role: .destructive) {
                            ParkPicture.remove(board.id)
                            reload()
                        } label: { Label(builtIn == nil ? "Remove picture" : "Remove picture and use the park map", systemImage: "trash") }
                    } label: {
                        Label("Picture", systemImage: "ellipsis.circle")
                    }
                }
            }
            if let c = picture.credit { Text(c).font(.caption2).foregroundStyle(Theme.dim) }
            if let note { Text(note).font(.footnote).foregroundStyle(Theme.rose) }
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }

    // MARK: Geometry

    /// Where the picture sits, unzoomed: the drawn park map fills the space, your own picture fits it.
    private func fitRect(in size: CGSize) -> CGRect {
        guard pixelSize.width > 0, pixelSize.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        // The drawn park map fills the space (pinch and drag to see the rest); your own picture fits.
        let s = usingBuiltIn ? max(size.width / pixelSize.width, size.height / pixelSize.height)
                             : min(size.width / pixelSize.width, size.height / pixelSize.height)
        let w = pixelSize.width * s, h = pixelSize.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// A picture fraction to a point on screen, with zoom and pan.
    private func screen(_ fx: Double, _ fy: Double, _ rect: CGRect, _ size: CGSize) -> CGPoint {
        let px = rect.minX + CGFloat(fx) * rect.width, py = rect.minY + CGFloat(fy) * rect.height
        let cx = size.width / 2, cy = size.height / 2
        return CGPoint(x: cx + (px - cx) * zoom + pan.width, y: cy + (py - cy) * zoom + pan.height)
    }

    /// A point on screen back to a picture fraction.
    private func fraction(_ p: CGPoint, _ rect: CGRect, _ size: CGSize) -> (Double, Double) {
        let cx = size.width / 2, cy = size.height / 2
        let px = (p.x - pan.width - cx) / zoom + cx, py = (p.y - pan.height - cy) / zoom + cy
        return (Double((px - rect.minX) / rect.width), Double((py - rect.minY) / rect.height))
    }

    private func tapped(_ p: CGPoint, _ rect: CGRect, _ size: CGSize) {
        guard lining, let pin = placing else { return }
        let (fx, fy) = fraction(p, rect, size)
        guard (0...1).contains(fx), (0...1).contains(fy) else { return }
        picture.anchors.removeAll { $0.id == pin.id }
        picture.anchors.append(.init(id: pin.id, name: pin.name, x: fx, y: fy,
                                     lat: pin.point.latitude, lon: pin.point.longitude))
        if picture.anchors.count >= 3, let fit = picture.fit, fit.error > 0.08 {
            note = "That spot doesn't agree with the others. Check \(pin.name), or start over."
        } else {
            note = nil
        }
        picture.save()
        placing = nil
    }

    // MARK: Loading

    private func reload() {
        picture = ParkPicture.load(board.id)
        zoom = 1; zoomBase = 1; pan = .zero; panBase = .zero
        usingBuiltIn = false
        guard let d = try? Data(contentsOf: ParkPicture.fileURL(board.id)) else {
            if let b = builtIn {
                // No picture of your own: the drawn park map, lined up by its corners.
                var p = ParkPicture(parkId: board.id)
                p.anchors = b.anchors
                p.credit = b.credit
                picture = p
                image = Image(decorative: b.image, scale: 1)
                pixelSize = CGSize(width: b.image.width, height: b.image.height)
                usingBuiltIn = true
            } else {
                image = nil
            }
            return
        }
        #if canImport(UIKit)
        if let ui = UIImage(data: d) {
            image = Image(uiImage: ui)
            pixelSize = ui.size
        } else { image = nil }
        #else
        if let ns = NSImage(data: d) {
            image = Image(nsImage: ns)
            pixelSize = ns.size
        } else { image = nil }
        #endif
    }

    /// A PDF park map (its first page, drawn sharp) or a picture file from Files.
    private func takeFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let isPDF = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .pdf)) == true
            || url.pathExtension.lowercased() == "pdf"
        let data = isPDF ? ParkPicture.renderPDF(url) : try? Data(contentsOf: url)
        guard let data else {
            note = isPDF ? "Couldn't draw that PDF." : "Couldn't read that file."
            return
        }
        do {
            try data.write(to: ParkPicture.fileURL(board.id), options: .atomic)
            var p = ParkPicture(parkId: board.id)
            p.credit = isPDF ? "Map © Disney" : nil
            p.save()
            note = nil
            reload()
            lining = true
        } catch {
            note = "Couldn't keep that map: \(error.localizedDescription)"
        }
    }

    private func take(_ item: PhotosPickerItem) async {
        guard let d = try? await item.loadTransferable(type: Data.self) else {
            note = "Couldn't read that picture."
            return
        }
        do {
            try d.write(to: ParkPicture.fileURL(board.id), options: .atomic)
            // A new picture needs lining up again.
            ParkPicture(parkId: board.id).save()
            note = nil
            reload()
            lining = true
        } catch {
            note = "Couldn't keep that picture: \(error.localizedDescription)"
        }
        self.item = nil
    }
}
