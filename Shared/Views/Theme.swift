import SwiftUI

/// A look for the app: colours plus its own background art (all drawn here, no outside artwork).
struct Palette: Identifiable, Equatable {
    enum Art: String { case stars, castle, fireworks, lagoon, rockets, photo }

    let id: String
    let name: String
    let night: Color
    let deep: Color
    let card: Color
    let line: Color
    let gold: Color
    let teal: Color
    let rose: Color
    let dim: Color
    let glow: Color
    let art: Art

    static let all: [Palette] = [
        Palette(id: "starry", name: "Starry night", night: rgb(0.04, 0.07, 0.19), deep: rgb(0.02, 0.03, 0.10),
                card: rgb(0.09, 0.13, 0.30), line: rgb(0.18, 0.23, 0.48), gold: rgb(1.00, 0.78, 0.34),
                teal: rgb(0.25, 0.84, 0.78), rose: rgb(1.00, 0.45, 0.52), dim: rgb(0.62, 0.66, 0.86),
                glow: rgb(0.10, 0.08, 0.28), art: .stars),
        Palette(id: "castle", name: "Castle at dusk", night: rgb(0.16, 0.10, 0.32), deep: rgb(0.05, 0.04, 0.16),
                card: rgb(0.20, 0.14, 0.38), line: rgb(0.38, 0.28, 0.62), gold: rgb(1.00, 0.80, 0.40),
                teal: rgb(0.45, 0.88, 0.95), rose: rgb(1.00, 0.52, 0.72), dim: rgb(0.80, 0.72, 0.95),
                glow: rgb(0.95, 0.50, 0.55), art: .castle),
        Palette(id: "fireworks", name: "Fireworks", night: rgb(0.06, 0.03, 0.16), deep: rgb(0.01, 0.01, 0.06),
                card: rgb(0.13, 0.08, 0.28), line: rgb(0.30, 0.18, 0.50), gold: rgb(1.00, 0.84, 0.30),
                teal: rgb(0.35, 0.95, 0.75), rose: rgb(1.00, 0.35, 0.65), dim: rgb(0.75, 0.68, 0.92),
                glow: rgb(0.30, 0.06, 0.40), art: .fireworks),
        Palette(id: "lagoon", name: "Tropical lagoon", night: rgb(0.02, 0.16, 0.22), deep: rgb(0.01, 0.06, 0.10),
                card: rgb(0.05, 0.22, 0.28), line: rgb(0.10, 0.38, 0.42), gold: rgb(1.00, 0.76, 0.32),
                teal: rgb(0.30, 0.95, 0.80), rose: rgb(1.00, 0.48, 0.45), dim: rgb(0.62, 0.86, 0.86),
                glow: rgb(0.02, 0.34, 0.36), art: .lagoon),
        Palette(id: "rockets", name: "Rocket night", night: rgb(0.03, 0.05, 0.14), deep: rgb(0.00, 0.01, 0.05),
                card: rgb(0.07, 0.10, 0.24), line: rgb(0.14, 0.24, 0.50), gold: rgb(0.40, 0.90, 1.00),
                teal: rgb(0.40, 1.00, 0.60), rose: rgb(1.00, 0.40, 0.55), dim: rgb(0.60, 0.70, 0.95),
                glow: rgb(0.05, 0.10, 0.35), art: .rockets),
        Palette(id: "photo", name: "Your photo", night: rgb(0.04, 0.07, 0.19), deep: rgb(0.02, 0.03, 0.10),
                card: rgb(0.09, 0.13, 0.30), line: rgb(0.18, 0.23, 0.48), gold: rgb(1.00, 0.78, 0.34),
                teal: rgb(0.25, 0.84, 0.78), rose: rgb(1.00, 0.45, 0.52), dim: rgb(0.62, 0.66, 0.86),
                glow: rgb(0.10, 0.08, 0.28), art: .photo),
    ]

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    static let key = "appearance.theme"
    static private(set) var current: Palette = all.first { $0.id == UserDefaults.standard.string(forKey: key) } ?? all[0]

    #if os(tvOS)
    /// Christmas Day's colours while it is December 25 on this Apple TV; nil every other day. The TV
    /// app sets it from the date and nothing about it is saved.
    static var holiday: Palette?
    #endif

    static func select(_ id: String) {
        current = all.first { $0.id == id } ?? all[0]
        UserDefaults.standard.set(current.id, forKey: key)
    }

    /// Where "Your photo" keeps the picture chosen in Settings (on this device only).
    static var photoURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("theme-photo.jpg")
    }
}

enum Theme {
    private static var palette: Palette {
        #if os(tvOS)
        return Palette.holiday ?? Palette.current
        #else
        return Palette.current
        #endif
    }

    static var night: Color { palette.night }
    static var deep: Color { palette.deep }
    static var card: Color { palette.card }
    static var line: Color { palette.line }
    static var gold: Color { palette.gold }
    static var teal: Color { palette.teal }
    static var rose: Color { palette.rose }
    static var dim: Color { palette.dim }

    static var background: some View {
        ZStack {
            LinearGradient(colors: [deep, night, palette.glow],
                           startPoint: .top, endPoint: .bottom)
            #if os(tvOS)
            if Palette.holiday != nil { ChristmasNight() } else { StarField() }
            #else
            StarField()
            #endif
        }
        .ignoresSafeArea()
    }

    /// Colour for a standby wait.
    static func waitColor(_ minutes: Int) -> Color {
        switch minutes {
        case ..<20: return teal
        case ..<45: return gold
        case ..<75: return Color(red: 1.0, green: 0.6, blue: 0.3)
        default: return rose
        }
    }
}

/// A still field of small stars, drawn once.
struct StarField: View {
    var body: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: 7)
            for _ in 0..<220 {
                let x = rng.next() * size.width
                let y = rng.next() * size.height * 0.85
                let r = 0.6 + rng.next() * 1.8
                let a = 0.25 + rng.next() * 0.6
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(a)))
            }
        }
        .allowsHitTesting(false)
    }
}

struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state % 1_000_000) / 1_000_000
    }
}

/// Title row used on every sign screen.
struct SignHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 64, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.gold)
            Spacer()
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 30, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.dim)
            }
        }
    }
}

/// Clock text for a park's own time zone.
enum ClockText {
    static func time(_ date: Date, tz: TimeZone = .current, use24: Bool) -> String {
        let f = DateFormatter()
        f.timeZone = tz
        f.locale = Locale.current
        f.dateFormat = use24 ? "HH:mm" : "h:mm a"
        return f.string(from: date)
    }

    static func ago(_ date: Date?) -> String? {
        guard let date else { return nil }
        let mins = Int(Date().timeIntervalSince(date) / 60)
        return mins < 1 ? "Updated just now" : "Updated \(mins) min ago"
    }
}
