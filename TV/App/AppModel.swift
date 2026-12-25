import Foundation
import Observation

/// What fills the screen.
enum Route: Equatable {
    case sign
    case menu
    case show(UUID)
    case stream(UUID)
    case multiview
    /// The yule log, opened from the menu.
    case yuleLog
}

/// Holds every service and answers the phone page's requests.
@MainActor
@Observable
final class AppModel {
    let store = SettingsStore()
    let parks = ParksService()
    let media = MediaStore()
    let transmitter = TransmitterLink()
    let server = ControlServer()
    /// Waits recorded all day; iPhone, iPad and Mac copy them to learn from.
    let history = HistoryStore(place: .caches)

    var route: Route = .sign
    /// A one-line message shown on the menu (cleared after a while).
    var notice: String?
    /// Bumped when the phone asks the sign to jump to a screen.
    var jumpRequest: (screen: SignScreen, stamp: Int)?
    private var jumpCounter = 0
    private var started = false
    /// True all December on this Apple TV: the sign wears its Christmas look.
    private(set) var christmas = false
    /// True from Thanksgiving Day through December 31: the yule log is one of the sign's screens.
    private(set) var yuleLog = false

    init() { checkDate() }

    /// Puts the Christmas look on or takes it off by the TV's own date. No setting is touched.
    func checkDate() {
        let now = Date()
        let on = Christmas.lookIsOn(now)
        let log = Christmas.logIsOn(now)
        Palette.holiday = on ? Christmas.palette : nil
        if on != christmas { christmas = on }
        if log != yuleLog { yuleLog = log }
    }

    private func watchDate() {
        Task { [weak self] in
            while !Task.isCancelled {
                // Checked right at midnight, and every few seconds for a clock or time zone that is changed.
                let wait = min(10, max(0.2, Christmas.secondsToMidnight(from: Date()) + 0.05))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self else { return }
                self.checkDate()
            }
        }
    }

    var settings: AppSettings {
        get { store.settings }
        set {
            let parksChanged = newValue.parkIds != store.settings.parkIds
            store.settings = newValue
            if parksChanged { parks.start(chosen: newValue.parkIds) }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        watchDate()
        parks.onRefreshed = { [weak self] boards in self?.history.record(boards) }
        parks.start(chosen: settings.parkIds)
        if settings.autoConnectTransmitter { transmitter.connect() }
        server.start { [weak self] req in
            await self?.handle(req) ?? .error(503, "Not ready")
        }
        cleanIncoming()
    }

    /// Uploads that never finished (the app was closed mid-transfer).
    private func cleanIncoming() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: MediaStore.incomingDir.path)) ?? []
        for n in names { try? FileManager.default.removeItem(at: MediaStore.incomingDir.appendingPathComponent(n)) }
    }

    func jump(to screen: SignScreen) {
        jumpCounter += 1
        jumpRequest = (screen, jumpCounter)
        route = .sign
    }

    func newPin() {
        store.settings.pin = AppSettings.newPin()
    }

    // MARK: - Phone requests

    func handle(_ req: HTTPRequest) async -> HTTPResponse {
        if req.method == "GET", req.path == "/" || req.path == "/index.html" {
            return .html(ControlPage.html)
        }
        guard req.path.hasPrefix("/api/") else { return .error(404, "Not found") }
        // Recorded wait times are public park data; ParkWait on iPhone, iPad and Mac reads them
        // with no code so it can learn while the TV records.
        if req.method == "GET", req.path == "/api/history" {
            let since = req.query["since"] ?? "0000-00-00"
            return .jsonData(history.export(since: since))
        }
        // The silhouette for the yule log comes from Park Pulse on a phone on this network, with no code to type. The
        // header keeps a web page open on the network from sending one.
        if req.path == "/api/stamp", req.headers["x-park-pulse"] == "stamp" {
            switch req.method {
            case "GET": return .json(["id": YuleStamp.id])
            case "POST": return YuleStamp.keep(req.body) ? .json(["id": YuleStamp.id]) : .error(400, "Couldn't read the picture")
            case "DELETE": YuleStamp.remove(); return .json(["id": ""])
            default: return .error(404, "Not found")
            }
        }
        let pin = req.headers["x-pin"] ?? req.query["pin"] ?? ""
        guard pin == settings.pin else {
            if let f = req.bodyFile { try? FileManager.default.removeItem(at: f) }
            return .error(401, "Wrong code")
        }

        switch (req.method, req.path) {
        case ("GET", "/api/state"):
            return state()

        case ("POST", "/api/settings"):
            guard var s = try? SettingsStore.decoder.decode(AppSettings.self, from: req.body) else {
                return .error(400, "Couldn't read the settings")
            }
            s.pin = settings.pin
            let wasAuto = settings.autoConnectTransmitter
            settings = s
            if s.autoConnectTransmitter && !wasAuto { transmitter.connect() }
            return state()

        case ("POST", "/api/upload/photo"):
            guard let file = req.bodyFile else { return .error(400, "No file") }
            let name = req.query["name"] ?? "photo.jpg"
            guard media.addPhoto(from: file, originalName: name) != nil else {
                return .error(400, "Photos must be JPEG, PNG or HEIC")
            }
            return state()

        case ("POST", "/api/photo/delete"):
            media.deletePhoto(req.query["name"] ?? "")
            return state()

        case ("POST", "/api/show/new"):
            let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let name = ((body?["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let show = ShowItem(name: name.isEmpty ? "Show \(store.shows.count + 1)" : String(name.prefix(80)))
            store.shows.append(show)
            return .json(["id": show.id.uuidString])

        case ("POST", "/api/upload/video"):
            guard let file = req.bodyFile else { return .error(400, "No file") }
            guard let id = req.query["show"].flatMap(UUID.init(uuidString:)), let show = store.show(id) else {
                try? FileManager.default.removeItem(at: file)
                return .error(404, "No such show")
            }
            let ext = (req.query["ext"] ?? "mp4").lowercased()
            guard MediaStore.videoExtensions.contains(ext) else {
                try? FileManager.default.removeItem(at: file)
                return .error(400, "Videos must be MP4, MOV or M4V")
            }
            guard let placed = media.placeShowFile(from: file, showId: id, ext: ext, replacing: show.videoFile) else {
                return .error(500, "Couldn't save the video")
            }
            store.updateShow(id) { $0.videoFile = placed }
            return state()

        case ("POST", "/api/upload/cues"):
            guard let file = req.bodyFile else { return .error(400, "No file") }
            guard let id = req.query["show"].flatMap(UUID.init(uuidString:)), let show = store.show(id) else {
                try? FileManager.default.removeItem(at: file)
                return .error(404, "No such show")
            }
            let data = (try? Data(contentsOf: file)) ?? Data()
            let built = CueBuilder.build(fromCSV: data)
            guard !built.cues.isEmpty else {
                try? FileManager.default.removeItem(at: file)
                return .error(400, "No packets found in that capture log")
            }
            guard let placed = media.placeShowFile(from: file, showId: id, ext: "csv", replacing: show.cueFile) else {
                return .error(500, "Couldn't save the capture log")
            }
            store.updateShow(id) {
                $0.cueFile = placed
                $0.cueCount = built.cues.count
            }
            return state()

        case ("POST", "/api/show/update"):
            guard let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any],
                  let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)), store.show(id) != nil else {
                return .error(404, "No such show")
            }
            store.updateShow(id) { show in
                if let n = body["name"] as? String, !n.trimmingCharacters(in: .whitespaces).isEmpty {
                    show.name = String(n.prefix(80))
                }
                if let o = body["cueOffset"] as? Double { show.cueOffset = min(max(o, -600), 600) }
                if body["removeCues"] as? Bool == true, let f = show.cueFile {
                    try? FileManager.default.removeItem(at: MediaStore.showsDir.appendingPathComponent(f))
                    show.cueFile = nil
                    show.cueCount = 0
                }
            }
            return state()

        case ("POST", "/api/show/delete"):
            guard let id = req.query["id"].flatMap(UUID.init(uuidString:)), let show = store.show(id) else {
                return .error(404, "No such show")
            }
            if route == .show(id) { route = .menu }
            media.deleteShowFiles(show)
            store.shows.removeAll { $0.id == id }
            var s = settings
            s.multiview.removeAll { $0 == id }
            settings = s
            return state()

        case ("POST", "/api/show/play"):
            guard let id = req.query["id"].flatMap(UUID.init(uuidString:)), let show = store.show(id),
                  media.fileExists(show.videoFile) else {
                return .error(404, "That show has no video on this Apple TV")
            }
            route = .show(id)
            return state()

        case ("POST", "/api/stream/play"):
            guard let id = req.query["id"].flatMap(UUID.init(uuidString:)),
                  settings.streams.contains(where: { $0.id == id }) else {
                return .error(404, "No such stream")
            }
            route = .stream(id)
            return state()

        case ("POST", "/api/screen"):
            switch req.query["name"] ?? "" {
            case "sign": route = .sign
            case "menu": route = .menu
            case "multiview": route = .multiview
            case "yulelog": route = .yuleLog
            case let name:
                guard let screen = SignScreen(rawValue: name) else { return .error(400, "Unknown screen") }
                jump(to: screen)
            }
            return state()

        case ("POST", "/api/transmitter/connect"):
            transmitter.connect()
            return state()

        case ("POST", "/api/transmitter/forget"):
            transmitter.disconnect(forget: true)
            return state()

        case ("POST", "/api/transmitter/test"):
            let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let hex = (body?["hex"] as? String) ?? ""
            let ms = (body?["ms"] as? Int) ?? 3000
            guard TransmitterLink.canonicalHex(hex).count >= 6 else { return .error(400, "Enter a packet in hex") }
            guard transmitter.send(hex: hex, durationMs: ms) else { return .error(409, "Transmitter isn't linked") }
            return state()

        default:
            if let f = req.bodyFile { try? FileManager.default.removeItem(at: f) }
            return .error(404, "Not found")
        }
    }

    private func state() -> HTTPResponse {
        var out: [String: Any] = [:]
        if let data = try? SettingsStore.encoder.encode(settings),
           var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            obj.removeValue(forKey: "pin")
            out["settings"] = obj
        }
        if let data = try? SettingsStore.encoder.encode(store.shows),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            out["shows"] = arr
        }
        out["videoReady"] = store.shows.filter { media.fileExists($0.videoFile) }.map(\.id.uuidString)
        out["photos"] = media.photos
        out["parks"] = parks.allParks.map { ["id": $0.park.id, "name": $0.park.name, "destination": $0.destination] }
        out["defaultParks"] = parks.resolvedParkIds(from: [])
        out["transmitter"] = ["state": transmitter.state.label, "ready": transmitter.state.isReady]
        if let free = MediaStore.freeSpace() { out["freeBytes"] = free }
        switch route {
        case .sign: out["route"] = "sign"
        case .menu: out["route"] = "menu"
        case .multiview: out["route"] = "multiview"
        case .yuleLog: out["route"] = "yulelog"
        case .show(let id): out["route"] = "show"; out["playing"] = id.uuidString
        case .stream(let id): out["route"] = "stream"; out["playing"] = id.uuidString
        }
        return .json(out)
    }
}

extension AppModel: SignHost {
    var signSettings: AppSettings { settings }
    var signPhotos: [String] { media.photos }
    func signPhotoURL(_ name: String) -> URL { media.photoURL(name) }
    func signExit() { route = .menu }
}
