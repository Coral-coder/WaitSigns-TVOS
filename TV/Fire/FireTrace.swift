import Foundation
import QuartzCore

/// How getting the fire up is going, step by step, for the bar and the pop-up that tell of it when it lags or can't be done. Nothing
/// of it shows otherwise, and it never leaves the Apple TV.
final class FireTrace: @unchecked Sendable {
    static let shared = FireTrace()
    private struct Step { let name: String; let began: Double; var took: Double? }
    private let lock = NSLock()
    private var steps: [Step] = [], faults: [String] = []
    private var slow: String?, dead = false

    /// Does `work`, one of the steps, and keeps how long it took.
    func doing<R>(_ name: String, _ work: () throws -> R) rethrows -> R {
        let began = CACurrentMediaTime()
        lock.withLock { steps.removeAll { $0.name == name }; steps.append(Step(name: name, began: began)) }
        defer { lock.withLock { if let i = steps.lastIndex(where: { $0.name == name }) { steps[i].took = CACurrentMediaTime() - began } } }
        return try work()
    }

    func wrong(_ what: String, _ error: Error) {
        let e = error as NSError
        NSLog("Yule log: %@: %@", what, "\(error)")
        let line = e.domain.contains("Unfit") ? e.localizedDescription : "\(e.localizedDescription) (\(e.domain) \(e.code))"
        lock.withLock { faults = Array((faults.filter { $0 != line } + [line]).suffix(3)) }
    }

    /// What the fire that is burning lags at; nil when it keeps up.
    func lagging(_ how: String?) { lock.withLock { slow = how } }
    func gaveUp(_ yes: Bool) { lock.withLock { dead = yes; if yes { slow = nil } } }
    var isDead: Bool { lock.withLock { dead } }
    var lag: String? { lock.withLock { slow } }

    /// What is being done this moment, and for how long.
    var now: String? {
        lock.withLock {
            let on = steps.filter { $0.took == nil }
            guard !on.isEmpty else { return nil }
            return on.map { "\($0.name) \(Int(CACurrentMediaTime() - $0.began)) s" }.joined(separator: ", ")
        }
    }

    /// All there is to tell, for the pop-up: what went wrong, then the steps that took the longest.
    var report: String {
        let (f, s) = lock.withLock { (faults, steps) }
        let long = s.sorted { ($0.took ?? 1e9) > ($1.took ?? 1e9) }.prefix(5).map { step in
            step.took.map { String(format: "%@ %.1f s", step.name, $0) } ?? "\(step.name) not finished"
        }
        return Self.box + "\n\n" + (f.isEmpty ? ["No error was given."] : f).joined(separator: "\n") + "\n\n" + long.joined(separator: ", ")
    }

    /// Which Apple TV this is, and what it runs.
    static let box: String = {
        var n = 0
        sysctlbyname("hw.machine", nil, &n, nil, 0)
        var c = [CChar](repeating: 0, count: max(1, n))
        sysctlbyname("hw.machine", &c, &n, nil, 0)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(String(cString: c)), tvOS \(v.majorVersion).\(v.minorVersion), build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")"
    }()
}
