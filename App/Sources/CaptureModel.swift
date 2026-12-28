import IdeaCore
import Observation
import UIKit

/// Runs a capture from the first word to the note in the vault.
@MainActor
@Observable
final class CaptureModel {
    static let shared = CaptureModel()

    enum Phase: Equatable {
        case idle
        case preparing
        case recording(since: Date)
        case finishing
    }

    private(set) var phase: Phase = .idle
    private(set) var transcript = Transcript()
    /// How loud the voice is right now, from 0 to 1.
    private(set) var level = 0.0
    private(set) var ideas: [Idea] = []
    /// The idea that was just captured, shown as soon as recording stops.
    private(set) var finished: Idea.ID?
    private(set) var vaultName = VaultFolder.name
    /// The Mac that tidies ideas with its own AI. Without one, a Claude key does it. Without either, notes are saved as spoken.
    private(set) var mac = UserDefaults.standard.string(forKey: macKey).flatMap(OllamaCleaner.server)
    private(set) var hasKey = false
    /// The idea the AI is working on right now.
    private(set) var tidying: Idea.ID?
    var message: String?
    /// The microphone is switched off for this app, which only the Settings app can change.
    private(set) var needsMicrophone = false

    private static let macKey = "macAddress"
    @ObservationIgnored private let store: IdeaStore
    @ObservationIgnored private let recorder = SpeechRecorder()
    @ObservationIgnored private let keys: any KeyStore = KeychainKeyStore()
    @ObservationIgnored private var current: Idea?
    @ObservationIgnored private var drafts: Task<Void, Never>?
    @ObservationIgnored private var lastDraft = Date.distantPast
    @ObservationIgnored private var isSavingNotes = false

    private init() {
        do {
            store = try IdeaStore(folder: .applicationSupportDirectory.appending(path: "Ideas"))
        } catch {
            fatalError("The app's own storage can't be opened: \(error)")
        }
        hasKey = (try? keys.read()) != nil
        #if DEBUG
        // Samples must never be written to the phone or a vault.
        isSavingNotes = UserDefaults.standard.string(forKey: "sample") != nil
        #endif
        recorder.onChange = { [weak self] in self?.heard($0) }
        recorder.onLevel = { [weak self] in self?.level = $0 }
        recorder.onCutOff = { [weak self] error in
            Task { await self?.cutOff(by: error) }
        }
    }

    /// Called once at launch: picks up anything a previous run left unfinished.
    func resume() async {
        #if DEBUG
        if let screen = UserDefaults.standard.string(forKey: "sample") { return showSample(screen) }
        #endif
        // A capture may already be running if the Action Button launched the app.
        if phase == .idle { try? await store.recoverInterrupted() }
        await reload()
        await saveWaitingNotes()
        try? await SpeechRecorder.prepareModel()
    }

    // MARK: - Capturing

    /// The Action Button starts a capture, and a second press ends it.
    func toggle() async {
        switch phase {
        case .idle: await start()
        case .recording: await finish()
        case .preparing, .finishing: break
        }
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .preparing
        transcript = Transcript()
        message = nil
        needsMicrophone = false
        finished = nil
        let idea = Idea()
        current = idea
        do {
            try await recorder.start()
            phase = .recording(since: Date())
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            current = nil
            phase = .idle
            needsMicrophone = (error as? SpeechRecorder.Failure) == .microphoneDenied
            message = error.localizedDescription
        }
    }

    func finish() async {
        guard case .recording = phase, var idea = current else { return }
        let time = BackgroundTime(for: "Saving an idea")
        defer { time.end() }

        idea.transcript = await stopRecording()
        do {
            if idea.hasWords {
                idea.status = .waiting
                try await store.save(idea)
            } else {
                try await store.delete(idea.id)
                message = "No words were heard, so nothing was saved."
            }
        } catch {
            message = "This idea couldn't be stored on the phone: \(error.localizedDescription)"
        }
        await reload()
        finished = ideas.first { $0.id == idea.id }?.id
        phase = .idle
        await saveWaitingNotes()
    }

    /// The finished note is on screen, so the brain can form again.
    func didShowFinished() { finished = nil }

    func discard() async {
        guard case .recording = phase, let idea = current else { return }
        _ = await stopRecording()
        try? await store.delete(idea.id)
        phase = .idle
        await reload()
    }

    private func stopRecording() async -> String {
        phase = .finishing
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        let text = await recorder.stop()
        current = nil
        // An older draft must not land on top of the finished idea.
        await drafts?.value
        drafts = nil
        return text
    }

    private func cutOff(by error: (any Error)?) async {
        guard case .recording = phase else { return }
        await finish()
        if let error {
            message = "Recording stopped early: \(error.localizedDescription) What you said until then is saved."
        }
    }

    /// Keeps a copy on disk while the user is still talking, so a crash costs a few words at most.
    private func heard(_ update: Transcript) {
        let settledMore = update.settled != transcript.settled
        transcript = update
        guard var idea = current, settledMore || lastDraft.timeIntervalSinceNow < -2 else { return }
        lastDraft = Date()
        idea.transcript = update.text
        drafts = Task { [drafts, store, idea] in
            await drafts?.value
            try? await store.save(idea)
        }
    }

    // MARK: - Saving to the vault

    func chooseVault(_ url: URL) async {
        do {
            try VaultFolder.choose(url)
            vaultName = VaultFolder.name
            await saveWaitingNotes()
        } catch {
            message = error.localizedDescription
        }
    }

    /// An empty key removes the stored one.
    func saveKey(_ key: String) async {
        do {
            try keys.save(key)
            hasKey = try keys.read() != nil
            await saveWaitingNotes()
        } catch {
            message = error.localizedDescription
        }
    }

    /// An empty address disconnects the Mac.
    func saveMac(_ address: String) async {
        let new = OllamaCleaner.server(from: address)
        if new == nil, !address.isEmpty {
            message = "That doesn't look like an address. It should look like mac-mini.example.ts.net."
            return
        }
        mac = new
        UserDefaults.standard.set(new?.absoluteString, forKey: Self.macKey)
        await saveWaitingNotes()
    }

    private func cleaner() throws -> any IdeaCleaner {
        if let mac { return OllamaCleaner(server: mac) }
        return ClaudeCleaner(apiKey: try keys.read())
    }

    func saveWaitingNotes() async {
        guard !isSavingNotes else { return }
        isSavingNotes = true
        defer { isSavingNotes = false }
        var tried: Set<Idea.ID> = []
        // Looks again each time, so an idea finished during a slow cleanup is picked up too. Oldest first.
        while var idea = ideas.last(where: { $0.status == .waiting && !tried.contains($0.id) }) {
            tried.insert(idea.id)
            var mustWait = false
            do {
                let vault = try await VaultFolder.contents()
                if idea.tidy == nil {
                    do {
                        tidying = idea.id
                        defer { tidying = nil }
                        idea.tidy = try await cleaner().clean(idea.transcript, vault: vault)
                    } catch let failure as CleanupFailure where !failure.isWorthWaitingFor {
                        // The note is saved as spoken.
                    } catch {
                        mustWait = true
                        throw error
                    }
                }
                // It may have been removed in the meantime.
                guard ideas.contains(where: { $0.id == idea.id }) else { continue }
                idea.notePath = try await VaultFolder.write(idea.tidy.map { Note($0, of: idea, vault: vault) } ?? Note(plain: idea))
                idea.status = .saved
                idea.problem = nil
            } catch {
                idea.problem = error.localizedDescription
            }
            guard ideas.contains(where: { $0.id == idea.id }) else { continue }
            try? await store.save(idea)
            await reload()
            // The next idea would run into the same trouble.
            if mustWait { break }
        }
    }

    /// Removes the phone's copy. A note that is already in the vault stays there.
    func remove(_ idea: Idea) async {
        try? await store.delete(idea.id)
        await reload()
    }

    private func reload() async {
        ideas = ((try? await store.all()) ?? ideas).filter { $0.status != .recording }
    }
}

#if DEBUG
/// Made-up content for looking at screens in the simulator, e.g. launched with `-sample recording`.
/// It only lives in memory.
extension CaptureModel {
    private func showSample(_ screen: String) {
        vaultName = "Ideas Vault"
        ideas = [
            Idea(transcript: "Gym app that times the rest between sets, and learns how long I really need after each exercise.",
                 status: .saved,
                 tidy: CleanedIdea(title: "Gym app for rest times",
                                   summary: "An app that times the rest between sets and learns how long each exercise needs.",
                                   text: "A gym app that times the rest between sets. It should learn how long I really need after each exercise.\n\nMaybe it could work with the Watch, so I don't have to touch the phone.",
                                   actionItems: ["Check whether Apple Watch can detect the end of a set"], topic: "App Ideas"),
                 notePath: "Sparkdust/App Ideas/2026-12-28 Gym app for rest times.md"),
            Idea(createdAt: .now.addingTimeInterval(-1800), transcript: "Ask why I took a screenshot, so I still know the next day.",
                 status: .saved, notePath: "Sparkdust/2026-12-28 Screenshots.md"),
            Idea(createdAt: .now.addingTimeInterval(-86400), transcript: "A map of every coffee place I liked, with one line on why.",
                 status: .waiting, problem: "The vault folder can't be opened. Choose it again in Settings."),
        ]
        switch screen {
        case "note":
            transcript.add(ideas[0].transcript, isFinal: true)
            phase = .recording(since: .now)
            Task {
                try? await Task.sleep(for: .seconds(2))
                finished = ideas[0].id
                phase = .idle
            }
        case "recording":
            let isLong = UserDefaults.standard.bool(forKey: "long")
            for _ in 0..<(isLong ? 14 : 1) { transcript.add("Gym app that times the rest between sets.", isFinal: true) }
            transcript.add("It should learn how long", isFinal: false)
            phase = .recording(since: .now)
            if UserDefaults.standard.bool(forKey: "quiet") { break }
            Task {
                // Rises and falls roughly like a voice.
                for step in 0... {
                    let time = Double(step) / 12
                    level = max(0, sin(time * 1.3)) * (0.6 + 0.4 * abs(sin(time * 5)))
                    try? await Task.sleep(for: .milliseconds(83))
                }
            }
        default: break
        }
    }
}
#endif

/// Asks iOS for a little time to finish when the user leaves the app right after stopping.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(for name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
