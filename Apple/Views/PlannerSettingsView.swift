import SwiftUI

struct PlannerSettingsView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false

    var body: some View {
        @Bindable var alerts = model.alerts
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Parks (\(model.settings.parkIds.isEmpty ? "Walt Disney World" : "\(model.settings.parkIds.count) picked"))") {
                        ParkChooser()
                    }
                }
                Section("Alerts") {
                    Toggle("Rain on the way", isOn: $alerts.rainAlerts)
                    if model.alerts.permission == .denied {
                        Text("Notifications are off for ParkWait in Settings.").foregroundStyle(Theme.rose)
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
                    LabeledContent("Days recorded", value: "\(model.daysLearned)")
                    if let first = model.history.firstDay { LabeledContent("Since", value: first) }
                    LabeledContent("Rides and parks learned", value: "\(model.models.count)")
                    if model.training { Text("Learning from new waits…").foregroundStyle(.secondary) }
                } header: {
                    Text("Learning")
                } footer: {
                    Text("Everything is learned and kept on this device.")
                }
                HomeServerSection(scanning: $scanning)
                Section("Apple TV") {
                    if let name = model.tvSync.tvName {
                        LabeledContent("Found", value: name)
                        Button(model.tvSync.syncing ? "Copying…" : "Copy waits from the TV now") { model.tvSync.syncNow() }
                            .disabled(model.tvSync.syncing)
                    } else {
                        Text("No ParkWait Apple TV found on this network.").foregroundStyle(.secondary)
                    }
                    if let r = model.tvSync.lastResult { Text(r).font(.footnote).foregroundStyle(.secondary) }
                }
                #if os(iOS)
                Section("Walking times") {
                    switch model.location.status {
                    case .authorizedWhenInUse, .authorizedAlways:
                        Text("On while ParkWait is open.").foregroundStyle(.secondary)
                    case .denied, .restricted:
                        Text("Location is off for ParkWait in Settings.").foregroundStyle(Theme.rose)
                    default:
                        Button("Use my location") { model.location.begin() }
                    }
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
            // On the form itself, not inside a section: a sheet on a row closes when the row changes.
            .sheet(isPresented: $scanning) { PairScannerView() }
            #if os(iOS)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
