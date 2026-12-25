import AppKit
import Network
// Finds the Apple TV app as the iPhone app does and sends it a silhouette with the iPhone app's own code.
setvbuf(stdout, nil, _IOLBF, 0)
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])), remove = CommandLine.arguments.count > 2
let sender = MainActor.assumeIsolated { StampSender() }
let b = NWBrowser(for: .bonjour(type: "_parkwait._tcp", domain: nil), using: .tcp)
b.stateUpdateHandler = { print("browser \($0)") }
b.browseResultsChangedHandler = { r, _ in print("found \(r.map { "\($0.endpoint)" })"); Task { @MainActor in sender.found(r.map(\.endpoint)) } }
b.start(queue: .main)
Task { @MainActor in
    if remove { sender.remove() } else { await sender.use(data) }
    for _ in 0..<25 { try? await Task.sleep(nanoseconds: 1_000_000_000); print(sender.note ?? "no word", sender.problem, sender.picture?.count ?? 0) ; if let n = sender.note, n.hasPrefix("On the") || n.hasPrefix("Off the") { break } }
    exit(0)
}
dispatchMain()
