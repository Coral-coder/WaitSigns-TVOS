import SwiftUI
#if os(iOS)
import BackgroundTasks
#endif

@main
struct ParkWaitApp: App {
    @State private var model = PlannerModel.shared
    @Environment(\.scenePhase) private var phase

    nonisolated static let refreshTask = "com.lightwave.wait.refresh"

    init() {
        #if os(iOS)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: nil) { task in
            Self.scheduleRefresh()
            let work = Task { @MainActor in
                await PlannerModel.shared.backgroundRefresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
        #endif
    }

    /// Asks iOS for a background read in about 15 minutes. iOS decides when it actually runs.
    nonisolated static func scheduleRefresh() {
        #if os(iOS)
        let req = BGAppRefreshTaskRequest(identifier: refreshTask)
        req.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(req)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            PlannerRoot()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
                .onAppear { model.start() }
                .onOpenURL { url in model.homeServer.apply(link: url) }
                .alert("Home server", isPresented: Binding(
                    get: { model.homeServer.pairNotice != nil },
                    set: { if !$0 { model.homeServer.pairNotice = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(model.homeServer.pairNotice ?? "")
                }
                .onChange(of: phase) { _, new in
                    switch new {
                    case .active:
                        model.setActive(true)
                        model.parks.refreshNow()
                        Task { await model.alerts.readPermission() }
                    case .background:
                        model.setActive(false)
                        model.history.flush()
                        Self.scheduleRefresh()
                    default: break
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #endif

        #if os(macOS)
        Settings {
            PlannerSettingsView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
                .frame(minWidth: 480, minHeight: 520)
        }
        #endif
    }
}
