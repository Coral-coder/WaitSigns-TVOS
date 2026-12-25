import Foundation
import Observation

/// Rain in the next couple of hours at each park, from Open-Meteo (free, no key).
@MainActor
@Observable
final class WeatherService {
    struct RainOutlook: Equatable {
        /// First 15-minute block with rain, if any in the next two hours.
        var rainStarts: Date?
        /// Total rain expected in the next two hours, millimetres.
        var millimetres: Double
        /// Highest chance of rain in the next two hours, percent.
        var chance: Int
        var fetched: Date
    }

    /// What it's like at the park right now.
    struct Current: Equatable {
        /// Degrees Celsius; shown in the device's own units.
        var celsius: Double
        /// WMO weather code as Open-Meteo reports it.
        var code: Int

        var temperature: Measurement<UnitTemperature> { Measurement(value: celsius, unit: .celsius) }

        var symbol: String {
            switch code {
            case 0: return "sun.max.fill"
            case 1, 2: return "cloud.sun.fill"
            case 3: return "cloud.fill"
            case 45, 48: return "cloud.fog.fill"
            case 51...57: return "cloud.drizzle.fill"
            case 61...67, 80...82: return "cloud.rain.fill"
            case 71...77, 85, 86: return "cloud.snow.fill"
            case 95...99: return "cloud.bolt.rain.fill"
            default: return "thermometer.medium"
            }
        }

        var words: String {
            switch code {
            case 0: return "Clear"
            case 1: return "Mostly clear"
            case 2: return "Partly cloudy"
            case 3: return "Cloudy"
            case 45, 48: return "Fog"
            case 51...57: return "Drizzle"
            case 61...67: return "Rain"
            case 80...82: return "Showers"
            case 71...77, 85, 86: return "Snow"
            case 95...99: return "Thunderstorms"
            default: return ""
            }
        }
    }

    private(set) var outlook: [String: RainOutlook] = [:]
    private(set) var current: [String: Current] = [:]
    private(set) var lastError: String?

    private struct Response: Decodable {
        struct Block: Decodable {
            let time: [String]?
            let precipitation: [Double?]?
            let precipitation_probability: [Int?]?
        }
        struct Now: Decodable {
            let temperature_2m: Double?
            let weather_code: Int?
        }
        let utc_offset_seconds: Int?
        let current: Now?
        let minutely_15: Block?
        let hourly: Block?
    }

    func refresh(parks: [String: GeoPoint]) async {
        for (id, p) in parks {
            if let o = outlook[id], Date().timeIntervalSince(o.fetched) < 15 * 60 { continue }
            var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            c.queryItems = [
                .init(name: "latitude", value: String(format: "%.4f", p.latitude)),
                .init(name: "longitude", value: String(format: "%.4f", p.longitude)),
                .init(name: "minutely_15", value: "precipitation"),
                .init(name: "hourly", value: "precipitation_probability"),
                .init(name: "current", value: "temperature_2m,weather_code"),
                .init(name: "forecast_days", value: "2"),
                .init(name: "timezone", value: "GMT")
            ]
            do {
                let (data, _) = try await URLSession.shared.data(from: c.url!)
                let r = try JSONDecoder().decode(Response.self, from: data)
                outlook[id] = Self.read(r)
                if let t = r.current?.temperature_2m, let code = r.current?.weather_code {
                    current[id] = Current(celsius: t, code: code)
                }
                lastError = nil
            } catch {
                lastError = "Couldn't get the weather (\(error.localizedDescription))"
            }
        }
    }

    private static func parse(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f.date(from: s)
    }

    private static func read(_ r: Response) -> RainOutlook {
        let now = Date()
        let end = now.addingTimeInterval(2 * 3600)
        var mm = 0.0
        var starts: Date?
        if let m = r.minutely_15, let t = m.time, let p = m.precipitation {
            for (i, ts) in t.enumerated() where i < p.count {
                guard let d = parse(ts), d.addingTimeInterval(15 * 60) > now, d < end, let v = p[i] else { continue }
                mm += v
                if v >= 0.2, starts == nil { starts = max(d, now) }
            }
        }
        var chance = 0
        if let h = r.hourly, let t = h.time, let p = h.precipitation_probability {
            for (i, ts) in t.enumerated() where i < p.count {
                guard let d = parse(ts), d.addingTimeInterval(3600) > now, d < end, let v = p[i] else { continue }
                chance = max(chance, v)
            }
        }
        return RainOutlook(rainStarts: starts, millimetres: mm, chance: chance, fetched: now)
    }
}
