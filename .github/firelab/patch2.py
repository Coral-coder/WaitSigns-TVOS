# CHECK BRANCH ONLY: after FAULT seconds one drawing job is made to fail; what the graphics chip says of every frame is noted
import sys
p=sys.argv[1]; s=open(p).read()
def sub(a,b):
    global s
    assert s.count(a)==1,(s.count(a),a); s=s.replace(a,b)
sub("""        cmd.addCompletedHandler { c in
""","""        let n = drawn
        if Lab.shared.due(show.time) { Lab.shared.fault(fire.queue) }
        cmd.addCompletedHandler { c in
            Lab.shared.frame(n, c)
""")
sub("""        if drawn == 120 {""","""        if drawn % 150 == 0 { Lab.shared.say(String(format: "frame %d fire %.0f s level %d logs %d strength %.2f", drawn, show.time, level, show.pile.logs.count, fire.strength)) }
        if drawn == 120 {""")
sub("""        for m in asked {""","""        let thrown: [Move] = Lab.shared.toss(show.time) ? [.toss(0.6)] : []
        for m in asked + thrown {""")
sub("""        show.cues.removeAll()
        sound.roar""","""        if !show.cues.isEmpty { Lab.shared.heard += show.cues.count }
        show.cues.removeAll()
        sound.roar""")
s+="""
final class Lab: @unchecked Sendable {
    static let shared = Lab()
    private let lock = NSLock(), file = fopen("/tmp/yule-lab.txt", "a")
    private let at = ProcessInfo.processInfo.environment["FAULT"].flatMap(Double.init), many = ProcessInfo.processInfo.environment["FAULTS"].flatMap(Int.init) ?? 1
    private var done = 0, bad = 0, good = 0, tossed = 0
    var heard = 0
    func say(_ t: String) { lock.withLock { fputs("\\(Date()) \\(t)\\n", file); fflush(file) } }
    func due(_ t: Double) -> Bool { guard let at, done < many, t > at + Double(done) * 20 else { return false }; done += 1; return true }
    func toss(_ t: Double) -> Bool { guard let at, tossed < 2, t > at + 12 + Double(tossed) * 15 else { return false }; tossed += 1; say("a log thrown at \\(t)"); return true }
    func fault(_ q: MTLCommandQueue) {
        let src = "#include <metal_stdlib>\\nusing namespace metal;\\nkernel void bad(device uint *b [[buffer(0)]], uint i [[thread_position_in_grid]]) { b[ulong(i + 1) * 0x400000000ul] = i; }"
        do {
            let p = try q.device.makeComputePipelineState(function: q.device.makeLibrary(source: src, options: nil).makeFunction(name: "bad")!), b = q.device.makeBuffer(length: 4096)!
            let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!
            e.setComputePipelineState(p); e.setBuffer(b, offset: 0, index: 0); e.dispatchThreadgroups(MTLSize(width: 64, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1)); e.endEncoding()
            c.addCompletedHandler { c in Lab.shared.say("FORCED job: status \\(c.status.rawValue) \\(String(describing: c.error))") }
            c.commit(); say("forced a job to fail")
        } catch { say("couldn't force: \\(error)") }
    }
    func frame(_ i: Int, _ c: MTLCommandBuffer) {
        if c.status == .completed { good += 1 } else { bad += 1; if bad < 12 || bad % 100 == 0 { say("BAD \\(bad) frame \\(i) status \\(c.status.rawValue) \\(String(describing: c.error))") } }
        if (good + bad) % 150 == 0 { say("frames that drew \\(good), failed \\(bad), sounds so far \\(heard)") }
    }
}
"""
open(p,"w").write(s)
