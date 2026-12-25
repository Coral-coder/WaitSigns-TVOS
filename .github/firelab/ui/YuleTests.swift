import XCTest
// Presses the remote's buttons on the yule log, for real.
final class YuleTests: XCTestCase {
    let out = "/tmp/lab"
    func note(_ s: String) { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.S"; f.timeZone = TimeZone(identifier: "UTC"); if let h = fopen("/tmp/lab/ui.txt", "a") { fputs(f.string(from: Date()) + " " + s + "\n", h); fclose(h) } }
    func shot(_ n: String) { let j = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.85); let ok = FileManager.default.createFile(atPath: "\(out)/ui-\(n).jpg", contents: j); note("shot \(n) \(ok)") }
    func ask(_ n: String) { var r = URLRequest(url: URL(string: "http://127.0.0.1:8080/api/screen?name=\(n)")!); r.httpMethod = "POST"; r.setValue("1234", forHTTPHeaderField: "X-Pin"); let e = expectation(description: n); URLSession.shared.dataTask(with: r) { _, a, x in self.note("ask \(n) \((a as? HTTPURLResponse)?.statusCode ?? 0) \(x?.localizedDescription ?? "")"); e.fulfill() }.resume(); wait(for: [e], timeout: 20) }
    func testRemote() throws {
        let app = XCUIApplication(); app.launchArguments = ["-settings.v1", try String(contentsOfFile: "/tmp/settings.txt", encoding: .utf8)]
        app.launch(); note("launched"); sleep(9); let r = XCUIRemote.shared
        ask("yulelog"); sleep(22); shot("one")
        note("hold"); r.press(.select, forDuration: 10); note("let go"); sleep(2); shot("gone"); sleep(25); shot("waiting")
        r.press(.up); note("up"); sleep(4); shot("thrown"); sleep(45); shot("after-50"); sleep(45); shot("after-95"); sleep(50); shot("after-145")
        note("state \(app.state.rawValue)")
    }
}
