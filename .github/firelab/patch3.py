# CHECK BRANCH ONLY. DEAD=s: from then on nothing sent to the queue in use is shown, as when the graphics chip ignores an app; TOSS=s: a log every s seconds, from s on
import sys
p=sys.argv[1]; r=p.replace("FireScreen","FireRenderer"); s=open(p).read(); t=open(r).read(); new="func mend(" in t
def sub(x,a,b):
    assert x.count(a)==1,(x.count(a),a); return x.replace(a,b)
s=sub(s,"        cmd.present(drawable)\n","""        let q = ObjectIdentifier(fire.queue)
        Lab.shared.tick(show.time, q)
        if !Lab.shared.isDead(q) { cmd.present(drawable); Lab.shared.shown += 1 }
""")
s=sub(s,"        for m in asked {","""        if drawn == 5, let on = ProcessInfo.processInfo.environment["AGE"].flatMap(Double.init) { show.advance(on, speed: 1.0); show.cues.removeAll() }
        let thrown: [Move] = Lab.shared.toss(show.time) ? [.toss(0.6)] : []
        for m in asked + thrown {""")
s=sub(s,"        show.cues.removeAll()\n        sound.roar","        Lab.shared.heard += show.cues.count\n        show.cues.removeAll()\n        sound.roar")
s=sub(s,"        if drawn == 120 {","""        if drawn % 300 == 0 { Lab.shared.say(String(format: "frame %d fire %.0f s level %d logs %d broke %d strength %.3f; put on the screen %d, sounds %d, bar: %@", drawn, show.time, level, show.pile.logs.count, show.pile.logs.filter { $0.broke }.count, fire.strength, Lab.shared.shown, Lab.shared.heard, FireTrace.shared.lag ?? "none")) }
        if drawn == 120 {""")
if new: t=sub(t,"guard c.status == .error, let self else { return }","guard c.status == .error || Lab.shared.isDead(ObjectIdentifier(c.commandQueue)), let self else { return }"); t=sub(t,"        queue = q\n        // These","        Lab.shared.say(\"went on with a new queue\")\n        queue = q\n        // These")
s+="""
final class Lab: @unchecked Sendable {
    static let shared = Lab()
    private let lock = NSLock(), file = fopen("/tmp/yule-lab.txt", "a")
    private static func env(_ n: String) -> Double? { ProcessInfo.processInfo.environment[n].flatMap(Double.init) }
    private let dead = env("DEAD"), every = env("TOSS"), keeps = env("KEEPS") != nil
    private var gone: Set<ObjectIdentifier> = [], tossed = 1.0, did = false
    var heard = 0, shown = 0
    func say(_ t: String) { lock.withLock { fputs("\\(Date()) \\(t)\\n", file); fflush(file) } }
    func tick(_ t: Double, _ q: ObjectIdentifier) { if let dead, t > dead, !did || keeps { if !did { say("the chip ignores this queue from here on, fire \\(t)") }; did = true; lock.withLock { _ = gone.insert(q) } } }
    func isDead(_ q: ObjectIdentifier) -> Bool { lock.withLock { gone.contains(q) } }
    func toss(_ t: Double) -> Bool { guard let every, t > every * tossed else { return false }; tossed += 1; say("a log thrown at \\(Int(t)) s"); return true }
}
"""
open(p,"w").write(s); open(r,"w").write(t)
