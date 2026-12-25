import sys
p = sys.argv[1]; s = open(p).read()
def put(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)
put("            engine = e\n", "            engine = e\n            NSLog(\"Yule log sound: open, wait %f\", wait)\n")
put("        } catch {\n", "        } catch {\n            NSLog(\"Yule log sound: failed %@\", \"\\(error)\")\n")
put("                m.mix(l, r, n, heard: heard)\n", """                m.mix(l, r, n, heard: heard)
                heardN += n; for k in 0..<n { heardP = max(heardP, abs(l[k])) }
                if heardN > 96000 { NSLog("Yule log sound: 2 s, peak %f", heardP); heardN = 0; heardP = 0 }
""")
put("            let node = AVAudioSourceNode", "            nonisolated(unsafe) var heardN = 0; nonisolated(unsafe) var heardP: Float = 0\n            let node = AVAudioSourceNode")
put("            wanted = false\n", "            wanted = false\n            NSLog(\"Yule log sound: stop\")\n")
open(p, "w").write(s)
