import Foundation

/// The words of a recording as they come in. The speech engine first guesses at
/// a phrase, then settles on it, so the two are kept apart.
public struct Transcript: Hashable, Sendable {
    public private(set) var settled = ""
    public private(set) var guess = ""

    public init() {}

    public var text: String { Self.join(settled, guess) }

    public mutating func add(_ words: String, isFinal: Bool) {
        if isFinal {
            settled = Self.join(settled, words)
            guess = ""
        } else {
            guess = words
        }
    }

    private static func join(_ first: String, _ second: String) -> String {
        let second = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if first.isEmpty { return second }
        if second.isEmpty { return first }
        return first + " " + second
    }
}
