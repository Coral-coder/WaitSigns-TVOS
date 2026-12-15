import Foundation

/// One ride worth knowing about in the next hour, from the home server's ride model and your walk to it.
struct RidePick: Identifiable, Equatable {
    enum Kind: String {
        /// Far shorter than usual by the time you'd walk there.
        case shortNow
        /// Expected to drop: come back in N minutes.
        case dropsSoon
        /// Far longer than usual right now (often a stop or a crowd let out).
        case longNow
        /// Often stops around now.
        case mayStop

        var order: Int {
            switch self {
            case .shortNow: return 0
            case .dropsSoon: return 1
            case .longNow: return 2
            case .mayStop: return 3
            }
        }

        var symbol: String {
            switch self {
            case .shortNow: return "sparkles"
            case .dropsSoon: return "arrow.down.right.circle.fill"
            case .longNow: return "exclamationmark.triangle.fill"
            case .mayStop: return "pause.circle.fill"
            }
        }
    }

    let id: String
    let name: String
    let kind: Kind
    /// Posted now.
    let now: Double
    /// Predicted when you'd get there (now without a location).
    let arrive: Double
    /// Predicted at the best time (the drop), or `arrive`.
    let then: Double
    let usual: Double?
    let walk: Double?
    let comeBackIn: Int?
    let stopLikely: Bool
    /// A short pick to do instead of a long or not-yet one.
    var instead: String?

    /// Minutes under usual (short now) or saved by waiting (drops soon).
    var saving: Double {
        switch kind {
        case .shortNow: return (usual ?? arrive) - arrive
        case .dropsSoon: return arrive - then
        default: return 0
        }
    }

    var title: String {
        switch kind {
        case .shortNow:
            return walk == nil ? "Shorter than usual now" : "Shorter than usual when you get there"
        case .dropsSoon:
            return "Come back in \(comeBackIn ?? 0) min"
        case .longNow:
            return "Longer than usual right now"
        case .mayStop:
            return "Often stops around now"
        }
    }

    var detail: String {
        func m(_ v: Double) -> String { "\(Int((v / 5).rounded()) * 5)" }
        var parts: [String] = []
        switch kind {
        case .shortNow:
            parts.append("About \(m(arrive)) min")
            if let u = usual { parts.append("usual \(m(u))") }
        case .dropsSoon:
            parts.append("\(m(now)) now, about \(m(then)) then")
        case .longNow:
            parts.append("\(m(now)) min")
            if let u = usual { parts.append("usual \(m(u))") }
        case .mayStop:
            parts.append("\(m(now)) min now")
        }
        if let w = walk { parts.append("\(max(1, Int(w.rounded()))) min walk") }
        if let i = instead, kind == .longNow || kind == .dropsSoon { parts.append("Go to \(i) instead") }
        return parts.joined(separator: ", ")
    }

    var watch: WatchPayload.Pick {
        WatchPayload.Pick(id: id, name: name, kind: kind.rawValue, title: title, detail: detail,
                          minutes: Int(((kind == .dropsSoon ? then : arrive) / 5).rounded()) * 5)
    }
}
