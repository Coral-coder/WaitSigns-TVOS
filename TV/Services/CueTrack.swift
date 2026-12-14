import Foundation

/// One moment in a show where the transmitter should put a packet on air.
struct BandCue: Codable, Equatable {
    /// Seconds from the start of the capture log (before the show's offset is applied).
    var at: Double
    var hex: String
    var durationMs: Int
}

/// Turns a Magic Maker capture log into band cues.
///
/// The log is the CSV that Magic Maker's iPhone app writes (SessionLog.swift): first column is
/// the time in milliseconds, second the packet hex. The 13-, 8- and 3-column layouts all start
/// with those two. Repeats of the same packet close together are one cue that stays on air for
/// as long as the run lasted; a long run is re-sent every ~11 s, because the ESP32 caps one
/// write at 12 s.
enum CueBuilder {
    /// Two sightings of the same packet this close (ms) count as one run.
    static let runGapMs: Int64 = 1_500
    /// How long a run's packet stays on air past its last sighting (ms).
    static let tailMs: Int64 = 400
    static let minMs = 300
    static let maxMs = 12_000
    static let resendEveryMs: Int64 = 11_000

    struct Result {
        var cues: [BandCue]
        var rows: Int
    }

    static func build(fromCSV data: Data) -> Result {
        var rows: [(Int64, String)] = []
        let text = String(decoding: data, as: UTF8.self)
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
            let cols = raw.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
            guard cols.count >= 2, let t = Int64(cols[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let hex = TransmitterLink.canonicalHex(String(cols[1]))
            guard hex.count >= 6 else { continue }
            rows.append((t, hex))
        }
        rows.sort { $0.0 < $1.0 }
        guard let first = rows.first?.0 else { return Result(cues: [], rows: 0) }

        // Open run per packet: (start, last seen).
        var open: [String: (Int64, Int64)] = [:]
        var cues: [BandCue] = []

        func close(_ hex: String, _ run: (Int64, Int64)) {
            let start = run.0, end = run.1 + tailMs
            var t = start
            while t < end {
                let len = min(end - t, Int64(maxMs))
                let ms = max(minMs, Int(len))
                cues.append(BandCue(at: Double(t - first) / 1000, hex: hex, durationMs: ms))
                t += resendEveryMs
            }
        }

        for (t, hex) in rows {
            if let run = open[hex] {
                if t - run.1 <= runGapMs {
                    open[hex] = (run.0, t)
                    continue
                }
                close(hex, run)
            }
            open[hex] = (t, t)
        }
        for (hex, run) in open { close(hex, run) }
        cues.sort { $0.at < $1.at }
        return Result(cues: cues, rows: rows.count)
    }
}

/// Finds which cue is due as a show plays, so the player fires each cue once and, after a seek,
/// picks up from the new position without replaying everything it skipped.
struct CueCursor {
    let cues: [BandCue]
    /// Seconds added to each cue's time (positive = later in the video).
    var offset: Double
    private(set) var next = 0
    private var lastTime: Double = -1

    init(cues: [BandCue], offset: Double) {
        self.cues = cues
        self.offset = offset
    }

    /// Index of the first cue at or after `time`.
    private func firstIndex(atOrAfter time: Double) -> Int {
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].at + offset < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The newest cue that came due since the last call, if any. A jump (seek, or a gap over two
    /// seconds) skips ahead instead of firing what was jumped over.
    mutating func advance(to time: Double) -> BandCue? {
        defer { lastTime = time }
        if lastTime < 0 || time < lastTime || time - lastTime > 2 {
            next = firstIndex(atOrAfter: time)
            // Still on air from just before the jump? Fire it so the bands match the picture.
            if next > 0 {
                let prev = cues[next - 1]
                let endsAt = prev.at + offset + Double(prev.durationMs) / 1000
                if endsAt > time + 0.3 {
                    let left = Int((endsAt - time) * 1000)
                    return BandCue(at: prev.at, hex: prev.hex, durationMs: max(CueBuilder.minMs, left))
                }
            }
            return nil
        }
        var due: BandCue?
        while next < cues.count, cues[next].at + offset <= time {
            due = cues[next]
            next += 1
        }
        return due
    }
}
