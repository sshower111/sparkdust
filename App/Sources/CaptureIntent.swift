import AppIntents

/// What the Action Button, Siri and the Shortcuts app run.
/// iOS only lets an app start recording while it is on screen, so this opens the app first.
struct CaptureIdeaIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Idea"
    static let description = IntentDescription("Opens the app and starts recording. Run it again to stop and save.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor
    func perform() async throws -> some IntentResult {
        await CaptureModel.shared.toggle()
        return .result()
    }
}

/// For Back Tap or the share sheet: a shortcut takes a screenshot and hands it over.
struct CaptureScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Screenshot"
    static let description = IntentDescription("Opens the app with a screenshot and starts recording, so you can say why it matters.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Say why \(\.$screenshot) matters") }

    @MainActor
    func perform() async throws -> some IntentResult {
        await CaptureModel.shared.capture(screenshot: screenshot.data)
        return .result()
    }
}

struct IdeaCaptureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIdeaIntent(),
            phrases: [
                "Capture an idea with \(.applicationName)",
                "Start \(.applicationName)",
                "New idea in \(.applicationName)",
            ],
            shortTitle: "Capture Idea",
            systemImageName: "mic.fill"
        )
    }
}
