import MapKit
import SwiftUI

// MARK: - Streamers

/// Swagged ribbons with pennants across the top of the sign, swaying slowly. Drawn in code.
struct Streamers: View {
    #if os(tvOS)
    // Read afresh each time: on Apple TV the colours change for Christmas Day while the app runs.
    private static var colors: [Color] { [Theme.gold, Theme.teal, Theme.rose, Color(red: 0.62, green: 0.52, blue: 1.0)] }
    #else
    private static let colors: [Color] = [Theme.gold, Theme.teal, Theme.rose, Color(red: 0.62, green: 0.52, blue: 1.0)]
    #endif

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 20)) { ctx in
            Canvas { g, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let colors = Self.colors
                let swags = 4
                let w = size.width / CGFloat(swags)
                for row in 0..<2 {
                    let top: CGFloat = row == 0 ? 6 : 26
                    let depth: CGFloat = row == 0 ? 70 : 52
                    let phase = Double(row) * 1.3
                    for i in 0..<(row == 0 ? swags : swags + 1) {
                        let x0 = CGFloat(i) * w + (row == 0 ? 0 : w / 2) - (row == 0 ? 0 : w)
                        let sway = CGFloat(sin(t * 0.7 + Double(i) + phase)) * 6
                        let a = CGPoint(x: x0, y: top)
                        let b = CGPoint(x: x0 + w, y: top)
                        let c = CGPoint(x: x0 + w / 2 + sway, y: top + depth * 2)
                        var ribbon = Path()
                        ribbon.move(to: a)
                        ribbon.addQuadCurve(to: b, control: c)
                        let color = colors[(i + row * 2) % colors.count]
                        g.stroke(ribbon, with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: row == 0 ? 7 : 5, lineCap: .round))
                        // Pennants hanging along the curve.
                        let flags = 7
                        for k in 1..<flags {
                            let u = CGFloat(k) / CGFloat(flags)
                            let p = Self.quad(a, c, b, u)
                            let q = Self.quad(a, c, b, min(1, u + 0.01))
                            let angle = atan2(q.y - p.y, q.x - p.x)
                            let flutter = CGFloat(sin(t * 2.1 + Double(k) * 0.9 + Double(i) + phase)) * 0.12
                            let len: CGFloat = row == 0 ? 34 : 26
                            let half: CGFloat = row == 0 ? 14 : 11
                            var tri = Path()
                            tri.move(to: CGPoint(x: -half, y: 0))
                            tri.addLine(to: CGPoint(x: half, y: 0))
                            tri.addLine(to: CGPoint(x: 0, y: len))
                            tri.closeSubpath()
                            let fc = colors[(k + i + row) % colors.count]
                            g.drawLayer { l in
                                l.translateBy(x: p.x, y: p.y)
                                l.rotate(by: .radians(Double(angle) + Double(flutter)))
                                l.fill(tri, with: .color(fc.opacity(0.95)))
                                l.stroke(tri, with: .color(.white.opacity(0.25)), lineWidth: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func quad(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ u: CGFloat) -> CGPoint {
        let m = 1 - u
        return CGPoint(x: m * m * a.x + 2 * m * u * c.x + u * u * b.x,
                       y: m * m * a.y + 2 * m * u * c.y + u * u * b.y)
    }
}

// MARK: - Ticker

/// A slow moving line of the shortest live waits and the next shows, for every park on the sign.
struct TickerBar: View {
    let boards: [ParkBoard]
    let use24: Bool
    @State private var width: CGFloat = 1

    var body: some View {
        let text = Self.line(boards, use24: use24)
        if !text.isEmpty {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let speed = 70.0
                let gap: CGFloat = 120
                let span = width + gap
                let x = -CGFloat((ctx.date.timeIntervalSinceReferenceDate * speed).truncatingRemainder(dividingBy: Double(span)))
                HStack(spacing: gap) {
                    label(text).background(GeometryReader { g in Color.clear.preference(key: TickerWidth.self, value: g.size.width) })
                    label(text)
                }
                .offset(x: x)
                // minWidth 0 keeps the bar as wide as the sign. Without it the bar takes the width of the
                // whole scrolling line, the sign grows to match, and its screens are drawn off the edges.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .onPreferenceChange(TickerWidth.self) { width = max($0, 1) }
            .frame(height: 64)
            .clipped()
            .background(Theme.deep.opacity(0.85))
            .overlay(alignment: .top) { Rectangle().fill(Theme.gold.opacity(0.6)).frame(height: 2) }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .fixedSize()
    }

    static func line(_ boards: [ParkBoard], use24: Bool) -> String {
        var parts: [String] = []
        let now = Date()
        for b in boards {
            var bits: [String] = []
            let short = b.rides.filter { $0.status == .operating && $0.wait != nil }
                .sorted { ($0.wait ?? 0) < ($1.wait ?? 0) }.prefix(3)
            if !short.isEmpty {
                bits.append("Short now: " + short.map { "\($0.name) \($0.wait ?? 0) min" }.joined(separator: ", "))
            }
            if let show = b.showsToday.filter({ $0.start > now }).min(by: { $0.start < $1.start }) {
                bits.append("Next show: \(show.name) at \(ClockText.time(show.start, tz: b.timeZone, use24: use24))")
            }
            if !bits.isEmpty { parts.append("\(b.name)  ·  " + bits.joined(separator: "  ·  ")) }
        }
        return parts.joined(separator: "      ✦      ")
    }
}

private struct TickerWidth: PreferenceKey {
    static var defaultValue: CGFloat = 1
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Park map

/// The park on Apple Maps with every placed ride's live wait.
struct MapSlide: View {
    let board: ParkBoard
    let places: [String: GeoPoint]

    static func placedRides(_ b: ParkBoard, _ places: [String: GeoPoint]) -> Int {
        b.rides.filter { places[$0.id] != nil }.count
    }

    var body: some View {
        let rides = board.rides.compactMap { r -> (RideWait, CLLocationCoordinate2D)? in
            guard let p = places[r.id] else { return nil }
            return (r, CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude))
        }
        VStack(alignment: .leading, spacing: 24) {
            SignHeader(title: board.name, subtitle: "Live waits on the map")
            Map(initialPosition: .rect(Self.rect(rides.map(\.1))), interactionModes: []) {
                ForEach(rides, id: \.0.id) { r, c in
                    Annotation(r.name, coordinate: c, anchor: .center) {
                        MapWaitPin(ride: r)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .clipShape(RoundedRectangle(cornerRadius: 30))
            .overlay(RoundedRectangle(cornerRadius: 30).stroke(Theme.line, lineWidth: 3))
        }
        .padding(.horizontal, 70)
        .padding(.top, 70)
        .padding(.bottom, 90)
    }

    static func rect(_ coords: [CLLocationCoordinate2D]) -> MKMapRect {
        var r = MKMapRect.null
        for c in coords {
            let p = MKMapPoint(c)
            r = r.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1))
        }
        guard !r.isNull else { return .world }
        return r.insetBy(dx: -max(r.size.width * 0.1, 150), dy: -max(r.size.height * 0.1, 150))
    }
}

struct MapWaitPin: View {
    let ride: RideWait

    var body: some View {
        if ride.status == .operating, let w = ride.wait {
            Text("\(w)")
                .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.deep)
                .frame(minWidth: 46, minHeight: 36)
                .background(Capsule().fill(Theme.waitColor(w)))
                .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 2))
        } else {
            Circle().fill(Theme.dim.opacity(0.7)).frame(width: 14, height: 14)
                .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1.5))
        }
    }
}
