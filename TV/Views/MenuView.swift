import CoreImage.CIFilterBuiltins
import SwiftUI

/// The menu: everything the sign can show, plus setup. Menu on the remote opens it from the sign.
struct MenuView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            WatchTab().tabItem { Text("Watch") }
            SetupTab().tabItem { Text("Setup") }
        }
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                Text(notice)
                    .font(.headline)
                    .padding(.horizontal, 30).padding(.vertical, 16)
                    .background(Capsule().fill(.black.opacity(0.75)))
                    .padding(.bottom, 40)
                    .task(id: notice) {
                        try? await Task.sleep(nanoseconds: 8_000_000_000)
                        if model.notice == notice { model.notice = nil }
                    }
            }
        }
    }
}

private struct WatchTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage(YuleChoice.half) private var half = false
    @AppStorage(YuleChoice.brand) private var brand = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 40) {
                    BigButton(title: "Sign", symbol: "rectangle.grid.2x2.fill") { model.route = .sign }
                    BigButton(title: "Multiview", symbol: "square.grid.2x2") { model.route = .multiview }
                        .disabled(model.settings.multiview.isEmpty)
                    BigButton(title: "Yule log", symbol: "flame.fill") { model.route = .yuleLog }
                    VStack(spacing: 20) {
                        Toggle("Half speed", isOn: $half)
                        Toggle("Brand on the logs", isOn: $brand)
                    }
                    .frame(width: 480)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Yule log controls").font(.headline).foregroundStyle(Theme.gold)
                        ForEach(YuleChoice.controls, id: \.does) { c in
                            Label(c.does, systemImage: c.symbol).font(.caption).foregroundStyle(.white)
                        }
                    }
                }

                Text("Shows").font(.title2).foregroundStyle(Theme.gold)
                let shows = model.store.shows.filter { model.media.fileExists($0.videoFile) }
                if shows.isEmpty {
                    Text(model.store.shows.isEmpty ? "Add shows from your phone." : "Show videos are missing on this Apple TV. Send them again from your phone.")
                        .foregroundStyle(Theme.dim)
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 40) {
                            ForEach(shows) { show in
                                BigButton(title: show.name,
                                          subtitle: show.cueCount > 0 ? "\(show.cueCount) band cues" : nil,
                                          symbol: "sparkles.tv") { model.route = .show(show.id) }
                            }
                        }
                        .padding(.vertical, 30)
                    }
                }

                Text("Streams").font(.title2).foregroundStyle(Theme.gold)
                if model.settings.streams.isEmpty {
                    Text("Add stream links from your phone.").foregroundStyle(Theme.dim)
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 40) {
                            ForEach(model.settings.streams) { s in
                                BigButton(title: s.name, subtitle: s.isYouTube ? "Opens in YouTube" : nil,
                                          symbol: s.isYouTube ? "play.rectangle.fill" : "dot.radiowaves.left.and.right") { model.route = .stream(s.id) }
                            }
                        }
                        .padding(.vertical, 30)
                    }
                }
            }
            .padding(60)
        }
        .background(Theme.background)
    }
}

private struct BigButton: View {
    let title: String
    var subtitle: String?
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 60))
                Text(title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(width: 380, height: 240)
        }
        .buttonStyle(.card)
    }
}

private struct SetupTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = model.store
        HStack(alignment: .top, spacing: 60) {
            // Phone link.
            VStack(spacing: 24) {
                Text("Set up from your phone").font(.title3).foregroundStyle(Theme.gold)
                if let url = model.server.url {
                    let full = url + "?pin=" + model.settings.pin
                    QRCodeView(text: full).frame(width: 360, height: 360)
                    Text(url).font(.headline).foregroundStyle(.white)
                    Text("Code \(model.settings.pin)").font(.title2).monospacedDigit().foregroundStyle(Theme.teal)
                    Button("New code") { model.newPin() }
                } else {
                    Text(model.server.problem ?? "Starting…").foregroundStyle(Theme.dim)
                }
            }
            .frame(width: 520)

            Form {
                Section("Welcome") {
                    TextField("Name on the welcome screen", text: $store.settings.guestName)
                }
                Section("Sign") {
                    Toggle("Longest waits first", isOn: $store.settings.sortByWait)
                    Toggle("Hide closed rides", isOn: $store.settings.hideClosed)
                    Toggle("Streamers", isOn: $store.settings.streamers)
                    Toggle("Moving line of short waits and shows", isOn: $store.settings.ticker)
                    Toggle("24-hour clock", isOn: $store.settings.use24Hour)
                    Button("Seconds per screen: \(Int(model.settings.secondsPerScreen))") {
                        let steps: [Double] = [8, 10, 15, 20, 30, 45, 60]
                        let now = model.settings.secondsPerScreen
                        store.settings.secondsPerScreen = steps.first { $0 > now } ?? steps[0]
                    }
                }
                Section("Transmitter") {
                    Text(model.transmitter.state.label)
                    if let last = model.transmitter.lastSent {
                        Text("Last sent \(last)").font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Link when the app opens", isOn: $store.settings.autoConnectTransmitter)
                    Button("Link") { model.transmitter.connect() }
                    Button("Forget") { model.transmitter.disconnect(forget: true) }
                }
                Section("Parks") {
                    let ids = model.parks.resolvedParkIds(from: model.settings.parkIds)
                    Text(ids.isEmpty ? (model.parks.lastError ?? "Loading parks…") : ids.map(model.parks.parkName).joined(separator: ", "))
                        .foregroundStyle(.secondary)
                    Button("Refresh now") { model.parks.refreshNow() }
                }
            }
        }
        .padding(60)
        .background(Theme.background)
    }
}

struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.make(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 20).fill(.white))
        }
    }

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
