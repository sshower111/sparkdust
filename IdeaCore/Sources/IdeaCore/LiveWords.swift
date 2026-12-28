import Foundation

/// The words on screen while someone speaks. The speech engine keeps revising its guess, and each word
/// that survives a revision keeps its identity, so the screen only has to change the ones that differ.
public struct LiveWords: Hashable, Sendable {
    public struct Word: Identifiable, Hashable, Sendable {
        public let id: Int
        public fileprivate(set) var text: String
        /// The engine won't change it anymore.
        public fileprivate(set) var isSettled: Bool
    }

    public private(set) var words: [Word] = []
    private var nextID = 0

    public init() {}

    public mutating func update(to transcript: Transcript) {
        let settled = Self.split(transcript.settled)
        let texts = settled + Self.split(transcript.guess)

        // Most updates only touch the end, so what is the same at the start is skipped.
        var start = 0
        while start < words.count, start < texts.count, words[start].text == texts[start] { start += 1 }

        let old = Array(words[start...])
        let new = Array(texts[start...])
        // A capital or a comma that appears later doesn't make it another word.
        let changes = new.map(Self.key).difference(from: old.map { Self.key($0.text) })
        var kept = old
        for case .remove(let offset, _, _) in changes.removals.reversed() { kept.remove(at: offset) }
        for case .insert(let offset, _, _) in changes.insertions {
            kept.insert(Word(id: nextID, text: new[offset], isSettled: false), at: offset)
            nextID += 1
        }
        words.replaceSubrange(start..., with: kept)

        for index in words.indices {
            words[index].text = texts[index]
            words[index].isSettled = index < settled.count
        }
    }

    private static func split(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func key(_ word: String) -> String {
        let letters = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? word : letters
    }
}
