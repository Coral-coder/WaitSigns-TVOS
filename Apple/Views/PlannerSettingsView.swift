import PhotosUI
import SwiftUI
#if os(iOS)
import CoreBluetooth
import UIKit
#endif

struct PlannerSettingsView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var scanning = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoNote: String?
    @State private var titleTaps = 0
    @State private var showDebug = false

    private var lookSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Palette.all) { p in
                        Button {
                            model.themeId = p.id
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    LinearGradient(colors: [p.deep, p.night, p.glow], startPoint: .top, endPoint: .bottom)
                                    Image(systemName: Self.symbol(p.art)).font(.title2).foregroundStyle(p.gold)
                                }
                                .frame(width: 74, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(model.themeId == p.id ? p.gold : .clear, lineWidth: 3))
                                Text(p.name).font(.caption2).lineLimit(1).frame(width: 80)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(FileManager.default.fileExists(atPath: Palette.photoURL.path) ? "Change your photo" : "Pick your photo",
                      systemImage: "photo.on.rectangle")
            }
            if let photoNote { Text(photoNote).font(.footnote).foregroundStyle(Theme.rose) }
        } header: {
            Text("Look")
        } footer: {
            Text("Your photo stays on this device.")
        }
    }

    private static func symbol(_ art: Palette.Art) -> String {
        switch art {
        case .stars: return "moon.stars.fill"
        case .castle: return "building.columns.fill"
        case .fireworks: return "sparkles"
        case .lagoon: return "sun.horizon.fill"
        case .rockets: return "airplane.departure"
        case .photo: return "photo.fill"
        }
    }

    private var showSection: some View {
        @Bindable var m = model
        return Section {
            Toggle("Next-hour picks on Now", isOn: $m.showPicks)
            Toggle("Lightning Lane return times", isOn: $m.showReturnTimes)
            #if os(iOS)
            if model.isDuo {
                Toggle("Half-open iPhone Duo shows the sign", isOn: $m.signWhenHalfOpen)
            }
            #endif
            Button("Show the walkthrough") { dismiss(); model.showWalkthrough = true }
            Button("What's new in this build") { dismiss(); model.showWhatsNew = true }
        } header: {
            Text("What's shown")
        } footer: {
            Text("Next-hour picks come from your home server's ride model. Return times are off unless you turn them on.")
        }
    }

    var body: some View {
        @Bindable var alerts = model.alerts
        NavigationStack {
            Form {
                lookSection
                showSection
                Section {
                    NavigationLink("Parks (\(model.settings.parkIds.isEmpty ? "Walt Disney World" : "\(model.settings.parkIds.count) picked"))") {
                        ParkChooser()
                    }
                }
                Section("Alerts") {
                    Toggle("Rain on the way, while you're in a park", isOn: $alerts.rainAlerts)
                    if model.alerts.permission == .denied {
                        Text("Notifications are off for Park Pulse in Settings.").foregroundStyle(Theme.rose)
                    }
                    ForEach(model.alerts.watches) { w in
                        LabeledContent(w.name, value: "\(w.maxWait) min or less")
                    }
                    .onDelete { idx in
                        let list = model.alerts.watches
                        for i in idx { model.alerts.setWatch(nil, rideId: list[i].rideId) }
                    }
                    if model.alerts.watches.isEmpty {
                        Text("Open a ride and turn on Alert me to watch it.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    if let m = model.serverModel {
                        LabeledContent("Trained", value: Date(timeIntervalSince1970: m.ts).formatted(date: .abbreviated, time: .shortened))
                        if let miss = m.miss { LabeledContent("Today's forecast misses by", value: String(format: "%.1f min", miss)) }
                        if let far = m.missByDays?["14"] { LabeledContent("Two weeks out", value: String(format: "%.1f min", far)) }
                        ForEach(["15", "60", "180"], id: \.self) { h in
                            if let s = m.sameDayMiss?[h] {
                                LabeledContent(h == "15" ? "15 min ahead, from the live wait" : "\(Int(h)! / 60) hr ahead, from the live wait",
                                               value: String(format: "%.1f min", s.miss))
                            }
                        }
                        if let rows = m.rows { LabeledContent("Trained on", value: "\(rows.formatted()) quarter-hours") }
                        let parks = model.parks.boards.filter { model.hasPredictions($0) }.count
                        LabeledContent("Parks predicted", value: "\(parks) of \(model.parks.boards.count)")
                    } else {
                        LearningNote()
                    }
                } header: {
                    Text("Predictions")
                } footer: {
                    Text("The model trains on your home server, on the stored history and every reading since, and moves the rest of today from each ride's newest wait. Every miss is the average on the newest 14 days of history, which it never trained on.")
                }
                HomeServerSection(scanning: $scanning)
                Section("Apple TV") {
                    if let name = model.tvSync.tvName {
                        LabeledContent("Found", value: name)
                        Button(model.tvSync.syncing ? "Copying…" : "Copy waits from the TV now") { model.tvSync.syncNow() }
                            .disabled(model.tvSync.syncing)
                    } else {
                        Text("No Park Pulse Apple TV found on this network.").foregroundStyle(.secondary)
                    }
                    if let r = model.tvSync.lastResult { Text(r).font(.footnote).foregroundStyle(.secondary) }
                }
                #if os(iOS)
                if YuleSeason.isOn() { YuleStampSection(stamp: model.tvSync.stamp) }
                Section {
                    @Bindable var m = model
                    Toggle("Switch to the park I'm in", isOn: $m.followLocation)
                    Toggle("Suggest a park hop", isOn: $m.hopAlerts)
                    Toggle("Count MagicBands nearby", isOn: $m.countBands)
                    Toggle("Send park beacons to my server", isOn: $m.streamBeacons)
                    if model.countBands {
                        switch model.bands.authorization {
                        case .denied, .restricted:
                            Text("Bluetooth is off for Park Pulse in Settings.").foregroundStyle(Theme.rose)
                        default:
                            if model.bands.state == .poweredOff {
                                Text("Bluetooth is off.").foregroundStyle(Theme.rose)
                            } else if let n = model.bands.count {
                                LabeledContent("Heard in the last minute", value: "\(n)")
                            }
                        }
                        if let p = model.bandSendProblem {
                            Text(p).font(.footnote).foregroundStyle(Theme.rose)
                        }
                    }
                    switch model.location.status {
                    case .authorizedAlways, .authorizedWhenInUse:
                        LabeledContent("Now", value: model.inParkForAlerts.map { id in model.parkNames[id] ?? "In a park" } ?? "Not in a park")
                        if model.location.status == .authorizedWhenInUse {
                            Button("Allow location Always") {
                                // iOS asks only once; after that the choice is in Settings.
                                if UserDefaults.standard.bool(forKey: "location.askedAlways"),
                                   let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                } else {
                                    model.location.requestAlways()
                                }
                            }
                        }
                    case .denied, .restricted:
                        Text("Location is off for Park Pulse in Settings.").foregroundStyle(Theme.rose)
                    default:
                        Button("Use my location") { model.location.begin() }
                    }
                } header: {
                    Text("Where you are")
                } footer: {
                    Text(model.location.status == .authorizedAlways
                         ? "Rain and park hop alerts reach you in a park even with Park Pulse closed. MagicBands and park beacons are heard only while Park Pulse is open. Band counts, and beacons tied to your GPS spot, go to your home server for the park you're in."
                         : "With location While Using, Park Pulse knows your park only while it's open, so rain and park hop alerts can miss you with it closed. MagicBands and park beacons are heard only while Park Pulse is open. Band counts, and beacons tied to your GPS spot, go to your home server for the park you're in.")
                }
                #endif
                if let e = model.parks.lastError {
                    Section { Text(e).foregroundStyle(Theme.rose) }
                }
                Section {
                    Text("Live data from ThemeParks.wiki. Weather from Open-Meteo.").font(.footnote).foregroundStyle(.secondary)
                    if model.homeServer.isSetUp { QueueTimesCredit() }
                }
            }
            .navigationTitle("Settings")
            .themedList()
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self) {
                        do {
                            try d.write(to: Palette.photoURL, options: .atomic)
                            model.themeId = "photo"
                            model.themeStamp += 1
                            photoNote = nil
                        } catch {
                            photoNote = "Couldn't keep that picture: \(error.localizedDescription)"
                        }
                    } else {
                        photoNote = "Couldn't read that picture."
                    }
                }
            }
            // On the form itself, not inside a section: a sheet on a row closes when the row changes.
            .sheet(isPresented: $scanning) { PairScannerView() }
            #if os(iOS)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Tapping the title five times opens the beacon debug screen.
                ToolbarItem(placement: .principal) {
                    Text("Settings").font(.headline)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            titleTaps += 1
                            if titleTaps >= 5 { titleTaps = 0; showDebug = true }
                        }
                }
            }
            .navigationDestination(isPresented: $showDebug) { BeaconDebugView() }
            #endif
            #endif
        }
    }
}

struct ParkChooser: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        @Bindable var m = model
        let groups = Dictionary(grouping: model.parks.allParks, by: \.destination)
        List {
            Section {
                Button {
                    m.settings.parkIds = []
                } label: {
                    HStack {
                        Text("Every Walt Disney World park")
                        Spacer()
                        if model.settings.parkIds.isEmpty { Image(systemName: "checkmark") }
                    }
                }
            }
            ForEach(groups.keys.sorted(), id: \.self) { dest in
                Section(dest) {
                    ForEach(groups[dest] ?? [], id: \.park.id) { item in
                        let on = model.settings.parkIds.contains(item.park.id)
                        Button {
                            var ids = model.settings.parkIds
                            if on { ids.removeAll { $0 == item.park.id } } else { ids.append(item.park.id) }
                            m.settings.parkIds = ids
                        } label: {
                            HStack {
                                Text(item.park.name)
                                Spacer()
                                if on { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Parks")
    }
}

/// The ParkWait server on the home PC: scan the code its Windows app shows, or type the address and key.
struct HomeServerSection: View {
    @Environment(PlannerModel.self) private var model
    @Binding var scanning: Bool
    @State private var byHand = false

    var body: some View {
        @Bindable var server = model.homeServer
        Section {
            Button {
                scanning = true
            } label: {
                Label(server.isSetUp ? "Scan a new code" : "Scan the server's code", systemImage: "qrcode.viewfinder")
            }
            if server.isSetUp {
                if let name = server.pairedAs { LabeledContent("Paired as", value: name) }
                LabeledContent("Reaching it", value: server.status == nil ? "not connected yet"
                               : (server.viaHome ? "on the home network" : "over the internet"))
                if let id = server.certificateID { LabeledContent("Certificate ID", value: id) }
                Button(server.checking ? "Checking…" : "Check connection") { Task { await server.check() } }
                    .disabled(server.checking)
            }
            if let s = server.status {
                LabeledContent("Readings stored", value: s.readings.n.formatted())
                if let n = s.network, !n.ok, let msg = n.message {
                    Text(msg).foregroundStyle(Theme.rose)
                }
                if let m = s.model {
                    LabeledContent("Model", value: m.device)
                    if let mae = m.holdoutMae { LabeledContent("Typical miss", value: "\(Int(mae.rounded())) min") }
                } else {
                    Text("Not trained yet. It needs more recorded waits.").foregroundStyle(.secondary)
                }
                let failing = s.jobs.filter { !$0.value.ok }.keys.sorted()
                if !failing.isEmpty {
                    Text("Not working: \(failing.joined(separator: ", "))").foregroundStyle(Theme.rose)
                }
            }
            if let e = server.lastError { Text(e).foregroundStyle(Theme.rose) }
            DisclosureGroup("Address and key", isExpanded: $byHand) {
                TextField("Internet address (port \(HomeServer.defaultPort) unless you add one)", text: $server.address)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                TextField("Home network addresses (comma between them)", text: $server.lanAddress)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                SecureField("Key (starts with pw1.)", text: $server.token)
            }
        } header: {
            Text("Home server")
        } footer: {
            Text("Your PC, over HTTPS on its own port. It records all day and does the forecasting.")
        }
        .task { if server.isSetUp && server.status == nil { await server.check() } }
    }
}

/// Queue-Times asks that its data is credited where it's shown.
struct QueueTimesCredit: View {
    var body: some View {
        Link("Powered by Queue-Times.com", destination: URL(string: "https://queue-times.com/")!)
            .font(.footnote)
    }
}

#if os(iOS)
/// Your own silhouette on the yule log's logs, from Thanksgiving Day through December 31.
struct YuleStampSection: View {
    let stamp: StampSender
    @State private var item: PhotosPickerItem?

    var body: some View {
        Section("Yule log stamp") {
            if let d = stamp.picture, let image = UIImage(data: d) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: 180)
                    .accessibilityLabel("Your silhouette")
            }
            PhotosPicker(selection: $item, matching: .images, preferredItemEncoding: .current) {
                Label(stamp.picture == nil ? "Upload your silhouette" : "Change your silhouette", systemImage: "square.and.arrow.up")
            }
            .disabled(stamp.busy)
            if stamp.picture != nil { Button("Take it off the logs", role: .destructive) { stamp.remove() } }
            if let note = stamp.note { Text(note).font(.footnote).foregroundStyle(stamp.problem ? Theme.rose : .secondary) }
        }
        .onChange(of: item) { _, new in
            guard let new else { return }
            item = nil
            Task { await stamp.use(try? await new.loadTransferable(type: Data.self)) }
        }
    }
}
#endif
