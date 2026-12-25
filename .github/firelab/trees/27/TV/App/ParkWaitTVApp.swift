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
                    // So the yule log is up sooner when it is asked for.
                    FireKit.warm()
                }
                .onChange(of: phase) { _, new in
                    if new == .active {
                        model.checkDate()
                        model.server.refreshAddresses()
                        model.parks.refreshNow()
                    } else {
                        model.history.flush()
                    }
                }
        }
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
