import SwiftUI
#if os(iOS)
import CoreBluetooth
#endif

/// The tour of the app: on first launch once the permission questions are answered, and from Settings.
struct WalkthroughView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    struct Page: Identifiable {
        var id: String { title }
        let symbol: String
        let title: String
        let text: String
    }

    static let pages: [Page] = [
        Page(symbol: "sparkles", title: "Welcome to ParkWait",
             text: "Live waits, where each line is heading in the next hour, and the best time to get in it."),
        Page(symbol: "clock.fill", title: "Now",
             text: "Next hour picks sit at the top: shorter than usual by the time you walk there, come back in a few minutes, or far longer than usual. Below is every ride, sorted by line and walk."),
        Page(symbol: "map.fill", title: "Map",
             text: "Turn on Crowd heat in Layers for a heat map of the park now, in 30 or in 60 minutes. Shows are marked, and areas closed during the fireworks show as a red dashed circle."),
        Page(symbol: "calendar", title: "Plan and Day",
             text: "Park hop, the days ahead, crowds and planning together. Day keeps track of what you rode."),
        Page(symbol: "applewatch", title: "On your wrist",
             text: "The Apple Watch app shows the same picks and the shortest waits, sent from your iPhone."),
        Page(symbol: "paintpalette.fill", title: "Make it yours",
             text: "Settings has the themes, your own photo, and a switch for each feature. Lightning Lane return times stay hidden unless you turn them on."),
    ]

    var body: some View {
        ZStack {
            ThemeBackdrop()
            VStack(spacing: 20) {
                let p = Self.pages[page]
                VStack(spacing: 18) {
                    Spacer()
                    ZStack {
                        Circle().fill(Theme.card.opacity(0.85)).frame(width: 130, height: 130)
                        Circle().stroke(Theme.gold.opacity(0.6), lineWidth: 2).frame(width: 150, height: 150)
                        Image(systemName: p.symbol).font(.system(size: 54, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                    }
                    Text(p.title).font(.system(.largeTitle, design: .rounded).weight(.heavy))
                        .foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center)
                    Text(p.text).font(.title3).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 28)
                    Spacer()
                }
                .id(page)
                .transition(.opacity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                    withAnimation {
                        if v.translation.width < -40, page < Self.pages.count - 1 { page += 1 }
                        if v.translation.width > 40, page > 0 { page -= 1 }
                    }
                })
                HStack(spacing: 8) {
                    ForEach(0..<Self.pages.count, id: \.self) { i in
                        Circle().fill(i == page ? Theme.gold : Color.white.opacity(0.3)).frame(width: 8, height: 8)
                    }
                }
                Button {
                    if page < Self.pages.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        dismiss()
                    }
                } label: {
                    Text(page < Self.pages.count - 1 ? "Next" : "Let's go")
                        .font(.headline)
                        .frame(maxWidth: 320)
                        .padding(.vertical, 14)
                        .background(Theme.gold, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 30)
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }
}

/// What changed in this build, shown once after each update.
struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    static let items: [(String, String, String)] = [
        ("sparkles", "Next hour picks",
         "Your home server's new ride model says which rides will be shorter than usual when you get there, which are about to drop (come back in N minutes), and which are far longer than usual."),
        ("figure.walk", "Your walk counts", "Picks use the wait predicted for when you'd arrive."),
        ("flame.fill", "Thermal crowd heat", "The map's heat now, in 30 or in 60 minutes."),
        ("nosign", "Fireworks closures", "The area closed during the fireworks shows on the map while it's closed (approximate)."),
        ("wave.3.right", "MagicBands nearby", "While ParkWait is open in a park, it counts the MagicBands it hears and sends the count to your home server."),
        ("applewatch", "Apple Watch", "Picks and the shortest waits on your wrist."),
        ("paintpalette.fill", "Themes", "Castle at dusk, Fireworks, Tropical lagoon, Rocket night, or your own photo."),
        ("switch.2", "Switches for everything", "Turn features on and off in Settings. Lightning Lane return times are off unless you turn them on."),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(Self.items, id: \.1) { s, t, d in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: s).font(.title2).foregroundStyle(Theme.gold).frame(width: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t).font(.headline)
                            Text(d).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .themedList()
            .navigationTitle("What's new")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }
}

enum FirstRun {
    static let doneKey = "planner.walkthroughDone"
    static let buildKey = "planner.lastSeenBuild"

    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// Waits until the permission questions are answered (at most 90 seconds), then shows the walkthrough
    /// on first launch, or what's new after an update.
    @MainActor
    static func run(_ model: PlannerModel) async {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: doneKey) {
            for _ in 0..<90 {
                if decided(model) { break }
                try? await Task.sleep(for: .seconds(1))
            }
            try? await Task.sleep(for: .seconds(1))
            model.showWalkthrough = true
            defaults.set(true, forKey: doneKey)
            defaults.set(build, forKey: buildKey)
        } else if defaults.string(forKey: buildKey) != build {
            model.showWhatsNew = true
            defaults.set(build, forKey: buildKey)
        }
    }

    @MainActor
    private static func decided(_ model: PlannerModel) -> Bool {
        #if os(iOS)
        if model.followLocation, model.location.status == .notDetermined { return false }
        if model.hopAlerts || model.alerts.rainAlerts, model.alerts.permission == .notDetermined { return false }
        if model.countBands, CBManager.authorization == .notDetermined { return false }
        #endif
        return true
    }
}
