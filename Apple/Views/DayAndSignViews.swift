import SwiftUI

#if os(iOS)
/// Today's steps, distance and rides.
struct DayView: View {
    @Environment(PlannerModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section("Today") {
                    if let s = model.steps.steps {
                        LabeledContent("Steps", value: s.formatted())
                    }
                    if let m = model.steps.meters {
                        LabeledContent("Walked", value: String(format: "%.1f mi", m / 1609.344))
                    }
                    if let p = model.steps.problem { Text(p).foregroundStyle(.secondary) }
                    LabeledContent("Rides", value: "\(model.ridesToday.count)")
                }
                let visits = model.parkVisits.filter { Calendar.current.isDateInToday($0.value.lowerBound) }
                if !visits.isEmpty {
                    Section {
                        ForEach(visits.sorted { $0.value.lowerBound < $1.value.lowerBound }, id: \.key) { id, r in
                            let tz = model.parks.boards.first { $0.id == id }?.timeZone ?? .current
                            LabeledContent(model.parkNames[id] ?? "Park",
                                           value: "\(Fmt.time(r.lowerBound, tz: tz)) to \(Fmt.time(r.upperBound, tz: tz))")
                        }
                    } header: {
                        Text("In the park")
                    } footer: {
                        Text("From when Park Pulse was open and saw you there.")
                    }
                }
                Section("Rides today") {
                    if model.ridesToday.isEmpty {
                        Text("Tap Rode it on a ride to count it.").foregroundStyle(.secondary)
                    }
                    ForEach(model.ridesToday) { e in
                        LabeledContent(e.name, value: Fmt.time(e.at, tz: .current))
                    }
                    .onDelete { idx in
                        let list = model.ridesToday
                        for i in idx { model.removeLog(list[i]) }
                    }
                }
            }
            .themedList()
            .navigationTitle("Day")
            .onAppear { model.steps.begin() }
            .onDisappear { model.steps.end() }
        }
    }
}
#endif

/// The same sign the Apple TV shows, on this screen.
struct SignTab: View {
    @Environment(PlannerModel.self) private var model
    @State private var editing = false
    @State private var full = false

    var body: some View {
        NavigationStack {
            ScaledSignView(host: model)
                .ignoresSafeArea(edges: .bottom)
                .toolbar {
                    ToolbarItem {
                        Button { editing = true } label: { Label("Sign settings", systemImage: "slider.horizontal.3") }
                    }
                    #if os(iOS)
                    ToolbarItem {
                        Button { full = true } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                    }
                    #endif
                }
                .navigationTitle("Sign")
                .sheet(isPresented: $editing) { SignSettingsView() }
                #if os(iOS)
                .fullScreenCover(isPresented: $full) {
                    ScaledSignView(host: model)
                        .ignoresSafeArea()
                        .overlay(alignment: .topTrailing) {
                            Button { full = false } label: {
                                Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.6))
                            }
                            .padding()
                        }
                        .statusBarHidden()
                }
                #endif
        }
    }
}

struct SignSettingsView: View {
    @Environment(PlannerModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var m = model
        NavigationStack {
            Form {
                Section("Screens") {
                    ForEach(SignScreen.allCases.filter { $0 != .photos }) { s in
                        Toggle(s.title, isOn: Binding(
                            get: { model.settings.screens.contains(s) },
                            set: { on in
                                var list = model.settings.screens.filter { $0 != s }
                                if on { list.append(s) }
                                m.settings.screens = SignScreen.allCases.filter { list.contains($0) }
                            }))
                    }
                }
                Section("Sign") {
                    TextField("Welcome name", text: $m.settings.guestName)
                    Stepper("\(Int(model.settings.secondsPerScreen)) seconds a screen", value: $m.settings.secondsPerScreen, in: 5...120, step: 5)
                    Toggle("Longest waits first", isOn: $m.settings.sortByWait)
                    Toggle("Hide closed rides", isOn: $m.settings.hideClosed)
                    Toggle("Streamers", isOn: $m.settings.streamers)
                    Toggle("Moving line of short waits and shows", isOn: $m.settings.ticker)
                }
                Section("Countdown") {
                    TextField("Countdown to", text: $m.settings.countdownTitle)
                    DatePicker("Date", selection: Binding(
                        get: { model.settings.countdownDate ?? Date().addingTimeInterval(7 * 86_400) },
                        set: { m.settings.countdownDate = $0 }))
                    if model.settings.countdownDate != nil {
                        Button("Clear countdown", role: .destructive) { m.settings.countdownDate = nil }
                    }
                }
            }
            .navigationTitle("Sign settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}
