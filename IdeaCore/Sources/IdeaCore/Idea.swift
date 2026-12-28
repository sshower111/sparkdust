import Foundation

/// One captured thought. It is stored on the phone the moment words arrive,
/// and stays there until a note for it exists in the vault.
public struct Idea: Codable, Identifiable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Still being spoken. Found at launch, it means the app was closed mid-recording.
        case recording
        /// The words are safe on the phone, but no note has been written yet.
        case waiting
        /// The note is in the vault.
        case saved
    }

    public let id: UUID
    public let createdAt: Date
    /// What was said. The phone writes it down first, and the Mac's better ears replace it.
    public var transcript: String
    /// What the phone heard, when the Mac has written the transcript since. Helps to find words the Mac missed.
    public var heardOnPhone: String?
    public var status: Status
    /// The idea is about a picture, which the store keeps next to it.
    public var hasScreenshot: Bool?
    /// What the AI made of the transcript, once it has.
    public var tidy: CleanedIdea?
    /// Where the note landed, relative to the vault, e.g. "Sparkdust/App Ideas/2026-12-28 Gym app.md".
    public var notePath: String?
    /// The note is in the vault on the Mac, and not in the one on this phone.
    public var isOnMac: Bool?
    /// Why the last attempt to save failed, in words the user can act on.
    public var problem: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        transcript: String = "",
        heardOnPhone: String? = nil,
        status: Status = .recording,
        hasScreenshot: Bool? = nil,
        tidy: CleanedIdea? = nil,
        notePath: String? = nil,
        problem: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.transcript = transcript
        self.heardOnPhone = heardOnPhone
        self.status = status
        self.hasScreenshot = hasScreenshot
        self.tidy = tidy
        self.notePath = notePath
        self.problem = problem
    }

    public var hasWords: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A screenshot is worth keeping even when nothing was said about it.
    public var isWorthKeeping: Bool { hasWords || hasScreenshot == true }
}

/// The ideas on one topic, for showing them together.
public struct IdeaTopic: Identifiable, Sendable {
    /// Missing for ideas that aren't sorted yet, and for microphone tests.
    public let name: String?
    public let ideas: [Idea]

    public var id: String { name?.lowercased() ?? "" }

    /// Keeps the order the ideas come in, and so puts the topic with the first one first. Ideas without a topic come last.
    public static func group(_ ideas: [Idea]) -> [IdeaTopic] {
        var topics: [(name: String?, ideas: [Idea])] = []
        for idea in ideas {
            let name = name(for: idea)
            if let place = topics.firstIndex(where: { $0.name?.lowercased() == name?.lowercased() }) {
                topics[place].ideas.append(idea)
            } else {
                topics.append((name, [idea]))
            }
        }
        return (topics.filter { $0.name != nil } + topics.filter { $0.name == nil }).map { IdeaTopic(name: $0.name, ideas: $0.ideas) }
    }

    /// The folder the note is in, or the one it is meant for.
    static func name(for idea: Idea) -> String? {
        if let path = idea.notePath {
            let folders = path.split(separator: "/").dropFirst().dropLast()
            return folders.first.map(String.init)
        }
        guard let tidy = idea.tidy, tidy.isTest != true else { return nil }
        let topic = tidy.topic.trimmingCharacters(in: .whitespacesAndNewlines)
        return topic.isEmpty ? nil : topic
    }
}
