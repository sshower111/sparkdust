import Foundation

/// Something that turns a raw transcript into a tidy note: a model on the user's own Mac, or Claude.
/// Another one can be added without the app noticing.
public protocol IdeaCleaner: Sendable {
    /// The screenshot is a JPEG the idea is about, if there is one.
    func clean(_ transcript: String, screenshot: Data?, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea
    /// Called when an idea is on its way, so nobody waits for what can be done before it arrives.
    func getReady() async
}

extension IdeaCleaner {
    public func getReady() async {}

    public func clean(_ transcript: String, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea {
        try await clean(transcript, screenshot: nil, vault: vault)
    }
}

/// What a cleaner made of an idea. It comes from a model, so nothing in it is
/// trusted until `Note(_:of:vault:)` has checked it.
public struct CleanedIdea: Codable, Hashable, Sendable {
    public var title: String
    /// The idea in a sentence.
    public var summary: String
    /// Everything that was said, without the ums and repetitions.
    public var text: String
    /// Things the speaker said to do. Often empty.
    public var actionItems: [String]
    public var topic: String
    /// Names of existing notes about the same thing.
    public var relatedNotes: [String]
    /// Only a try-out of the microphone, like "test one two three". Missing in ideas stored by older versions.
    public var isTest: Bool?
    /// What the AI saw in the screenshot, kept apart from what the person said.
    public var picture: String?

    public init(
        title: String,
        summary: String,
        text: String,
        actionItems: [String] = [],
        topic: String,
        relatedNotes: [String] = [],
        isTest: Bool? = nil,
        picture: String? = nil
    ) {
        self.title = title
        self.summary = summary
        self.text = text
        self.actionItems = actionItems
        self.topic = topic
        self.relatedNotes = relatedNotes
        self.isTest = isTest
        self.picture = picture
    }
}

/// Why an idea couldn't be tidied, in words the user can act on.
public enum CleanupFailure: LocalizedError, Hashable, Sendable {
    public enum NextStep: Sendable {
        /// Nothing is wrong on the user's side. The same request may work later.
        case tryLater
        /// Trying again won't help until the user does something.
        case needsPerson
    }

    /// Whether the idea should stay on the phone and be tidied later. Anything else is about this one idea,
    /// so it goes into the vault as spoken instead of waiting forever.
    public var isWorthWaitingFor: Bool {
        switch self {
        case .noConnection, .rateLimited, .serviceDown, .keyRefused, .billing, .macUnreachable, .macTrouble: true
        case .noKey, .rejected, .refused, .cutOff, .unreadable: false
        }
    }

    case noKey
    case keyRefused
    /// Out of credit, a payment problem, or the monthly spending limit.
    case billing
    /// Anything else Claude won't accept, with the reason it gave.
    case rejected(reason: String)
    case refused
    case noConnection
    case rateLimited
    case serviceDown
    case cutOff
    case unreadable
    case macUnreachable
    /// The Mac answered, but its AI couldn't. With the reason it gave.
    case macTrouble(reason: String)

    public var nextStep: NextStep {
        switch self {
        case .noKey, .keyRefused, .billing, .rejected, .refused, .macTrouble: .needsPerson
        case .noConnection, .rateLimited, .serviceDown, .cutOff, .unreadable, .macUnreachable: .tryLater
        }
    }

    public var errorDescription: String? {
        switch self {
        case .noKey:
            "To make ideas sparkle, add your Claude API key in Settings."
        case .keyRefused:
            "Claude didn't accept the API key. Check it in Settings, or make a new one at platform.claude.com."
        case .billing:
            "Your Claude account is out of credit or has reached its spending limit. Check Billing at platform.claude.com."
        case .rejected(let reason):
            reason.isEmpty
                ? "Claude didn't accept the request. Check your account at platform.claude.com."
                : "Claude didn't accept the request. It said: \(reason)"
        case .refused:
            "The AI declined to make this idea sparkle, and asking again is unlikely to help. You can edit the note yourself."
        case .noConnection:
            "Claude couldn't be reached. Check the internet connection and try again later."
        case .rateLimited:
            "Too many ideas were sent to Claude at once. Try again in a few minutes."
        case .serviceDown:
            "Claude is busy or having trouble right now. Try again later."
        case .cutOff:
            "Claude's answer was cut off before it was complete. Try again later."
        case .unreadable:
            "The AI's answer couldn't be read. Try again later."
        case .macUnreachable:
            "Your Mac can't be reached. This idea will sparkle when it's back."
        case .macTrouble(let reason):
            reason.isEmpty ? "The AI on your Mac isn't working. Check Ollama there."
                : "The AI on your Mac isn't working. It said: \(reason)"
        }
    }
}
