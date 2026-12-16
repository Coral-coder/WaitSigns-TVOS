import SwiftUI

/// Plan a park together over SharePlay. Everyone picks rides; the list is ranked by picks, then live wait.
struct TogetherView: View {
    @Environment(PlannerModel.self) private var model
    @State private var name = ""

    var body: some View {
        let g = model.group
        NavigationStack {
            List {
                if g.active, let parkId = g.parkId {
                    Section {
                        LabeledContent("Park", value: g.parkName ?? "")
                        LabeledContent("People", value: "\(g.people)")
                        Button("Leave", role: .destructive) { g.leave() }
                    }
                    ranked(parkId)
                    if let b = model.parks.boards.first(where: { $0.id == parkId }) {
                        Section("Pick rides") {
                            ForEach(b.rides.filter { $0.status == .operating }.sorted { $0.name < $1.name }) { r in
                                Button { g.toggle(r.id) } label: {
                                    HStack {
                                        Image(systemName: g.isPicked(r.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(g.isPicked(r.id) ? Theme.teal : .secondary)
                                        Text(r.name)
                                        Spacer()
                                        if let w = r.wait { Text("\(w) min").foregroundStyle(Theme.waitColor(w)) }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        Section { Text("Add \(g.parkName ?? "this park") in Settings to see its rides.").foregroundStyle(.secondary) }
                    }
                } else {
                    Section {
                        TextField("Your name for the group", text: $name)
                            .onChange(of: name) { _, v in g.myName = v }
                        Button {
                            if let b = model.currentBoard { Task { await g.start(parkId: b.id, parkName: b.name) } }
                        } label: {
                            Label("Plan \(model.currentBoard?.name ?? "a park") together", systemImage: "shareplay")
                        }
                        .disabled(model.currentBoard == nil)
                    } footer: {
                        Text("Uses SharePlay on a FaceTime call. Everyone with Park Pulse joins the same list.")
                    }
                    if let n = g.note { Section { Text(n).foregroundStyle(Theme.rose) } }
                }
            }
            .themedList()
            .navigationTitle("Together")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { if !g.active { ToolbarItem { ParkPicker() } } }
        }
        .onAppear { name = g.myName; g.listen() }
    }

    @ViewBuilder
    private func ranked(_ parkId: String) -> some View {
        let g = model.group
        let rides = Dictionary((model.parks.boards.first { $0.id == parkId }?.rides ?? []).map { ($0.id, $0) },
                               uniquingKeysWith: { a, _ in a })
        let list = g.tally.compactMap { t -> (RideWait, Int)? in rides[t.id].map { ($0, t.votes) } }
            .sorted { a, b in a.1 != b.1 ? a.1 > b.1 : (a.0.wait ?? 999) < (b.0.wait ?? 999) }
        Section("Group list") {
            if list.isEmpty {
                Text("Nobody has picked a ride yet.").foregroundStyle(.secondary)
            }
            ForEach(list, id: \.0.id) { r, votes in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name)
                        Text(g.pickers(of: r.id).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(votes)").font(.headline.monospacedDigit()).foregroundStyle(Theme.gold)
                    if r.status == .operating, let w = r.wait {
                        Text("\(w) min").foregroundStyle(Theme.waitColor(w)).frame(width: 64, alignment: .trailing)
                    } else {
                        Text(r.status.label).font(.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                    }
                }
            }
        }
    }
}
