import AVFoundation

/// The fire's voice. The crackles are one recording made in code by Art/Fire/crackle.py, cut into single pops; each is
/// played at the moment its pop is seen, allowing for how long the sound takes to come out. Under them is the soft roar
/// of the flames, made as it goes and as loud as the flames are big.
///
/// It is the kind of sound that plays along with other apps: it never stops, pauses or quietens her music.
final class FireSound: @unchecked Sendable {
    private var mixer = FireMixer()
    private var engine: AVAudioEngine?
    /// One line for every fire there is, so one that is going out can't take the sound from one just lit.
    private static let work = DispatchQueue(label: "yule-log-sound")
    nonisolated(unsafe) private static var playing = 0
    private var work: DispatchQueue { Self.work }
    private var wanted = false, ended = false
    private let guardLock = NSLock()
    private var late = 0.1
    /// How strongly the flames burnt when they were last asked; to begin with, about as one log does.
    private var strength: Float = 0.15
    private var watchers: [NSObjectProtocol] = []

    /// Seconds from handing sound over to hearing it.
    var delay: Double { guardLock.withLock { late } }

    func start() {
        work.async { [self] in
            guard !wanted, !ended else { return }
            wanted = true
            Self.playing += 1
            open()
            guard watchers.isEmpty else { return }
            // Set up again after the TV's sound goes elsewhere (headphones, a speaker, another app's call).
            for n in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.interruptionNotification] {
                watchers.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    work.asyncAfter(deadline: .now() + 0.3) { [self] in if wanted { shut(); open() } }
                })
            }
        }
    }

    /// Stops it, for good if this fire has left the screen: nothing can start it again after that.
    func stop(forGood: Bool = false) {
        work.async { [self] in
            if forGood { ended = true }
            guard wanted else { return }
            wanted = false
            Self.playing -= 1
            for w in watchers { NotificationCenter.default.removeObserver(w) }
            watchers = []
            // Fades out rather than stopping dead.
            mixer.close()
            work.asyncAfter(deadline: .now() + 0.12) { [self] in
                guard !wanted else { return }
                shut()
                guard Self.playing == 0 else { return }
                // Back to how the app was, for its own videos.
                let s = AVAudioSession.sharedInstance()
                try? s.setActive(false)
                try? s.setCategory(.soloAmbient)
            }
        }
    }

    /// Plays `cue` so that it is heard at `at`, seconds on the clock CACurrentMediaTime reads.
    func play(_ cue: Cue, at: Double) { guardLock.withLock { mixer }.add(cue, at: at) }
    func roar(_ strength: Float) { guardLock.withLock { self.strength = strength; return mixer }.roar(strength) }

    private func shut() {
        engine?.stop()
        engine = nil
    }

    private func open() {
        shut()
        let session = AVAudioSession.sharedInstance()
        do {
            // Ambient sound mixes with whatever else is playing and never takes over.
            try session.setCategory(.ambient)
            try session.setActive(true)
            guard let wav = Bundle.main.url(forResource: "crackle", withExtension: "wav"),
                  let index = Bundle.main.url(forResource: "crackle", withExtension: "json"),
                  let format = AVAudioFormat(standardFormatWithSampleRate: FireMixer.rate, channels: 2) else { return }
            let m = FireMixer()
            try m.load(wav: Data(contentsOf: wav), index: Data(contentsOf: index))
            m.roar(guardLock.withLock { mixer = m; return strength })
            let e = AVAudioEngine()
            let wait = session.outputLatency
            let node = AVAudioSourceNode(format: format) { [weak self] _, stamp, frames, list in
                let n = Int(frames)
                let out = UnsafeMutableAudioBufferListPointer(list)
                guard out.count >= 2, let l = out[0].mData?.assumingMemoryBound(to: Float.self), let r = out[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
                let at = stamp.pointee.mFlags.contains(.hostTimeValid) ? AVAudioTime.seconds(forHostTime: stamp.pointee.mHostTime) : now
                let heard = at + wait
                m.mix(l, r, n, heard: heard)
                if let self, guardLock.try() {
                    late = min(2.5, max(0.02, heard - now + Double(n) / FireMixer.rate))
                    guardLock.unlock()
                }
                return noErr
            }
            e.attach(node)
            e.connect(node, to: e.mainMixerNode, format: format)
            try e.start()
            engine = e
        } catch {
            // No sound to be had: the fire burns on without it.
            engine = nil
        }
    }
}
