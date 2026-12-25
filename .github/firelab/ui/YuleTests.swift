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
        ask("menu"); sleep(2); shot("menu"); ask("yulelog"); sleep(24); shot("one")
        r.press(.up); note("up"); usleep(700_000); shot("throw"); sleep(4); shot("two")
        r.press(.left); note("left"); usleep(300_000); shot("poke"); sleep(3)
        r.press(.right); note("right"); usleep(700_000); shot("stoke"); sleep(4)
        r.press(.down); note("down"); usleep(700_000); shot("sweep"); sleep(4); shot("swept")
        note("hold"); r.press(.select, forDuration: 4); note("let go"); shot("half"); sleep(3); shot("half-later")
        r.press(.select, forDuration: 7); note("held again"); shot("through"); sleep(2)
        for i in 0..<8 { r.press(.up); note("up \(i)"); sleep(3) }
        shot("seven"); sleep(10); shot("seven-later"); sleep(30); shot("seven-40"); sleep(60); shot("seven-100")
        r.press(.menu); sleep(3); shot("back")
        note("state \(app.state.rawValue)")
    }
}
