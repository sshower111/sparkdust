import IdeaCore
import Observation
import SwiftUI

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
    /// The picture the current idea is about.
    private(set) var screenshot: UIImage?
    /// How loud the voice is right now, from 0 to 1.
    private(set) var level = 0.0
    private(set) var ideas: [Idea] = []
    /// The idea that was just captured, shown as soon as recording stops.
    private(set) var finished: Idea.ID?
    /// The vault folder on this phone, if one was chosen.
    private(set) var phoneVault = VaultFolder.name
    /// The vault on the Mac, while notes are kept there.
    private(set) var macVault = UserDefaults.standard.string(forKey: macVaultKey)
    /// The vault that gets the notes. Nil if there is none yet.
    var vaultName: String? { macVault ?? phoneVault }
    var vault: NoteVault {
        if macVault != nil, let mac { .onMac(MacVault(server: mac)) } else { .onPhone }
    }
    /// The Mac that tidies ideas with its own AI. Without one, a Claude key does it. Without either, notes are saved as spoken.
    private(set) var mac = UserDefaults.standard.string(forKey: macKey).flatMap(OllamaCleaner.server)
    private(set) var hasKey = false
    /// The topic folders seen last, whose names are likely to be spoken again.
    @ObservationIgnored private var topics = UserDefaults.standard.stringArray(forKey: topicsKey) ?? []
    /// The idea the AI is working on right now.
    private(set) var tidying: Idea.ID?
    var message: String?
    /// Something good to know that needs no answer. It goes away by itself, or with the next recording.
    private(set) var notice: String? {
        didSet {
            noticeEnd?.cancel()
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice).post()
            noticeEnd = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(4))) != nil else { return }
                self?.notice = nil
            }
        }
    }
    /// Listens to questions for the chat.
    let question = QuestionListener()
    /// The microphone is switched off for this app, which only the Settings app can change.
    private(set) var needsMicrophone = false

    private static let nothingHeard = "Nothing heard, so nothing was saved"
    private static let macKey = "macAddress"
    private static let topicsKey = "topics"
    private static let macVaultKey = "macVault"
    /// Set once it is decided where notes are kept, by the app or in Settings.
    private static let placeKey = "keepsNotesOnMac"
    @ObservationIgnored private let store: IdeaStore
    @ObservationIgnored private let recorder = SpeechRecorder()
    @ObservationIgnored private let keys: any KeyStore = KeychainKeyStore()
    @ObservationIgnored private var current: Idea?
    @ObservationIgnored private var drafts: Task<Void, Never>?
    @ObservationIgnored private var lastDraft = Date.distantPast
    @ObservationIgnored private var isSavingNotes = false
    @ObservationIgnored private var noticeEnd: Task<Void, Never>?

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

    /// Someone shared a screenshot. The recording starts at once, to say why it matters.
    func capture(screenshot data: Data) async {
        guard phase == .idle else {
            message = "Finish the current idea first, then share the screenshot again."
            return
        }
        guard let picture = Screenshot.prepared(from: data) else {
            message = "That isn't a picture \(appName) can read."
            return
        }
        await start(with: picture)
    }

    func start(with picture: Data? = nil) async {
        guard phase == .idle else { return }
        phase = .preparing
        transcript = Transcript()
        message = nil
        notice = nil
        // There is only one microphone, and an idea goes first.
        await question.cancel()
        needsMicrophone = false
        finished = nil
        let idea = Idea(hasScreenshot: picture == nil ? nil : true)
        current = idea
        screenshot = picture.flatMap(UIImage.init)
        do {
            if let picture {
                // Safe on the phone before anything else happens.
                try await store.saveScreenshot(picture, for: idea.id)
                try await store.save(idea)
            }
            // Only a Mac can write up the recording, so without one it isn't kept.
            try await recorder.start(likelyWords: LikelyWords.list(topics: topics), recording: mac == nil ? nil : store.recordingFile(for: idea.id))
            phase = .recording(since: Date())
            UIApplication.shared.isIdleTimerDisabled = true
            if let cleaner = try? cleaner() { Task { await cleaner.getReady() } }
        } catch {
            current = nil
            screenshot = nil
            await store.deleteRecording(for: idea.id)
            // A screenshot is kept even when it can't be talked about.
            if picture != nil {
                try? await store.recoverInterrupted()
                await reload()
            }
            phase = .idle
            needsMicrophone = (error as? SpeechRecorder.Failure) == .microphoneDenied
            message = error.localizedDescription
            if picture != nil { await saveWaitingNotes() }
        }
    }

    /// A recording that ended by itself comes with the `reason`, which is shown right away and not after the tidying.
    func finish(because reason: String? = nil) async {
        guard case .recording = phase, var idea = current else { return }
        let time = BackgroundTime(for: "Saving an idea")
        defer { time.end() }

        idea.transcript = await stopRecording()
        if !idea.hasWords { await store.deleteRecording(for: idea.id) }
        do {
            if idea.isWorthKeeping {
                idea.status = .waiting
                try await store.save(idea)
            } else {
                try await store.delete(idea.id)
                notice = Self.nothingHeard
            }
            if idea.isWorthKeeping, let reason { message = reason }
        } catch {
            message = "This idea couldn't be stored on the phone: \(error.localizedDescription)"
        }
        await reload()
        finished = ideas.first { $0.id == idea.id }?.id
        phase = .idle
        screenshot = nil
        await saveWaitingNotes()
    }

    /// The finished note is on screen, so the brain can form again.
    func didShowFinished() { finished = nil }

    func discard() async {
        guard case .recording = phase, let idea = current else { return }
        _ = await stopRecording()
        try? await store.delete(idea.id)
        phase = .idle
        screenshot = nil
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
        await finish(because: error.map { "Recording stopped early: \($0.localizedDescription) What you said until then is saved." })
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
            phoneVault = VaultFolder.name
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
        keepNotes(inMacVault: nil)
        UserDefaults.standard.removeObject(forKey: Self.placeKey)
        await saveWaitingNotes()
    }

    func keepNotes(onMac: Bool) async {
        do {
            guard let mac else { return }
            keepNotes(inMacVault: onMac ? try await MacVault(server: mac).name() : nil)
            await saveWaitingNotes()
        } catch {
            message = error.localizedDescription
        }
    }

    private func keepNotes(inMacVault name: String?) {
        macVault = name
        UserDefaults.standard.set(name, forKey: Self.macVaultKey)
        UserDefaults.standard.set(name != nil, forKey: Self.placeKey)
    }

    /// A Mac with a vault gets the notes without being asked, so nothing has to be synced. Settings can change it back.
    private func findMacVault() async {
        guard let mac, UserDefaults.standard.object(forKey: Self.placeKey) == nil,
              let name = try? await MacVault(server: mac).name(), mac == self.mac else { return }
        keepNotes(inMacVault: name)
    }

    private func cleaner() throws -> any IdeaCleaner {
        if let mac { return OllamaCleaner(server: mac) }
        return ClaudeCleaner(apiKey: try keys.read())
    }

    func saveWaitingNotes() async {
        guard !isSavingNotes else { return }
        isSavingNotes = true
        defer { isSavingNotes = false }
        await findMacVault()
        var tried: Set<Idea.ID> = []
        // Looks again each time, so an idea finished during a slow cleanup is picked up too. Oldest first.
        while var idea = ideas.last(where: { $0.status == .waiting && !tried.contains($0.id) }) {
            tried.insert(idea.id)
            // Until the note is in the vault, so its page changes only once.
            if idea.tidy == nil { tidying = idea.id }
            defer { tidying = nil }
            var mustWait = false
            do {
                let place = self.vault
                let vault = try await place.contents()
                let picture = idea.hasScreenshot == true ? await store.screenshot(for: idea.id) : nil
                topics = vault.topics
                UserDefaults.standard.set(topics, forKey: Self.topicsKey)
                if idea.tidy == nil {
                    do {
                        try await listenAgain(to: &idea)
                        idea.tidy = try await cleaner().clean(idea.transcript, screenshot: picture, vault: vault)
                    } catch let failure as CleanupFailure where !failure.isWorthWaitingFor {
                        // The note is saved as spoken.
                    } catch {
                        mustWait = true
                        throw error
                    }
                }
                // It may have been removed in the meantime.
                guard ideas.contains(where: { $0.id == idea.id }) else { continue }
                idea.notePath = try await place.write(idea.tidy.map { Note($0, of: idea, vault: vault, picture: picture) } ?? Note(plain: idea, picture: picture))
                if case .onMac = place { idea.isOnMac = true }
                idea.status = .saved
                idea.problem = nil
            } catch {
                if error as? CleanupFailure == .macUnreachable { mustWait = true }
                idea.problem = error.localizedDescription
            }
            guard ideas.contains(where: { $0.id == idea.id }) else { continue }
            try? await store.save(idea)
            await reload()
            // The next idea would run into the same trouble.
            if mustWait { break }
        }
    }

    /// The Mac hears better than the phone, so its words replace the phone's. The recording is deleted right after.
    private func listenAgain(to idea: inout Idea) async throws(CleanupFailure) {
        guard let recording = await store.recording(for: idea.id) else { return }
        if let mac {
            do {
                let words = try await MacListener(server: mac).words(in: recording, likelyWords: LikelyWords.list(topics: topics))
                if !words.isEmpty {
                    let phone = idea.transcript
                    idea.heardOnPhone = phone
                    // The Mac's words are good enough on their own when the AI can't compare the two.
                    idea.transcript = (try? await SecondHearing(server: mac).merge(phone, into: words)) ?? words
                }
            } catch .macUnreachable {
                throw .macUnreachable
            } catch {
                // The phone's words will do.
            }
        }
        // It may have been removed in the meantime, together with its recording.
        guard ideas.contains(where: { $0.id == idea.id }), (try? await store.save(idea)) != nil else { return }
        await store.deleteRecording(for: idea.id)
    }

    /// Starts listening to a question. What goes wrong is said in words.
    func startQuestion() async -> String? {
        guard phase == .idle else { return nil }
        do {
            try await question.start(likelyWords: LikelyWords.list(topics: topics))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// What was asked, as the Mac heard it, or as the phone did if the Mac can't listen.
    func betterWords(for spoken: QuestionListener.Spoken) async -> String {
        guard let mac, let recording = spoken.recording else { return spoken.words }
        let words = try? await MacListener(server: mac).words(in: recording, likelyWords: LikelyWords.list(topics: topics))
        return words.flatMap { $0.isEmpty ? nil : $0 } ?? spoken.words
    }

    func picture(of idea: Idea) async -> UIImage? {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "sample") != nil { return idea.hasScreenshot == true ? Self.samplePicture : nil }
        #endif
        guard idea.hasScreenshot == true else { return nil }
        return await store.screenshot(for: idea.id).flatMap(UIImage.init)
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
        phoneVault = "Ideas Vault"
        mac = URL(string: "http://localhost:11434")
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
                 // The pictures in the README show the usual case.
                 status: screen == "note" ? .saved : .waiting,
                 problem: screen == "note" ? nil : "The vault folder can't be opened. Choose it again in Settings."),
        ]
        if screen == "ideas" {
            let more: [(String, String, String)] = [
                ("Garden", "Tomatoes on the left side", "The left side of the balcony gets sun until two, so the tomatoes go there."),
                ("App Ideas", "Map of coffee places", "A map of every cafe I liked, with one line on why."),
                ("Garden", "Herb ladder by the railing", "An old ladder could hold basil, mint and thyme."),
                ("Travel", "Night train to Vienna", "Take the night train and see the big wheel after dark."),
                ("App Ideas", "Kettle that sends a message", "The phone listens for the kettle and tells me when the water boils."),
                ("Garden", "Swap seeds with neighbors", "A small box in the hallway where everyone can leave and take seeds."),
                ("App Ideas", "Photos sorted by weather", "Group pictures by the weather instead of the date."),
                ("Home", "Shopping for Saturday", "Buy onions, pork, rice and dish soap."),
                ("Cooking", "Slow pork ramen", "Cook the pork overnight, so the broth is ready by noon."),
                ("Cooking", "Dumplings for the freezer", "Fill half with pork and half with cabbage. The pork ones need two more minutes."),
                ("Garden", "Rain barrel", "Collect rain for the pots, if the balcony can hold the weight."),
            ]
            ideas += more.enumerated().map { index, idea in
                Idea(createdAt: .now.addingTimeInterval(-86400 * Double(index + 1) - 60), transcript: idea.2, status: .saved,
                     tidy: CleanedIdea(title: idea.1, summary: idea.2, text: idea.2, topic: idea.0), notePath: "Sparkdust/\(idea.0)/\(idea.1).md")
            }
            ideas.sort { $0.createdAt > $1.createdAt }
        }
        if UserDefaults.standard.bool(forKey: "picture") { ideas[0].hasScreenshot = true }
        switch screen {
        case "note":
            transcript.add(ideas[0].transcript, isFinal: true)
            phase = .recording(since: .now)
            Task {
                try? await Task.sleep(for: .seconds(2))
                finished = ideas[0].id
                phase = .idle
            }
        case "tidying":
            let tidy = ideas[0].tidy
            (ideas[0].tidy, ideas[0].status, tidying) = (nil, .waiting, ideas[0].id)
            finished = ideas[0].id
            Task {
                try? await Task.sleep(for: .seconds(6))
                (ideas[0].tidy, ideas[0].status, tidying) = (tidy, .saved, nil)
            }
        case "empty": notice = Self.nothingHeard
        case "listening": question.showSample()
        case "recording", "screenshot":
            if screen == "screenshot" { screenshot = Self.samplePicture }
            // `-long 14` repeats the sentence that often.
            for _ in 0..<max(1, UserDefaults.standard.integer(forKey: "long")) { transcript.add("Gym app that times the rest between sets.", isFinal: true) }
            transcript.add("It should learn how long", isFinal: false)
            phase = .recording(since: .now)
            if UserDefaults.standard.bool(forKey: "revise") { reviseSample() }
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

    /// A made-up checkout page.
    static let samplePicture = UIGraphicsImageRenderer(size: CGSize(width: 390, height: 844)).image { page in
        UIColor.white.setFill()
        page.fill(CGRect(x: 0, y: 0, width: 390, height: 844))
        for (row, line) in ["Lantern Shop", "Paper lantern, set of 3   $18.00", "Shipping   $4.50", "Total   $22.50"].enumerated() {
            (line as NSString).draw(at: CGPoint(x: 28, y: 90 + row * 56), withAttributes: [.font: UIFont.systemFont(ofSize: row == 0 ? 30 : 20, weight: .medium)])
        }
        UIColor.systemGreen.setFill()
        UIBezierPath(roundedRect: CGRect(x: 28, y: 360, width: 334, height: 60), cornerRadius: 14).fill()
    }

    /// Changes its mind the way the speech engine does.
    private func reviseSample() {
        let guesses = [
            "I", "I want", "I want short", "I want short goods", "I want short goods in", "I want short goods in sport",
            "I want short goods in sport dust", "I want shortcuts in Sparkdust", "I want shortcuts in Sparkdust so",
            "I want shortcuts in Sparkdust, so I can", "I want shortcuts in Sparkdust, so I can start",
            "I want shortcuts in Sparkdust, so I can start talking write", "I want shortcuts in Sparkdust, so I can start talking right away.",
        ]
        Task {
            for _ in 0..<20 {
                for guess in guesses {
                    transcript.add(guess, isFinal: guess == guesses.last)
                    try? await Task.sleep(for: .milliseconds(450))
                }
            }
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
