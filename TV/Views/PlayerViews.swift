import AVKit
import SwiftUI

/// Full-screen recorded show, with its band cues sent to the transmitter as it plays.
struct ShowPlayerView: View {
    @Environment(AppModel.self) private var model
    let showId: UUID
    @State private var playback: ShowPlayback?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let playback {
                VideoPlayer(player: playback.player)
                    .ignoresSafeArea()
                if playback.cueCount > 0 || playback.cueProblem != nil {
                    BandBadge(text: badgeText(playback), good: model.transmitter.state.isReady && playback.cueProblem == nil)
                        .padding(50)
                }
            } else {
                EmptyNote(text: "That show isn't on this Apple TV")
            }
        }
        .onAppear(perform: begin)
        .onDisappear { playback?.stop() }
        .onExitCommand { model.route = .menu }
    }

    private func badgeText(_ p: ShowPlayback) -> String {
        if let problem = p.cueProblem { return problem }
        if !model.transmitter.state.isReady { return "Bands: transmitter not linked" }
        return "Bands: \(p.cuesSent) of \(p.cueCount) cues"
    }

    private func begin() {
        guard playback == nil, let show = model.store.show(showId), model.media.fileExists(show.videoFile) else { return }
        let p = ShowPlayback(show: show, transmitter: model.transmitter)
        playback = p
        p.start()
    }
}

struct BandBadge: View {
    let text: String
    let good: Bool
    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold, design: .rounded))
            .foregroundStyle(good ? Theme.teal : Theme.gold)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(Capsule().fill(.black.opacity(0.55)))
    }
}

/// Full-screen stream from a link added on the phone page.
struct StreamPlayerView: View {
    @Environment(AppModel.self) private var model
    let streamId: UUID
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player).ignoresSafeArea()
            } else {
                EmptyNote(text: "That stream was removed")
            }
        }
        .onAppear {
            guard player == nil,
                  let link = model.settings.streams.first(where: { $0.id == streamId }) else { return }
            if let yt = link.youTubeAppURL {
                // Hand YouTube links to the YouTube app, then come back to the menu here.
                model.route = .menu
                UIApplication.shared.open(yt) { ok in
                    if !ok { model.notice = "Couldn't open YouTube. Is the YouTube app installed on this Apple TV?" }
                }
                return
            }
            guard let url = URL(string: link.url) else { return }
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
        .onDisappear { player?.pause() }
        .onExitCommand { model.route = .menu }
    }
}

/// Up to four streams or shows at once. The highlighted one plays its sound.
struct MultiviewView: View {
    @Environment(AppModel.self) private var model
    @State private var players: [(id: UUID, name: String, player: AVPlayer)] = []
    @State private var audio = 0
    @FocusState private var focus: Int?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if players.isEmpty {
                EmptyNote(text: "Pick up to four streams or shows on your phone")
            } else {
                let cols = players.count == 1 ? 1 : 2
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
                    ForEach(Array(players.enumerated()), id: \.element.id) { i, item in
                        Button {
                            setAudio(i)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                PlayerLayerView(player: item.player)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                Text(item.name + (i == audio ? "  •  sound" : ""))
                                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                                    .padding(10)
                                    .background(.black.opacity(0.5))
                            }
                        }
                        .buttonStyle(.card)
                        .focused($focus, equals: i)
                    }
                }
                .padding(20)
            }
        }
        .onAppear(perform: build)
        .onDisappear { players.forEach { $0.player.pause() } }
        .onChange(of: focus) { _, new in if let new { setAudio(new) } }
        .onExitCommand { model.route = .menu }
    }

    private func setAudio(_ i: Int) {
        audio = i
        for (n, p) in players.enumerated() { p.player.isMuted = n != i }
    }

    private func build() {
        guard players.isEmpty else { return }
        var list: [(UUID, String, AVPlayer)] = []
        for id in model.settings.multiview.prefix(4) {
            if let s = model.settings.streams.first(where: { $0.id == id }), !s.isYouTube, let url = URL(string: s.url) {
                list.append((id, s.name, AVPlayer(url: url)))
            } else if let show = model.store.show(id), let file = show.videoFile, model.media.fileExists(file) {
                let p = AVPlayer(url: MediaStore.showsDir.appendingPathComponent(file))
                p.actionAtItemEnd = .none
                list.append((id, show.name, p))
            }
        }
        players = list.map { (id: $0.0, name: $0.1, player: $0.2) }
        for p in players { p.player.play() }
        setAudio(0)
    }
}

/// A bare video surface (no controls), for multiview cells.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}
