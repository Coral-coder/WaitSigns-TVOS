import SwiftUI

/// One page of the rotating sign.
enum SignSlide: Identifiable, Equatable {
    case welcome
    case waits(parkId: String, page: Int, pages: Int)
    case greetings(parkId: String, page: Int, pages: Int)
    case hours
    case countdown
    case photo(String)

    var id: String {
        switch self {
        case .welcome: return "welcome"
        case .waits(let p, let i, _): return "waits-\(p)-\(i)"
        case .greetings(let p, let i, _): return "greet-\(p)-\(i)"
        case .hours: return "hours"
        case .countdown: return "countdown"
        case .photo(let n): return "photo-\(n)"
        }
    }

    var screen: SignScreen {
        switch self {
        case .welcome: return .welcome
        case .waits: return .waits
        case .greetings: return .greetings
        case .hours: return .hours
        case .countdown: return .countdown
        case .photo: return .photos
        }
    }
}

/// The full-screen sign that steps through its screens on a timer.
/// Left/right on the remote steps by hand, play/pause holds the current screen, Menu opens the menu.
struct SignView: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var paused = false
    @State private var photoCursor = 0
    @FocusState private var focused: Bool

    static let perPage = 9

    var body: some View {
        let slides = buildSlides()
        ZStack {
            Theme.background
            if slides.isEmpty {
                EmptyNote(text: "Pick some screens from your phone")
            } else {
                let slide = slides[min(index, slides.count - 1)]
                content(for: slide)
                    .id(slide.id)
                    .transition(.opacity)
            }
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
        .focusable()
        .focused($focused)
        .onAppear { focused = true }
        .onMoveCommand { dir in
            switch dir {
            case .left: step(-1, count: slides.count)
            case .right: step(1, count: slides.count)
            default: break
            }
        }
        .onPlayPauseCommand { paused.toggle() }
        .onExitCommand { model.route = .menu }
        .task(id: TimerKey(paused: paused, seconds: model.settings.secondsPerScreen, index: index)) {
            guard !paused else { return }
            try? await Task.sleep(nanoseconds: UInt64(model.settings.secondsPerScreen * 1_000_000_000))
            guard !Task.isCancelled else { return }
            step(1, count: buildSlides().count)
        }
        .onChange(of: model.jumpRequest?.stamp) { _, _ in
            guard let screen = model.jumpRequest?.screen,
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

    private func step(_ by: Int, count: Int) {
        guard count > 0 else { return }
        let next = (index + by + count) % count
        if by > 0, next == 0 { photoCursor += 1 }
        index = next
    }

    @ViewBuilder
    private func content(for slide: SignSlide) -> some View {
        let s = model.settings
        switch slide {
        case .welcome:
            WelcomeSlide(settings: s, boards: model.parks.boards)
        case .waits(let id, let page, let pages):
            if let b = board(id) {
                WaitsSlide(board: b, rides: pageOf(rides(b), page), page: page, pages: pages, use24: s.use24Hour)
            }
        case .greetings(let id, let page, let pages):
            if let b = board(id) {
                GreetingsSlide(board: b, rides: pageOf(greetings(b), page), page: page, pages: pages)
            }
        case .hours:
            HoursSlide(boards: model.parks.boards, use24: s.use24Hour)
        case .countdown:
            if let d = s.countdownDate {
                CountdownSlide(title: s.countdownTitle, target: d)
            }
        case .photo(let name):
            PhotoSlide(url: model.media.photoURL(name))
        }
    }

    private func board(_ id: String) -> ParkBoard? {
        model.parks.boards.first { $0.id == id }
    }

    private func rides(_ b: ParkBoard) -> [RideWait] {
        var list = b.rides
        if model.settings.hideClosed {
            list = list.filter { $0.status == .operating }
        }
        if model.settings.sortByWait {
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
        let s = model.settings
        var out: [SignSlide] = []
        for screen in s.screens {
            switch screen {
            case .welcome:
                out.append(.welcome)
            case .waits:
                for b in model.parks.boards {
                    let n = pages(rides(b).count)
                    for p in 0..<n { out.append(.waits(parkId: b.id, page: p, pages: n)) }
                }
            case .greetings:
                for b in model.parks.boards {
                    let list = greetings(b)
                    guard !list.isEmpty else { continue }
                    let n = pages(list.count)
                    for p in 0..<n { out.append(.greetings(parkId: b.id, page: p, pages: n)) }
                }
            case .hours:
                if !model.parks.boards.isEmpty { out.append(.hours) }
            case .countdown:
                if let d = s.countdownDate, d.timeIntervalSinceNow > -86_400 { out.append(.countdown) }
            case .photos:
                let photos = model.media.photos
                if !photos.isEmpty { out.append(.photo(photos[photoCursor % photos.count])) }
            }
        }
        return out
    }
}
