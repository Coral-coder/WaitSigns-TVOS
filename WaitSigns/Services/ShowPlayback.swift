import AVFoundation
import Foundation
import Observation

/// Plays one recorded show and sends its band cues to the transmitter in step with the video.
@MainActor
@Observable
final class ShowPlayback {
    let player: AVPlayer
    let show: ShowItem
    private(set) var cueCount = 0
    private(set) var cuesSent = 0
    private(set) var cueProblem: String?

    private var cursor: CueCursor?
    private var observer: Any?
    private weak var transmitter: TransmitterLink?

    init(show: ShowItem, transmitter: TransmitterLink) {
        self.show = show
        self.transmitter = transmitter
        let url = show.videoFile.map { MediaStore.showsDir.appendingPathComponent($0) }
        player = AVPlayer(url: url ?? URL(fileURLWithPath: "/dev/null"))
        player.actionAtItemEnd = .pause

        if let cueName = show.cueFile {
            let cueURL = MediaStore.showsDir.appendingPathComponent(cueName)
            if let data = try? Data(contentsOf: cueURL) {
                let built = CueBuilder.build(fromCSV: data)
                cueCount = built.cues.count
                if built.cues.isEmpty {
                    cueProblem = "The capture log has no packets"
                } else {
                    cursor = CueCursor(cues: built.cues, offset: show.cueOffset)
                }
            } else {
                cueProblem = "The capture log is missing on this Apple TV"
            }
        }
    }

    func start() {
        if cursor != nil, observer == nil {
            let interval = CMTime(value: 1, timescale: 20) // every 50 ms
            observer = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                MainActor.assumeIsolated { self?.tick(time) }
            }
        }
        player.play()
    }

    func stop() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    private func tick(_ time: CMTime) {
        guard player.rate != 0, time.isNumeric, var c = cursor else { return }
        let cue = c.advance(to: time.seconds)
        cursor = c
        guard let cue, let transmitter else { return }
        if transmitter.send(hex: cue.hex, durationMs: cue.durationMs) { cuesSent += 1 }
    }
}
