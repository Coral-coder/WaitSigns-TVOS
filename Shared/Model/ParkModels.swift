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
    /// The park's own wait forecast, on the attractions that have one.
    let forecast: [ForecastEntry]?
    /// Walk-up wait at a restaurant, by party size.
    let diningAvailability: [DiningEntry]?

    enum CodingKeys: String, CodingKey {
        case id, name, entityType, status, lastUpdated, queue, showtimes, operatingHours, forecast, diningAvailability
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
        forecast = (try? c.decodeIfPresent([Lossy<ForecastEntry>].self, forKey: .forecast))??.compactMap(\.value)
        diningAvailability = (try? c.decodeIfPresent([Lossy<DiningEntry>].self, forKey: .diningAvailability))??.compactMap(\.value)
    }
}

struct ForecastEntry: Decodable {
    let time: String?
    let waitTime: Double?
    let percentage: Double?
}

struct DiningEntry: Decodable {
    let waitTime: Double?
    let partySize: Int?
}

struct PriceInfo: Decodable, Hashable {
    let amount: Double?
    let currency: String?
    let formatted: String?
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
    let price: PriceInfo?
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
    let parentId: String?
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
    /// Standby minutes; nil when the park reports none. In the iPhone, iPad and Mac app this is the wait
    /// projected `projectedIn` minutes ahead when the home server's ride model has one.
    var wait: Int?
    let singleRider: Int?
    /// Boarding group / virtual queue text, when the ride uses one instead of standby.
    let note: String?
    /// The free return-time line (Lightning Lane Multi Pass at Disney parks), when the ride has one.
    var returnLane: ReturnWindow? = nil
    /// The paid return-time line (Lightning Lane Single Pass), when the ride has one.
    var paidLane: ReturnWindow? = nil
    /// The park's own forecast for the rest of the day, when it publishes one.
    var parkForecast: [ForecastPoint] = []
    /// The wait the park posts now, when `wait` holds a projection instead.
    var posted: Int? = nil
    /// Minutes ahead that `wait` is projected to; nil when `wait` is the posted wait.
    var projectedIn: Int? = nil

    /// Minutes added to `wait` because it's busier than usual around you (learned from your rides).
    var busyExtra: Int? = nil

    /// The wait the park posts right now.
    var postedWait: Int? { posted ?? wait }
}

/// A return-time window on a ride's skip-the-line queue.
struct ReturnWindow: Hashable {
    /// AVAILABLE, TEMP_FULL, FINISHED and so on, as the park reports it.
    let state: String
    let start: Date?
    let end: Date?
    /// Price text as the park lists it (paid lines only).
    let price: String?

    var isAvailable: Bool { state == "AVAILABLE" }

    var stateLabel: String {
        switch state {
        case "AVAILABLE": return "Available"
        case "TEMP_FULL": return "Full for now"
        case "FINISHED": return "Gone for today"
        default: return state.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

struct ForecastPoint: Hashable, Identifiable {
    var id: Date { at }
    let at: Date
    let minutes: Int
}

/// A place in a park, from its entity list: rides, shows, restaurants.
struct ParkPlace: Hashable, Identifiable {
    let id: String
    let parkId: String
    let name: String
    /// ATTRACTION, SHOW or RESTAURANT.
    let kind: String
    let point: GeoPoint
}

/// A restaurant's walk-up wait, when the park lists one.
struct DiningWait: Identifiable, Hashable {
    let id: String
    let name: String
    let status: RideStatus
    let wait: Int?
    let partySize: Int?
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
    var dining: [DiningWait] = []
    var liveUpdated: Date?
    var scheduleUpdated: Date?
    var error: String?

    var mainHours: ParkHoursEntry? {
        hoursToday.first { $0.type == "OPERATING" }
    }
}
