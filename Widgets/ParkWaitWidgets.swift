import AppIntents
import SwiftUI
import WidgetKit

// Live waits for one park, read from ThemeParks.wiki each time the widget refreshes.

private enum API {
    static let base = URL(string: "https://api.themeparks.wiki/v1")!

    struct Destinations: Decodable {
        struct D: Decodable { let name: String; let parks: [P] }
        struct P: Decodable { let id: String; let name: String }
        let destinations: [D]
    }

    struct Live: Decodable {
        struct Item: Decodable {
            struct Queue: Decodable {
                struct W: Decodable { let waitTime: Int? }
                let STANDBY: W?
            }
            let id: String
            let name: String
            let entityType: String?
            let status: String?
            let queue: Queue?
        }
        let name: String?
        let liveData: [Item]?
    }

    static func get<T: Decodable>(_ path: String) async throws -> T {
        var r = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 15)
        r.setValue("ParkWait widget", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: r)
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func parks() async throws -> [ParkChoice] {
        let d: Destinations = try await get("destinations")
        return d.destinations.flatMap { dest in dest.parks.map { ParkChoice(id: $0.id, name: $0.name, destination: dest.name) } }
            .sorted { ($0.destination, $0.name) < ($1.destination, $1.name) }
    }
}

struct ParkChoice: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Park")
    static var defaultQuery = ParkChoiceQuery()
    let id: String
    let name: String
    let destination: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(destination)") }
}

struct ParkChoiceQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ParkChoice] {
        try await API.parks().filter { identifiers.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [ParkChoice] {
        let q = string.lowercased()
        return try await API.parks().filter { $0.name.lowercased().contains(q) || $0.destination.lowercased().contains(q) }
    }
    func suggestedEntities() async throws -> [ParkChoice] { try await API.parks() }
    func defaultResult() async -> ParkChoice? {
        try? await API.parks().first { $0.name.localizedCaseInsensitiveContains("Magic Kingdom") }
    }
}

struct ParkWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Park"
    static var description = IntentDescription("Live waits for a park.")
    @Parameter(title: "Park") var park: ParkChoice?
}

struct RideLine: Identifiable, Hashable {
    let id: String
    let name: String
    let wait: Int
}

struct WaitsEntry: TimelineEntry {
    let date: Date
    let park: String
    let rides: [RideLine]
    let open: Int
    let error: String?

    var average: Int? {
        rides.count >= 3 ? rides.map(\.wait).reduce(0, +) / rides.count : nil
    }

    static let empty = WaitsEntry(date: .now, park: "Park Pulse", rides: [], open: 0, error: nil)
}

struct WaitsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WaitsEntry { .empty }

    func snapshot(for configuration: ParkWidgetIntent, in context: Context) async -> WaitsEntry {
        await load(configuration)
    }

    func timeline(for configuration: ParkWidgetIntent, in context: Context) async -> Timeline<WaitsEntry> {
        let e = await load(configuration)
        return Timeline(entries: [e], policy: .after(Date().addingTimeInterval(15 * 60)))
    }

    private func load(_ c: ParkWidgetIntent) async -> WaitsEntry {
        var choice = c.park
        if choice == nil { choice = await ParkChoiceQuery().defaultResult() }
        guard let park = choice else {
            return WaitsEntry(date: .now, park: "Park Pulse", rides: [], open: 0, error: "Can't reach live waits")
        }
        do {
            let live: API.Live = try await API.get("entity/\(park.id)/live")
            let items = (live.liveData ?? []).filter { $0.entityType == "ATTRACTION" }
            let rides = items.compactMap { i -> RideLine? in
                guard i.status == "OPERATING", let w = i.queue?.STANDBY?.waitTime else { return nil }
                return RideLine(id: i.id, name: i.name, wait: w)
            }
            let open = items.filter { $0.status == "OPERATING" }.count
            return WaitsEntry(date: .now, park: park.name, rides: rides.sorted { $0.wait < $1.wait }, open: open, error: nil)
        } catch {
            return WaitsEntry(date: .now, park: park.name, rides: [], open: 0, error: "Can't reach live waits")
        }
    }
}

private func color(_ m: Int) -> Color {
    switch m {
    case ..<20: return Color(red: 0.25, green: 0.84, blue: 0.78)
    case ..<45: return Color(red: 1.0, green: 0.78, blue: 0.34)
    case ..<75: return Color(red: 1.0, green: 0.6, blue: 0.3)
    default: return Color(red: 1.0, green: 0.45, blue: 0.52)
    }
}

private let night = Color(red: 0.04, green: 0.07, blue: 0.19)
private let gold = Color(red: 1.0, green: 0.78, blue: 0.34)

struct WaitsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WaitsEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(min(entry.average ?? 0, 120)), in: 0...120) {
                Text("min")
            } currentValueLabel: {
                Text(entry.average.map(String.init) ?? "–")
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.park).font(.headline).lineLimit(1)
                if let a = entry.average { Text("Average \(a) min") } else { Text(entry.error ?? "No waits posted") }
                if let r = entry.rides.first { Text("\(r.name) \(r.wait)").lineLimit(1) }
            }
        case .accessoryInline:
            Text(entry.average.map { "\(entry.park) \($0) min avg" } ?? entry.park)
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.park).font(.caption.weight(.bold)).foregroundStyle(gold).lineLimit(2)
                Spacer(minLength: 0)
                if let a = entry.average {
                    Text("\(a)").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(color(a))
                    Text("min average, \(entry.open) open").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(entry.error ?? "No waits posted").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            let count = family == .systemLarge ? 11 : 4
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.park).font(.headline).foregroundStyle(gold).lineLimit(1)
                    Spacer()
                    if let a = entry.average { Text("avg \(a)").font(.caption.weight(.semibold)).foregroundStyle(color(a)) }
                }
                if entry.rides.isEmpty {
                    Spacer()
                    Text(entry.error ?? "No waits posted right now").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text("Shortest now").font(.caption2).foregroundStyle(.secondary)
                    ForEach(entry.rides.prefix(count)) { r in
                        HStack {
                            Text(r.name).font(.subheadline).lineLimit(1)
                            Spacer()
                            Text("\(r.wait)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(color(r.wait))
                        }
                    }
                    Spacer(minLength: 0)
                }
                Text(entry.date, style: .time).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct ParkWaitsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ParkWaits", intent: ParkWidgetIntent.self, provider: WaitsProvider()) { entry in
            WaitsWidgetView(entry: entry)
                .containerBackground(for: .widget) { night }
        }
        .configurationDisplayName("Park waits")
        .description("Live average and shortest waits for a park.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct ParkWaitWidgetBundle: WidgetBundle {
    var body: some Widget { ParkWaitsWidget() }
}
