import SwiftUI
import UIKit

@main
struct ParkWaitTVApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .onAppear {
                    model.start()
                    // A sign stays on; the screen saver would hide it.
                    UIApplication.shared.isIdleTimerDisabled = true
                    warmTheLog()
                }
                .onChange(of: phase) { _, new in
                    if new == .active {
                        UIApplication.shared.isIdleTimerDisabled = true
                        warmTheLog()
                        model.checkDate()
                        model.server.refreshAddresses()
                        model.parks.refreshNow()
                    } else {
                        model.history.flush()
                        if new == .background { FireStove.shared.drop(away: true) }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    FireStove.shared.drop(away: false)
                }
        }
    }

    /// In its season the yule log is got ready while the sign or the menu is up, so it is there at once when it is opened.
    private func warmTheLog() {
        guard Christmas.logIsOn(Date()), let screen = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.screen }).first else { return }
        FireStove.shared.warm(widest: Int(max(screen.nativeBounds.width, screen.nativeBounds.height)))
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.route {
            case .sign: SignView(host: model)
            case .menu: MenuView().id(model.christmas)
            case .show(let id): ShowPlayerView(showId: id).id(id)
            case .stream(let id): StreamPlayerView(streamId: id).id(id)
            case .multiview: MultiviewView()
            case .yuleLog: YuleLogScreen()
            }
        }
        .animation(.easeInOut(duration: 0.4), value: model.route)
    }
}
