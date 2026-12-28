import Foundation
import IdeaCore
import Observation

/// Listens to one question for the chat. Nothing of it is kept.
@MainActor
@Observable
final class QuestionListener {
    struct Spoken {
        let words: String
        let recording: Data?
    }

    private(set) var isListening = false
    private(set) var words = ""
    /// How loud the voice is right now, from 0 to 1.
    private(set) var level = 0.0

    @ObservationIgnored private let recorder = SpeechRecorder()
    @ObservationIgnored private let file = URL.temporaryDirectory.appending(path: "question.pcm")
    @ObservationIgnored private var starting: Task<Void, any Error>?

    init() {
        recorder.onChange = { [weak self] in self?.words = $0.text }
        recorder.onLevel = { [weak self] in self?.level = $0 }
    }

    func start(likelyWords: [String]) async throws {
        guard !isListening else { return }
        isListening = true
        words = ""
        let task = Task { try await recorder.start(likelyWords: likelyWords, recording: file) }
        starting = task
        do {
            try await task.value
        } catch {
            isListening = false
            removeFile()
            throw error
        }
    }

    /// Nil when it wasn't listening, or was already stopped.
    func stop() async -> Spoken? {
        guard isListening else { return nil }
        isListening = false
        level = 0
        // A quick second tap comes while the microphone is still starting.
        guard (try? await starting?.value) != nil else { return nil }
        let heard = await recorder.stop().trimmingCharacters(in: .whitespacesAndNewlines)
        let recording = try? Data(contentsOf: file)
        removeFile()
        words = ""
        return Spoken(words: heard, recording: recording)
    }

    func cancel() async { _ = await stop() }

    #if DEBUG
    /// Looks like listening, without a microphone.
    func showSample() { (isListening, words, level) = (true, "What did I want to do in the garden", 0.6) }
    #endif

    private func removeFile() { try? FileManager.default.removeItem(at: file) }
}
