import AppKit
// how much two pictures differ: mean of 0...255 over all, and the share of points that changed by more than 6
func px(_ f: String) -> [UInt8] { let i = NSImage(contentsOfFile: f)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!; var b = [UInt8](repeating: 0, count: 480 * 270 * 4)
    let c = CGContext(data: &b, width: 480, height: 270, bitsPerComponent: 8, bytesPerRow: 1920, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.draw(i, in: CGRect(x: 0, y: 0, width: 480, height: 270)); return b }
let a = px(CommandLine.arguments[1]), b = px(CommandLine.arguments[2]); var s = 0, n = 0
for i in 0..<a.count where i % 4 != 3 { let d = abs(Int(a[i]) - Int(b[i])); s += d; if d > 6 { n += 1 } }
print(String(format: "%.2f %.1f%%", Double(s) / Double(480 * 270 * 3), Double(n) * 100 / Double(480 * 270 * 3)))
