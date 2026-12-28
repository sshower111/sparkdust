import SwiftUI

@main
struct IdeaCaptureApp: App {
    @State private var model = CaptureModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                // The accent color is only for what iOS draws itself, like the photo picker, whose marks are white.
                .tint(.primary)
                .environment(model)
                .task { await model.resume() }
                .onOpenURL { file in Task { await open(file) } }
        }
        .onChange(of: scenePhase) { _, phase in
            // The vault may be reachable again, so try anything that is still waiting.
            if phase == .active { Task { await model.saveWaitingNotes() } }
        }
    }

    /// A picture from the share sheet. iOS puts a copy in the app's inbox, which isn't needed afterward.
    private func open(_ file: URL) async {
        guard file.isFileURL else { return }
        let isOurs = file.path.contains("/Documents/Inbox/")
        let hasAccess = file.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: file)
        if hasAccess { file.stopAccessingSecurityScopedResource() }
        if isOurs { try? FileManager.default.removeItem(at: file) }
        await model.capture(screenshot: data ?? Data())
    }
}
