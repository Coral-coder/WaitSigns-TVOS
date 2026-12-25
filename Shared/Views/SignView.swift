import SwiftUI

/// One page of the rotating sign.
enum SignSlide: Identifiable, Equatable {
    case welcome
    case waits(parkId: String, page: Int, pages: Int)
    case greetings(parkId: String, page: Int, pages: Int)
    case map(parkId: String)
    case hours
    case countdown
    case photo(String)
    #if os(tvOS)
    /// Thanksgiving Day through December 31, on Apple TV only.
    case yuleLog
    #endif

    var id: String {
        switch self {
        case .welcome: return "welcome"
        case .waits(let p, let i, _): return "waits-\(p)-\(i)"
        case .greetings(let p, let i, _): return "greet-\(p)-\(i)"
        case .map(let p): return "map-\(p)"
        case .hours: return "hours"
        case .countdown: return "countdown"
        case .photo(let n): return "photo-\(n)"
        #if os(tvOS)
        case .yuleLog: return "yule-log"
        #endif
        }
    }

    /// The kind of screen in the settings; nil for the yule log, which no setting names.
    var screen: SignScreen? {
        switch self {
        case .welcome: return .welcome
        case .waits: return .waits
        case .greetings: return .greetings
        case .map: return .map
        case .hours: return .hours
        case .countdown: return .countdown
        case .photo: return .photos
        #if os(tvOS)
        case .yuleLog: return nil
        #endif
        }
    }
}

/// Whatever runs the sign: the Apple TV app, or the sign tab on iPhone, iPad and Mac.
@MainActor
protocol SignHost: AnyObject {
    var signSettings: AppSettings { get }
    var parks: ParksService { get }
    var signPhotos: [String] { get }
    func signPhotoURL(_ name: String) -> URL
    var jumpRequest: (screen: SignScreen, stamp: Int)? { get }
    func signExit()
    #if os(tvOS)
    /// True all December on this Apple TV: the Christmas look.
    var christmas: Bool { get }
    /// True from Thanksgiving Day through December 31 on this Apple TV: the yule log takes its turns.
    var yuleLog: Bool { get }
    #endif
}

/// The sign at its designed size (1920 x 1080), scaled to fit any screen or window.
struct ScaledSignView: View {
    let host: any SignHost

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 1920, geo.size.height / 1080)
            SignView(host: host)
                .frame(width: 1920, height: 1080)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Theme.background)
    }
}

/// The full-screen sign that steps through its screens on a timer.
/// On Apple TV, left/right on the remote steps by hand, play/pause holds the current screen and
/// Menu opens the menu. On iPhone and iPad a tap steps and a long press holds.
struct SignView: View {
    let host: any SignHost
    @State private var index = SignTest.firstIndex
    @State private var paused = false
    @State private var photoCursor = 0
    @FocusState private var focused: Bool

    static let perPage = 9

    var body: some View {
        let slides = buildSlides()
        ZStack {
            Theme.background
                .id(look)
            if slides.isEmpty {
                EmptyNote(text: "Pick some screens from your phone")
            } else {
                let slide = slides[min(index, slides.count - 1)]
                content(for: slide)
                    .padding(.top, host.signSettings.streamers ? 56 : 0)
                    .padding(.bottom, host.signSettings.ticker ? 48 : 0)
                    .id(look + slide.id)
                    .transition(.opacity)
            }
            if host.signSettings.streamers {
                #if os(tvOS)
                if host.christmas {
                    VStack { Garland().frame(height: 150); Spacer() }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                } else {
                    VStack { Streamers().frame(height: 150); Spacer() }
                        .allowsHitTesting(false)
                }
                #else
                VStack { Streamers().frame(height: 150); Spacer() }
                    .allowsHitTesting(false)
                #endif
            }
            if host.signSettings.ticker {
                VStack { Spacer(); TickerBar(boards: host.parks.boards, use24: host.signSettings.use24Hour) }
                    .id(look)
                    .allowsHitTesting(false)
            }
            #if os(tvOS)
            // Over everything, edge to edge.
            if !slides.isEmpty {
                let at = min(index, slides.count - 1)
                let on = slides[at] == .yuleLog
                // Lit one screen early, so it is already burning when its turn comes.
                if on || slides[(at + 1) % slides.count] == .yuleLog {
                    HearthView(watched: on)
                        .opacity(on ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }
            #endif
            if paused {
                VStack {
                    HStack {
                        Spacer()
                        Label("Held", systemImage: "pause.fill")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.dim)
                            .padding(30)
                    }
                    Spacer()
                }
            }
        }
        #if os(tvOS)
        .focusable()
        .focused($focused)
        .onAppear { focused = true }
        .onMoveCommand { dir in
            switch dir {
            case .left: step(-1, count: slides.count)
            case .right: step(1, count: slides.count)
            default: if slides.indices.contains(index), slides[index] == .yuleLog { FireHand.shared.move(dir) }
            }
        }
        .onPlayPauseCommand { paused.toggle() }
        .onExitCommand { host.signExit() }
        #else
        .contentShape(Rectangle())
        .onTapGesture { step(1, count: slides.count) }
        .onLongPressGesture { paused.toggle() }
        #endif
        .task(id: TimerKey(paused: paused, seconds: host.signSettings.secondsPerScreen, index: index)) {
            guard !paused else { return }
            try? await Task.sleep(nanoseconds: UInt64(host.signSettings.secondsPerScreen * 1_000_000_000))
            guard !Task.isCancelled else { return }
            #if os(tvOS)
            while let log = logToHold(buildSlides()) {
                if log != index {
                    index = log
                    return  // The new screen starts its own timer.
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
            }
            #endif
            step(1, count: buildSlides().count)
        }
        .onChange(of: host.jumpRequest?.stamp) { _, _ in
            guard let screen = host.jumpRequest?.screen,
                  let i = buildSlides().firstIndex(where: { $0.screen == screen }) else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = i }
        }
        .animation(.easeInOut(duration: 0.8), value: index)
    }

    private struct TimerKey: Equatable {
        var paused: Bool
        var seconds: Double
        var index: Int
    }

    /// Changes when the Christmas look goes on or off, so everything on the sign is drawn again.
    private var look: String {
        #if os(tvOS)
        return host.christmas ? "christmas-" : ""
        #else
        return ""
        #endif
    }

    #if os(tvOS)
    /// Where the yule log is while every park on the sign has closed: the sign goes there and stays. The
    /// remote and the phone can still bring up another screen, which has its turn before the log is back.
    private func logToHold(_ slides: [SignSlide]) -> Int? {
        guard host.yuleLog, Christmas.allParksClosed(host.parks.boards) else { return nil }
        return slides.firstIndex(of: .yuleLog)
    }
    #endif

    private func step(_ by: Int, count: Int) {
        guard count > 0 else { return }
        let next = (index + by + count) % count
        if by > 0, next == 0 { photoCursor += 1 }
        index = next
    }

    @ViewBuilder
    private func content(for slide: SignSlide) -> some View {
        let s = host.signSettings
        switch slide {
        case .welcome:
            WelcomeSlide(settings: s, boards: host.parks.boards)
        case .waits(let id, let page, let pages):
            if let b = board(id) {
                WaitsSlide(board: b, rides: pageOf(rides(b), page), page: page, pages: pages, use24: s.use24Hour)
            }
        case .greetings(let id, let page, let pages):
            if let b = board(id) {
                GreetingsSlide(board: b, rides: pageOf(greetings(b), page), page: page, pages: pages)
            }
        case .map(let id):
            if let b = board(id) {
                MapSlide(board: b, places: host.parks.places)
            }
        case .hours:
            HoursSlide(boards: host.parks.boards, use24: s.use24Hour)
        case .countdown:
            if let d = s.countdownDate {
                CountdownSlide(title: s.countdownTitle, target: d)
            }
        case .photo(let name):
            PhotoSlide(url: host.signPhotoURL(name))
        #if os(tvOS)
        case .yuleLog:
            Color.clear  // Drawn over the whole sign instead; see body.
        #endif
        }
    }

    private func board(_ id: String) -> ParkBoard? {
        host.parks.boards.first { $0.id == id }
    }

    private func rides(_ b: ParkBoard) -> [RideWait] {
        var list = b.rides
        if host.signSettings.hideClosed {
            list = list.filter { $0.status == .operating }
        }
        if host.signSettings.sortByWait {
            list.sort { a, b in
                let wa = a.status == .operating ? (a.wait ?? -1) : -2
                let wb = b.status == .operating ? (b.wait ?? -1) : -2
                return wa != wb ? wa > wb : a.name < b.name
            }
        } else {
            list.sort { $0.name < $1.name }
        }
        return list
    }

    private func greetings(_ b: ParkBoard) -> [RideWait] {
        b.greetings.filter { $0.status == .operating }.sorted { ($0.wait ?? 0) > ($1.wait ?? 0) }
    }

    private func pageOf(_ list: [RideWait], _ page: Int) -> [RideWait] {
        let start = page * Self.perPage
        guard start < list.count else { return [] }
        return Array(list[start..<min(start + Self.perPage, list.count)])
    }

    private func pages(_ count: Int) -> Int { max(1, (count + Self.perPage - 1) / Self.perPage) }

    private func buildSlides() -> [SignSlide] {
        let s = host.signSettings
        var out: [SignSlide] = []
        for screen in s.screens {
            switch screen {
            case .welcome:
                out.append(.welcome)
            case .waits:
                for b in host.parks.boards {
                    let n = pages(rides(b).count)
                    for p in 0..<n { out.append(.waits(parkId: b.id, page: p, pages: n)) }
                }
            case .greetings:
                for b in host.parks.boards {
                    let list = greetings(b)
                    guard !list.isEmpty else { continue }
                    let n = pages(list.count)
                    for p in 0..<n { out.append(.greetings(parkId: b.id, page: p, pages: n)) }
                }
            case .map:
                for b in host.parks.boards where MapSlide.placedRides(b, host.parks.places) >= 5 {
                    out.append(.map(parkId: b.id))
                }
            case .hours:
                if !host.parks.boards.isEmpty { out.append(.hours) }
            case .countdown:
                if let d = s.countdownDate, d.timeIntervalSinceNow > -86_400 { out.append(.countdown) }
            case .photos:
                let photos = host.signPhotos
                if !photos.isEmpty { out.append(.photo(photos[photoCursor % photos.count])) }
            }
        }
        #if os(tvOS)
        if host.yuleLog { out.append(.yuleLog) }
        #endif
        return out
    }
}

/// Test hook for the simulator screen check (a launch argument); 0 on a real install.
enum SignTest {
    static var firstIndex: Int { UserDefaults.standard.integer(forKey: "signFirst") }
}
