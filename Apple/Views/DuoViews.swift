import SwiftUI

// iPhone Duo (iOS 27.1 SDK): the open inner display puts the map beside the waits, and a
// half-open Duo shows the sign above the fold with the shortest waits below it.

/// Now tab. On an iPhone whose screen is wide (the open iPhone Duo), the park map sits beside the waits.
struct NowTab: View {
    #if os(iOS)
    @Environment(PlannerModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width
    #endif

    var body: some View {
        #if os(iOS)
        if #available(iOS 27.1, *), model.isDuo, width == .regular {
            ArrangementView {
                NowView()
            } secondary: {
                ParkMapView()
            }
            .arrangementViewStyle(.split)
        } else {
            NowView()
        }
        #else
        NowView()
        #endif
    }
}

/// The sign. When the screen has a fold in it (a half-open iPhone Duo), the sign keeps to one side
/// of the fold and the shortest waits fill the other, so nothing is drawn across the crease.
struct FoldAwareSign: View {
    let host: PlannerModel

    var body: some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            GeometryReader { geo in
                let bounds = CGRect(origin: .zero, size: geo.size)
                let fold = geo.reservedRegions(kind: .division)
                    .first { $0.isActive && $0.frame.intersects(bounds) }?.frame
                if let fold, let parts = Self.sides(of: bounds, around: fold) {
                    ZStack(alignment: .topLeading) {
                        ScaledSignView(host: host)
                            .frame(width: parts.0.width, height: parts.0.height)
                            .offset(x: parts.0.minX, y: parts.0.minY)
                        ShortWaitsBoard()
                            .frame(width: parts.1.width, height: parts.1.height)
                            .offset(x: parts.1.minX, y: parts.1.minY)
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                } else {
                    ScaledSignView(host: host)
                }
            }
        } else {
            ScaledSignView(host: host)
        }
        #else
        ScaledSignView(host: host)
        #endif
    }

    /// The two parts of `bounds` on either side of the fold: the sign's first (top, or leading),
    /// the list's second. Nil when the fold leaves no usable room on one side.
    static func sides(of bounds: CGRect, around fold: CGRect) -> (CGRect, CGRect)? {
        let f = fold.intersection(bounds)
        if f.width >= f.height {
            // A fold across the screen: top and bottom.
            let top = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: f.minY - bounds.minY)
            let bottom = CGRect(x: bounds.minX, y: f.maxY, width: bounds.width, height: bounds.maxY - f.maxY)
            guard top.height > 120, bottom.height > 120 else { return nil }
            return (top, bottom)
        } else {
            // A fold down the screen: left and right.
            let left = CGRect(x: bounds.minX, y: bounds.minY, width: f.minX - bounds.minX, height: bounds.height)
            let right = CGRect(x: f.maxX, y: bounds.minY, width: bounds.maxX - f.maxX, height: bounds.height)
            guard left.width > 120, right.width > 120 else { return nil }
            return (left, right)
        }
    }
}

/// The shortest live waits in the chosen park, large enough to read from across a table.
struct ShortWaitsBoard: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        let rides = (model.currentBoard?.rides ?? [])
            .filter { $0.status == .operating && $0.wait != nil }
            .sorted { ($0.wait ?? 0) < ($1.wait ?? 0) }
        VStack(alignment: .leading, spacing: 10) {
            Text("Shortest waits now")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.gold)
            if rides.isEmpty {
                Text(model.currentBoard == nil ? "Getting live waits" : "No posted waits right now")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            ForEach(rides.prefix(8)) { r in
                HStack {
                    Text(r.name).font(.title3.weight(.semibold)).lineLimit(1)
                    Spacer()
                    WaitBadge(ride: r)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.night)
    }
}

/// Whether this device is an iPhone Duo. The iOS 27.1 SDK reports a fold as a "division" region,
/// open or not; no other iPhone, iPad, Mac or Apple TV has one. Once seen it's kept for this device model,
/// so the closed outer screen counts too.
enum DuoDevice {
    static var machine: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
    static var key: String { "device.hasFold.\(machine)" }
    static var seen: Bool { UserDefaults.standard.bool(forKey: key) }
    static func mark() { UserDefaults.standard.set(true, forKey: key) }
}

#if os(iOS)
extension View {
    /// Looks for a fold in the screen and marks the device as an iPhone Duo when it finds one.
    func findDuo(_ model: PlannerModel) -> some View {
        background {
            GeometryReader { g in
                Color.clear
                    .onAppear { check(g, model) }
                    .onChange(of: g.size) { check(g, model) }
            }
        }
    }

    private func check(_ g: GeometryProxy, _ model: PlannerModel) {
        guard !model.isDuo, UIDevice.current.userInterfaceIdiom == .phone else { return }
        if #available(iOS 27.1, *), !g.reservedRegions(kind: .division, options: .includeInactive).isEmpty {
            DuoDevice.mark()
            model.isDuo = true
        }
    }

    /// Opening an iPhone Duo part way switches to the Sign tab, when that's turned on in Settings.
    @ViewBuilder
    func signWhenHalfOpen(_ on: Bool, tab: Binding<Int>) -> some View {
        if #available(iOS 27.1, *) {
            onHingeChange(isEnabled: on) { old, new in
                if new.hinge?.status == .partiallyOpen, old.hinge?.status != .partiallyOpen {
                    tab.wrappedValue = 4
                }
            }
        } else {
            self
        }
    }
}
#endif
