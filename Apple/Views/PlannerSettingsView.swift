import SwiftUI

struct PlannerSettingsView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.dismiss) private var dismiss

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
                }
            }
            .navigationTitle("Settings")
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
