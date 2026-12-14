import SwiftUI
import UIKit

@main
struct WaitSignsApp: App {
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
                }
                .onChange(of: phase) { _, new in
                    if new == .active {
                        model.server.refreshAddresses()
                        model.parks.refreshNow()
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
            case .sign: SignView()
            case .menu: MenuView()
            case .show(let id): ShowPlayerView(showId: id).id(id)
            case .stream(let id): StreamPlayerView(streamId: id).id(id)
            case .multiview: MultiviewView()
            }
        }
        .animation(.easeInOut(duration: 0.4), value: model.route)
    }
}
