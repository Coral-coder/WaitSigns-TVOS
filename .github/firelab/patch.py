# CHECK BRANCH ONLY: notes what the graphics chip says of every frame, jumps the fire ahead (SKIPTO seconds) and drops the detail (DROP seconds)
import sys
p=sys.argv[1]; s=open(p).read()
def sub(a,b):
    global s
    assert s.count(a)==1,(s.count(a),a); s=s.replace(a,b)
sub("""        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
""","""        let n = drawn, ft = show.time
        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
            Lab.shared.frame(n, ft, c)
""")
sub("""        if drawn == 120 {""","""        if drawn % 300 == 0 { Lab.shared.say(String(format: "frame %d fire %.0f s level %d size %.0f logs %d broke %d moving %.2f busy %d strength %.2f drawable %ld gpu mem %d MB", drawn, show.time, level, layer.drawableSize.width, show.pile.logs.count, show.pile.logs.filter { $0.broke }.count, show.pile.moving, fire.isBusy ? 1 : 0, fire.strength, drawable.drawableID, fire.device.currentAllocatedSize >> 20)) }
        if let k = Lab.env("SKIPTO"), show.time > 40, show.time < k { while show.time < k { show.advance(1.0 / 60, speed: 1); show.cues.removeAll() }; Lab.shared.say("skipped to \\(show.time)") }
        if drawn == 120 {""")
sub("""        if !fire.isBusy, pace.isBehind(gpu: cost.gpu, gap: dt, want: want), level < FireDetail.all.count - 1 {""","""        let forced = Lab.env("DROP").map { Double(drawn) / 30 > $0 * Double(Lab.drops + 1) } ?? false
        if !fire.isBusy, forced || (Lab.env("DROP") == nil && pace.isBehind(gpu: cost.gpu, gap: dt, want: want)), level < FireDetail.all.count - 1 {
            Lab.drops += 1; Lab.shared.say("detail \\(level) to \\(level + 1) at frame \\(drawn)")""")
s+="""
final class Lab: @unchecked Sendable {
    static let shared = Lab()
    nonisolated(unsafe) static var drops = 0
    static func env(_ n: String) -> Double? { ProcessInfo.processInfo.environment[n].flatMap(Double.init) }
    private let lock = NSLock(), file = fopen("/tmp/yule-lab.txt", "a")
    private var bad = 0, n = 0, most = 0.0
    func say(_ t: String) { lock.withLock { fputs("\\(Date()) \\(t)\\n", file); fflush(file) } }
    func frame(_ i: Int, _ ft: Double, _ c: MTLCommandBuffer) {
        let g = c.gpuEndTime - c.gpuStartTime
        if c.status != .completed || c.error != nil { bad += 1; if bad < 40 || bad % 500 == 0 { say("BAD \\(bad) frame \\(i) fire \\(ft) status \\(c.status.rawValue) \\(String(describing: c.error))") } }
        most = max(most, g); n += 1
        if n % 300 == 0 { say(String(format: "slowest of 300: %.0f ms", most * 1000)); most = 0 }
    }
}
"""
open(p,"w").write(s)
