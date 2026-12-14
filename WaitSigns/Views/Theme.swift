import SwiftUI

enum Theme {
    static let night = Color(red: 0.04, green: 0.07, blue: 0.19)
    static let deep = Color(red: 0.02, green: 0.03, blue: 0.10)
    static let card = Color(red: 0.09, green: 0.13, blue: 0.30)
    static let line = Color(red: 0.18, green: 0.23, blue: 0.48)
    static let gold = Color(red: 1.00, green: 0.78, blue: 0.34)
    static let teal = Color(red: 0.25, green: 0.84, blue: 0.78)
    static let rose = Color(red: 1.00, green: 0.45, blue: 0.52)
    static let dim = Color(red: 0.62, green: 0.66, blue: 0.86)

    static var background: some View {
        ZStack {
            LinearGradient(colors: [deep, night, Color(red: 0.10, green: 0.08, blue: 0.28)],
                           startPoint: .top, endPoint: .bottom)
            StarField()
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
