import SwiftUI

// MARK: - Welcome

struct WelcomeSlide: View {
    let settings: AppSettings
    let boards: [ParkBoard]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 28) {
                Spacer()
                Text(settings.guestName.isEmpty ? "Welcome" : "Welcome, \(settings.guestName)")
                    .font(.system(size: 96, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.gold)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                Text(ClockText.time(ctx.date, use24: settings.use24Hour))
                    .font(.system(size: 170, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text(ctx.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.system(size: 40, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.dim)
                if let line = nextOpening(now: ctx.date) {
                    Text(line)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.teal)
                        .padding(.top, 10)
                }
                Spacer()
            }
            .padding(80)
        }
    }

    /// "Magic Kingdom opens at 9:00 AM" for the soonest park opening still ahead today.
    private func nextOpening(now: Date) -> String? {
        let upcoming = boards.compactMap { b -> (ParkBoard, Date)? in
            guard let open = b.mainHours?.opening, open > now else { return nil }
            return (b, open)
        }.min { $0.1 < $1.1 }
        guard let up = upcoming else { return nil }
        return "\(up.0.name) opens at \(ClockText.time(up.1, tz: up.0.timeZone, use24: settings.use24Hour))"
    }
}

// MARK: - Ride waits

struct WaitsSlide: View {
    let board: ParkBoard
    let rides: [RideWait]
    let page: Int
    let pages: Int
    let use24: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SignHeader(title: board.name, subtitle: subtitle)
            if rides.isEmpty {
                EmptyNote(text: board.error ?? "No ride times reported right now")
            } else {
                if SignTest.variant == 4 {
                    Grid(horizontalSpacing: 26, verticalSpacing: 26) {
                        ForEach(Array(stride(from: 0, to: rides.count, by: 3)), id: \.self) { i in
                            GridRow {
                                ForEach(rides[i..<min(i + 3, rides.count)]) { RideTile(ride: $0).frame(maxWidth: .infinity) }
                            }
                        }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 26), count: 3), spacing: 26) {
                        ForEach(rides) { RideTile(ride: $0) }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(ClockText.ago(board.liveUpdated) ?? "")
                .font(.system(size: 22, design: .rounded))
                .foregroundStyle(Theme.dim)
        }
        .padding(70)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let h = board.mainHours, let o = h.opening, let c = h.closing {
            parts.append("\(ClockText.time(o, tz: board.timeZone, use24: use24)) – \(ClockText.time(c, tz: board.timeZone, use24: use24))")
        }
        if pages > 1 { parts.append("\(page + 1) of \(pages)") }
        return parts.joined(separator: "   ")
    }
}

struct RideTile: View {
    let ride: RideWait

    var body: some View {
        HStack(spacing: 20) {
            badge
                .frame(width: 150, height: 110)
            VStack(alignment: .leading, spacing: 6) {
                Text(ride.name)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let note = ride.note {
                    Text(note).font(.system(size: 22, design: .rounded)).foregroundStyle(Theme.dim).lineLimit(1)
                } else if let sr = ride.singleRider, ride.status == .operating {
                    Text("Single rider \(sr) min").font(.system(size: 22, design: .rounded)).foregroundStyle(Theme.dim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 26).fill(Theme.card.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.line, lineWidth: 2))
    }

    @ViewBuilder private var badge: some View {
        if ride.status == .operating, let w = ride.wait {
            VStack(spacing: 0) {
                Text("\(w)").font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                Text("min").font(.system(size: 22, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(Theme.deep)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 20).fill(Theme.waitColor(w)))
        } else {
            Text(ride.status == .operating ? "Open" : ride.status.label)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(ride.status == .operating ? Theme.teal : Theme.dim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 3))
        }
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 36, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, minHeight: 300)
    }
}

// MARK: - Character greetings

struct GreetingsSlide: View {
    let board: ParkBoard
    let rides: [RideWait]
    let page: Int
    let pages: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SignHeader(title: "Meet characters", subtitle: board.name + (pages > 1 ? "   \(page + 1) of \(pages)" : ""))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 26), count: 3), spacing: 26) {
                ForEach(rides) { RideTile(ride: $0) }
            }
            Spacer(minLength: 0)
        }
        .padding(70)
    }
}

// MARK: - Park hours

struct HoursSlide: View {
    let boards: [ParkBoard]
    let use24: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SignHeader(title: "Today in the parks", subtitle: Date().formatted(.dateTime.weekday(.wide).month().day()))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 30), GridItem(.flexible(), spacing: 30)], spacing: 30) {
                ForEach(boards) { b in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(b.name).font(.system(size: 36, weight: .bold, design: .rounded)).foregroundStyle(Theme.gold)
                        if b.hoursToday.isEmpty {
                            Text(b.error ?? "No hours listed today").font(.system(size: 26, design: .rounded)).foregroundStyle(Theme.dim)
                        }
                        ForEach(b.hoursToday) { h in
                            HStack {
                                Text(h.label).foregroundStyle(Theme.dim)
                                Spacer()
                                Text(span(h, tz: b.timeZone)).foregroundStyle(.white).monospacedDigit()
                            }
                            .font(.system(size: 26, weight: .medium, design: .rounded))
                        }
                        let shows = b.showsToday.prefix(3)
                        if !shows.isEmpty {
                            Text(shows.map { "\($0.name) \(ClockText.time($0.start, tz: b.timeZone, use24: use24))" }.joined(separator: " · "))
                                .font(.system(size: 22, design: .rounded))
                                .foregroundStyle(Theme.teal)
                                .lineLimit(2)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 26).fill(Theme.card.opacity(0.85)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(70)
    }

    private func span(_ h: ParkHoursEntry, tz: TimeZone) -> String {
        switch (h.opening, h.closing) {
        case let (o?, c?): return "\(ClockText.time(o, tz: tz, use24: use24)) – \(ClockText.time(c, tz: tz, use24: use24))"
        case let (o?, nil): return "from \(ClockText.time(o, tz: tz, use24: use24))"
        default: return ""
        }
    }
}

// MARK: - Countdown

struct CountdownSlide: View {
    let title: String
    let target: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(target.timeIntervalSince(ctx.date)))
            ZStack {
                FireworksView()
                VStack(spacing: 30) {
                    Text(title.isEmpty ? "Countdown" : title)
                        .font(.system(size: 80, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.gold)
                    if left == 0 {
                        Text("Today's the day!")
                            .font(.system(size: 120, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    } else {
                        HStack(spacing: 40) {
                            unit(left / 86_400, "days")
                            unit(left % 86_400 / 3_600, "hours")
                            unit(left % 3_600 / 60, "min")
                            unit(left % 60, "sec")
                        }
                    }
                }
            }
        }
    }

    private func unit(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text("\(n)").font(.system(size: 150, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(.white)
            Text(label).font(.system(size: 32, weight: .semibold, design: .rounded)).foregroundStyle(Theme.teal)
        }
        .frame(minWidth: 260)
    }
}

/// Fireworks drawn with Canvas: bursts that rise, open and fade, on a loop.
struct FireworksView: View {
    private let colors: [Color] = [Theme.gold, Theme.teal, Theme.rose, .white,
                                   Color(red: 0.6, green: 0.5, blue: 1.0), Color(red: 0.4, green: 1.0, blue: 0.5)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            Canvas { gc, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                gc.blendMode = .plusLighter
                for slot in 0..<6 {
                    let period = 3.2 + Double(slot) * 0.37
                    let cycle = floor((t + Double(slot) * 1.1) / period)
                    let local = (t + Double(slot) * 1.1) - cycle * period
                    var rng = SeededRandom(seed: UInt64(abs(Int(cycle))) &* 31 &+ UInt64(slot) &* 977)
                    let cx = size.width * (0.12 + rng.next() * 0.76)
                    let cy = size.height * (0.12 + rng.next() * 0.38)
                    let color = colors[Int(rng.next() * Double(colors.count)) % colors.count]
                    let rise = 0.8
                    if local < rise {
                        // Trail going up.
                        let p = local / rise
                        let y = size.height - (size.height - cy) * p
                        gc.fill(Path(ellipseIn: CGRect(x: cx - 3, y: y - 3, width: 6, height: 6)), with: .color(color.opacity(0.9)))
                        continue
                    }
                    let age = local - rise
                    let life = 2.0
                    guard age < life else { continue }
                    let fade = 1 - age / life
                    let radius = 40 + age * 210 * (1 - age / (life * 2.2))
                    let sparks = 28 + Int(rng.next() * 18)
                    for i in 0..<sparks {
                        let a = Double(i) / Double(sparks) * .pi * 2 + rng.next() * 0.2
                        let x = cx + cos(a) * radius
                        let y = cy + sin(a) * radius + age * age * 40
                        let r = 2.5 + 3 * fade
                        gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                with: .color(color.opacity(fade)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Photos

struct PhotoSlide: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: 40).opacity(0.5)
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            }
        }
        .clipped()
        .task(id: url) {
            let u = url
            image = await Task.detached { ImageLoader.loadScaled(u) }.value
        }
    }
}
