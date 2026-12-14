import Foundation

// Wire models for the ThemeParks.wiki API (https://api.themeparks.wiki/v1).
// Every field is optional where the API may leave it out, so one odd entry never drops a park.

struct DestinationsResponse: Decodable {
    let destinations: [Destination]
}

struct Destination: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let slug: String?
    let parks: [ParkRef]
}

struct ParkRef: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
}

struct LiveResponse: Decodable {
    let id: String?
    let name: String?
    let timezone: String?
    let liveData: [LiveItem]?

    enum CodingKeys: String, CodingKey { case id, name, timezone, liveData }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        timezone = try? c.decodeIfPresent(String.self, forKey: .timezone)
        let lossy = try c.decodeIfPresent([Lossy<LiveItem>].self, forKey: .liveData)
        liveData = lossy?.compactMap(\.value)
    }
}

/// Decodes an array element, or nil when that one element is unreadable.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct LiveItem: Decodable, Identifiable {
    let id: String
    let name: String
    let entityType: String?
    let status: String?
    let lastUpdated: String?
    let queue: LiveQueue?
    let showtimes: [TimeSpan]?
    let operatingHours: [TimeSpan]?

    enum CodingKeys: String, CodingKey {
        case id, name, entityType, status, lastUpdated, queue, showtimes, operatingHours
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        entityType = try? c.decodeIfPresent(String.self, forKey: .entityType)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        lastUpdated = try? c.decodeIfPresent(String.self, forKey: .lastUpdated)
        queue = try? c.decodeIfPresent(LiveQueue.self, forKey: .queue)
        showtimes = try? c.decodeIfPresent([TimeSpan].self, forKey: .showtimes)
        operatingHours = try? c.decodeIfPresent([TimeSpan].self, forKey: .operatingHours)
    }
}

struct LiveQueue: Decodable {
    let standby: WaitQueue?
    let singleRider: WaitQueue?
    let returnTime: ReturnQueue?
    let paidReturnTime: ReturnQueue?
    let boardingGroup: BoardingGroupQueue?

    enum CodingKeys: String, CodingKey {
        case standby = "STANDBY"
        case singleRider = "SINGLE_RIDER"
        case returnTime = "RETURN_TIME"
        case paidReturnTime = "PAID_RETURN_TIME"
        case boardingGroup = "BOARDING_GROUP"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        standby = try? c.decodeIfPresent(WaitQueue.self, forKey: .standby)
        singleRider = try? c.decodeIfPresent(WaitQueue.self, forKey: .singleRider)
        returnTime = try? c.decodeIfPresent(ReturnQueue.self, forKey: .returnTime)
        paidReturnTime = try? c.decodeIfPresent(ReturnQueue.self, forKey: .paidReturnTime)
        boardingGroup = try? c.decodeIfPresent(BoardingGroupQueue.self, forKey: .boardingGroup)
    }
}

struct WaitQueue: Decodable {
    let waitTime: Double?
}

struct ReturnQueue: Decodable {
    let state: String?
    let returnStart: String?
    let returnEnd: String?
}

struct BoardingGroupQueue: Decodable {
    let allocationStatus: String?
    let currentGroupStart: Double?
    let currentGroupEnd: Double?
    let estimatedWait: Double?
}

struct TimeSpan: Decodable, Hashable {
    let type: String?
    let startTime: String?
    let endTime: String?
}

struct ScheduleResponse: Decodable {
    let timezone: String?
    let schedule: [ScheduleEntry]?

    enum CodingKeys: String, CodingKey { case timezone, schedule }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timezone = try? c.decodeIfPresent(String.self, forKey: .timezone)
        let lossy = try c.decodeIfPresent([Lossy<ScheduleEntry>].self, forKey: .schedule)
        schedule = lossy?.compactMap(\.value)
    }
}

struct ScheduleEntry: Decodable, Hashable {
    let date: String
    let type: String
    let openingTime: String?
    let closingTime: String?
    let description: String?
}

struct ChildrenResponse: Decodable {
    let children: [ChildEntity]?

    enum CodingKeys: String, CodingKey { case children }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try c.decodeIfPresent([Lossy<ChildEntity>].self, forKey: .children)
        children = lossy?.compactMap(\.value)
    }
}

struct ChildEntity: Decodable {
    let id: String
    let name: String?
    let entityType: String?
    let location: ChildLocation?
}

struct ChildLocation: Decodable {
    let latitude: Double?
    let longitude: Double?
}

struct GeoPoint: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    /// Straight-line distance in meters.
    func distance(to o: GeoPoint) -> Double {
        let r = 6_371_000.0
        let p1 = latitude * .pi / 180, p2 = o.latitude * .pi / 180
        let dp = (o.latitude - latitude) * .pi / 180, dl = (o.longitude - longitude) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}

// MARK: - What the screens show

enum RideStatus: String {
    case operating = "OPERATING"
    case down = "DOWN"
    case closed = "CLOSED"
    case refurbishment = "REFURBISHMENT"
    case unknown

    init(_ raw: String?) {
        self = RideStatus(rawValue: raw ?? "") ?? .unknown
    }

    var label: String {
        switch self {
        case .operating: return "Open"
        case .down: return "Down"
        case .closed: return "Closed"
        case .refurbishment: return "Refurb"
        case .unknown: return "—"
        }
    }
}

struct RideWait: Identifiable, Hashable {
    let id: String
    let name: String
    let status: RideStatus
    /// Standby minutes; nil when the park reports none.
    let wait: Int?
    let singleRider: Int?
    /// Boarding group / virtual queue text, when the ride uses one instead of standby.
    let note: String?
}

struct ParkHoursEntry: Identifiable, Hashable {
    var id: String { "\(type)-\(opening?.timeIntervalSince1970 ?? 0)-\(label)" }
    let type: String
    let label: String
    let opening: Date?
    let closing: Date?
}

struct ShowTimeEntry: Identifiable, Hashable {
    var id: String { "\(name)-\(start.timeIntervalSince1970)" }
    let name: String
    let start: Date
}

/// Everything the sign shows for one park.
struct ParkBoard: Identifiable {
    let id: String
    let name: String
    let timeZone: TimeZone
    var rides: [RideWait] = []
    var greetings: [RideWait] = []
    var hoursToday: [ParkHoursEntry] = []
    var showsToday: [ShowTimeEntry] = []
    var liveUpdated: Date?
    var scheduleUpdated: Date?
    var error: String?

    var mainHours: ParkHoursEntry? {
        hoursToday.first { $0.type == "OPERATING" }
    }
}
