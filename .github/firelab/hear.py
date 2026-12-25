import sys
p = sys.argv[1]; s = open(p).read()
def put(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)
s += """
nonisolated func yuleNote(_ f: String, _ a: CVarArg...) {
    let d = DateFormatter(); d.dateFormat = "HH:mm:ss.SSS"; d.timeZone = TimeZone(identifier: "UTC")
    let line = d.string(from: Date()) + " " + String(format: f, arguments: a) + "\\n"
    guard let h = fopen("/tmp/yule-sound.txt", "a") else { return }
    fputs(line, h); fclose(h)
}
"""
put("            engine = e\n", "            engine = e\n            yuleNote(\"Yule log sound: open, wait %f\", wait)\n")
put("        } catch {\n", "        } catch {\n            yuleNote(\"Yule log sound: failed %@\", \"\\(error)\")\n")
put("                m.mix(l, r, n, heard: heard)\n", """                m.mix(l, r, n, heard: heard)
                heardN += n; for k in 0..<n { heardP = max(heardP, abs(l[k])) }
                if heardN > 96000 { yuleNote("Yule log sound: 2 s, peak %f", heardP); heardN = 0; heardP = 0 }
""")
put("            let node = AVAudioSourceNode", "            nonisolated(unsafe) var heardN = 0; nonisolated(unsafe) var heardP: Float = 0\n            let node = AVAudioSourceNode")
put("            wanted = false\n", "            wanted = false\n            yuleNote(\"Yule log sound: stop\")\n")
open(p, "w").write(s)
import os
q = os.path.join(os.path.dirname(p), "FireScreen.swift"); s = open(q).read()
put("        for m in asked {\n", '''        if !asked.isEmpty || burning { yuleNote("Yule log %@ %@", "\\(asked) \\(burning)", show.pile.logs.map { String(format: "%.2f", $0.age) }.joined(separator: " ")) }
        for m in asked {
''')
open(q, "w").write(s)
