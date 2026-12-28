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
    public var transcript: String
    public var status: Status
    /// What the AI made of the transcript, once it has. The transcript itself never changes.
    public var tidy: CleanedIdea?
    /// Where the note landed, relative to the vault, e.g. "Sparkdust/App Ideas/2026-12-28 Gym app.md".
    public var notePath: String?
    /// Why the last attempt to save failed, in words the user can act on.
    public var problem: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        transcript: String = "",
        status: Status = .recording,
        tidy: CleanedIdea? = nil,
        notePath: String? = nil,
        problem: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.transcript = transcript
        self.status = status
        self.tidy = tidy
        self.notePath = notePath
        self.problem = problem
    }

    public var hasWords: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The ideas of one day, for showing them under a heading.
public struct IdeaDay: Identifiable, Sendable {
    public let id: Date
    public let ideas: [Idea]

    /// Keeps the order the ideas come in.
    public static func group(_ ideas: [Idea], calendar: Calendar = .current) -> [IdeaDay] {
        var days: [(Date, [Idea])] = []
        for idea in ideas {
            let day = calendar.startOfDay(for: idea.createdAt)
            if days.last?.0 == day { days[days.count - 1].1.append(idea) } else { days.append((day, [idea])) }
        }
        return days.map { IdeaDay(id: $0.0, ideas: $0.1) }
    }
}
