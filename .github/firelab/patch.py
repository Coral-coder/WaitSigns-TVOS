# CHECK BRANCH ONLY: notes what the graphics chip says of every frame, jumps the fire ahead (SKIPTO seconds) and drops the detail (DROP seconds)
import sys
p=sys.argv[1]; s=open(p).read()
r=p.replace("FireScreen","FireRenderer"); t=open(r).read()
for a in ["var weight = 1.0, plainFrame","var round = 0, row","var lastBox","var area =","var coarse","var popCount","var rising:"]: assert t.count("private "+a)==1,a; t=t.replace("private "+a,a)
t=t.replace("""    /// Everywhere something has moved""","""    var labSays: String { "reckoned \\(Int(reckoned * 1e6)) us, weight \\(weight), plain \\(Int(plainFrame * 1e6)) us, line \\(Int(lineCost * 1e6)) us, round \\(round) row \\(row) of \\(area), box \\(String(describing: lastBox)), pops \\(popCount), busy \\(isBusy), coarse \\(coarse)" }
    /// Everywhere something has moved""",1)
q="""        e.setBlendColor(red: 0, green: 0, blue: 0, alpha: 1 / Float(max(0, look) + 1))
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
"""
assert t.count(q)==1; t=t.replace(q,q+"""        if Slower.on > 1, drawnAt > -1e8 { for _ in 1..<Slower.on { e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) } }
""")+"""
enum Slower { nonisolated(unsafe) static var on = 1 }
"""
open(r,"w").write(t)
def sub(a,b):
    global s
    assert s.count(a)==1,(s.count(a),a); s=s.replace(a,b)
sub("""        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
""","""        let n = drawn, ft = show.time, how = fire.labSays
        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
            Lab.shared.frame(n, ft, c, how)
""")
sub("""        if drawn == 120 {""","""        _ = Unmanaged.passRetained(Canary()).autorelease()
        if drawn % 300 == 0 { Lab.shared.say("left over from \\(drawn) frames: \\(Canary.alive)"); Lab.shared.say(String(format: "frame %d fire %.0f s level %d size %.0f logs %d broke %d moving %.2f busy %d strength %.2f gpu mem %d MB", drawn, show.time, level, layer.drawableSize.width, show.pile.logs.count, show.pile.logs.filter { $0.broke }.count, show.pile.moving, fire.isBusy ? 1 : 0, fire.strength, fire.device.currentAllocatedSize >> 20)) }
        if let k = Lab.env("SKIPTO"), show.time > 40, show.time < k { while show.time < k { show.advance(1.0 / 60, speed: 1); show.cues.removeAll() }; Lab.shared.say("skipped to \\(show.time)") }
        if drawn == 120 {""")
sub("""        if !fire.isBusy, pace.isBehind(gpu: cost.gpu, gap: dt, want: want), level < FireDetail.all.count - 1 {""","""        let forced = Lab.env("DROP").map { Double(drawn) / 30 > $0 * Double(Lab.drops + 1) } ?? false
        if !fire.isBusy, forced || (Lab.env("DROP") == nil && Lab.env("STAY") == nil && pace.isBehind(gpu: cost.gpu, gap: dt, want: want)), level < FireDetail.all.count - 1 {
            Lab.drops += 1; Lab.shared.say("detail \\(level) to \\(level + 1) at frame \\(drawn)")""")
sub("""        for m in asked {""","""        var thrown: [Move] = []
        if let k = Lab.env("TOSS"), able, !fire.isRising, show.time > (Lab.env("SKIPTO") ?? 0), at - Lab.tossed > k { Lab.tossed = at; thrown.append(.toss(0.6)); Lab.shared.say("thrown at \\(show.time)") }
        for m in asked + thrown {""")
s+="""
final class Canary: NSObject {
    nonisolated(unsafe) static var alive = 0
    override init() { super.init(); Canary.alive += 1 }
    deinit { Canary.alive -= 1 }
}
final class Lab: @unchecked Sendable {
    static let shared = Lab()
    nonisolated(unsafe) static var drops = 0, tossed = 0.0
    static func env(_ n: String) -> Double? { ProcessInfo.processInfo.environment[n].flatMap(Double.init) }
    private let lock = NSLock(), file = fopen("/tmp/yule-lab.txt", "a")
    private var bad = 0, n = 0, most = 0.0
    func say(_ t: String) { lock.withLock { fputs("\\(Date()) \\(t)\\n", file); fflush(file) } }
    func frame(_ i: Int, _ ft: Double, _ c: MTLCommandBuffer, _ how: String) {
        let g = c.gpuEndTime - c.gpuStartTime
        if c.status != .completed || c.error != nil { bad += 1; if bad < 40 || bad % 500 == 0 { say("BAD \\(bad) frame \\(i) fire \\(ft) status \\(c.status.rawValue) \\(String(describing: c.error))") } }
        if g > 0.060 { say(String(format: "SLOW %.0f ms frame %d fire %.0f s: ", g * 1000, i, ft) + how) }
        most = max(most, g); n += 1
        if n % 300 == 0 { say(String(format: "slowest of 300: %.0f ms", most * 1000)); most = 0 }
    }
}
"""
open(p,"w").write(s)
