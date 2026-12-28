import SwiftUI

@main
struct IdeaCaptureApp: App {
    @State private var model = CaptureModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .task { await model.resume() }
        }
        .onChange(of: scenePhase) { _, phase in
            // The vault may be reachable again, so try anything that is still waiting.
            if phase == .active { Task { await model.saveWaitingNotes() } }
        }
    }
}
