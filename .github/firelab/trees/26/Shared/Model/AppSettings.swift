import Foundation
import Observation

/// One of the screens the sign cycles through.
enum SignScreen: String, Codable, CaseIterable, Identifiable {
    case welcome, waits, greetings, map, hours, countdown, photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .waits: return "Ride waits"
        case .greetings: return "Character greetings"
        case .map: return "Park map"
        case .hours: return "Park hours"
        case .countdown: return "Countdown"
        case .photos: return "Photos"
        }
    }
}

/// A video stream link: HLS or a direct MP4/MOV address plays in the app; a YouTube link
/// opens in the YouTube app (tvOS has no way to show YouTube's player inside another app).
struct StreamLink: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var url: String

    var isYouTube: Bool { youTubeAppURL != nil }

    /// The link rewritten for the YouTube app (youtube://www.youtube.com/...), or nil when it
    /// isn't a YouTube link.
    var youTubeAppURL: URL? {
        guard let comps = URLComponents(string: url.trimmingCharacters(in: .whitespaces)),
              let host = comps.host?.lowercased() else { return nil }
        if host == "youtu.be" {
            let id = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !id.isEmpty else { return nil }
            return URL(string: "youtube://www.youtube.com/watch?v=\(id)")
        }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        var out = URLComponents()
        out.scheme = "youtube"
        out.host = "www.youtube.com"
        out.path = comps.path
        out.queryItems = comps.queryItems?.filter { $0.name == "v" }
        if out.queryItems?.isEmpty == true { out.queryItems = nil }
        return out.url
    }
}

/// A recorded show: a video uploaded to the TV, plus an optional Magic Maker capture log
/// that is replayed to the ESP32 transmitter in step with the video.
struct ShowItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// File name of the video in the shows folder.
    var videoFile: String?
    /// File name of the capture log (CSV) in the shows folder.
    var cueFile: String?
    /// Seconds added to every cue time; positive fires the bands later.
    var cueOffset: Double = 0
    /// Number of band cues built from the capture log.
    var cueCount: Int = 0
    var added: Date = Date()
}

struct AppSettings: Codable, Equatable {
    var guestName: String = ""
    /// Parks to show, ThemeParks.wiki park ids. Empty means every Walt Disney World park.
    var parkIds: [String] = []
    var countdownTitle: String = ""
    var countdownDate: Date?
    var screens: [SignScreen] = SignScreen.allCases
    var secondsPerScreen: Double = 15
    var sortByWait: Bool = true
    var hideClosed: Bool = false
    var use24Hour: Bool = false
    var streams: [StreamLink] = []
    /// Up to four ids (streams or shows) for multiview.
    var multiview: [UUID] = []
    var autoConnectTransmitter: Bool = true
    /// Streamers across the top of the sign.
    var streamers: Bool = true
    /// A moving line along the bottom with the shortest waits and next shows.
    var ticker: Bool = true
    /// Screens this copy has offered before, so new kinds of screen are switched on once after an update.
    var seenScreens: [String] = SignScreen.allCases.map(\.rawValue)
    /// Pairing code the phone page must send.
    var pin: String = AppSettings.newPin()

    static func newPin() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    init() {}

    enum CodingKeys: String, CodingKey {
        case guestName, parkIds, countdownTitle, countdownDate, screens, secondsPerScreen
        case sortByWait, hideClosed, use24Hour, streams, multiview, autoConnectTransmitter, pin
        case streamers, ticker, seenScreens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        guestName = try c.decodeIfPresent(String.self, forKey: .guestName) ?? d.guestName
        parkIds = try c.decodeIfPresent([String].self, forKey: .parkIds) ?? d.parkIds
        countdownTitle = try c.decodeIfPresent(String.self, forKey: .countdownTitle) ?? d.countdownTitle
        countdownDate = try c.decodeIfPresent(Date.self, forKey: .countdownDate)
        let rawScreens = try c.decodeIfPresent([String].self, forKey: .screens)
        screens = rawScreens.map { $0.compactMap(SignScreen.init(rawValue:)) } ?? d.screens
        secondsPerScreen = min(max(try c.decodeIfPresent(Double.self, forKey: .secondsPerScreen) ?? d.secondsPerScreen, 5), 300)
        sortByWait = try c.decodeIfPresent(Bool.self, forKey: .sortByWait) ?? d.sortByWait
        hideClosed = try c.decodeIfPresent(Bool.self, forKey: .hideClosed) ?? d.hideClosed
        use24Hour = try c.decodeIfPresent(Bool.self, forKey: .use24Hour) ?? d.use24Hour
        streams = try c.decodeIfPresent([StreamLink].self, forKey: .streams) ?? d.streams
        multiview = Array((try c.decodeIfPresent([UUID].self, forKey: .multiview) ?? d.multiview).prefix(4))
        autoConnectTransmitter = try c.decodeIfPresent(Bool.self, forKey: .autoConnectTransmitter) ?? d.autoConnectTransmitter
        let p = try c.decodeIfPresent(String.self, forKey: .pin) ?? ""
        pin = p.count == 4 && p.allSatisfy(\.isNumber) ? p : AppSettings.newPin()
        streamers = try c.decodeIfPresent(Bool.self, forKey: .streamers) ?? d.streamers
        ticker = try c.decodeIfPresent(Bool.self, forKey: .ticker) ?? d.ticker
        // Settings saved before a screen kind existed: switch the new kind on once, in its place.
        let seen = try c.decodeIfPresent([String].self, forKey: .seenScreens)
            ?? ["welcome", "waits", "greetings", "hours", "countdown", "photos"]
        let added = SignScreen.allCases.filter { !seen.contains($0.rawValue) && !screens.contains($0) }
        if !added.isEmpty {
            let keep = Set(screens + added)
            screens = SignScreen.allCases.filter { keep.contains($0) }
        }
        seenScreens = SignScreen.allCases.map(\.rawValue)
    }
}

/// Settings and the show list, kept in UserDefaults (tvOS keeps no other storage for sure).
@MainActor
@Observable
final class SettingsStore {
    var settings: AppSettings {
        didSet { if settings != oldValue { save() } }
    }
    var shows: [ShowItem] {
        didSet { saveShows() }
    }

    private let defaults = UserDefaults.standard
    private static let settingsKey = "settings.v1"
    private static let showsKey = "shows.v1"

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self), let date = ISODate.parse(s) { return date }
            if let n = try? c.decode(Double.self) { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unreadable date")
        }
        return d
    }()

    init() {
        if let data = defaults.data(forKey: Self.settingsKey),
           let s = try? Self.decoder.decode(AppSettings.self, from: data) {
            settings = s
        } else {
            settings = AppSettings()
        }
        if let data = defaults.data(forKey: Self.showsKey),
           let list = try? Self.decoder.decode([ShowItem].self, from: data) {
            shows = list
        } else {
            shows = []
        }
        if defaults.data(forKey: Self.settingsKey) == nil { save() }
    }

    private func save() {
        if let data = try? Self.encoder.encode(settings) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    private func saveShows() {
        if let data = try? Self.encoder.encode(shows) {
            defaults.set(data, forKey: Self.showsKey)
        }
    }

    func show(_ id: UUID) -> ShowItem? { shows.first { $0.id == id } }

    func updateShow(_ id: UUID, _ change: (inout ShowItem) -> Void) {
        guard let i = shows.firstIndex(where: { $0.id == id }) else { return }
        var item = shows[i]
        change(&item)
        shows[i] = item
    }
}

/// ISO 8601 dates with or without fractional seconds.
enum ISODate {
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let localMinute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    static func parse(_ s: String) -> Date? {
        if let d = plain.date(from: s) { return d }
        if let d = fractional.date(from: s) { return d }
        if let d = localMinute.date(from: s) { return d }
        if let d = dayOnly.date(from: s) { return d }
        return nil
    }
}
