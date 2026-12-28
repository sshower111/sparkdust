import Foundation

/// Finds ideas while someone types. No AI, so it is instant and works without the Mac.
public struct IdeaSearch: Sendable {
    /// Ideas on what was typed: it is in the title or the topic, or comes up more than once. The best match first.
    public let about: [Idea]
    /// Ideas that only name it in passing, like pork on a shopping list.
    public let mentions: [Idea]

    public var isEmpty: Bool { about.isEmpty && mentions.isEmpty }

    /// The words of all ideas, taken apart once, so searching again with every letter stays quick.
    public struct Index: Sendable {
        fileprivate let entries: [(idea: Idea, title: [Word], topic: [Word], text: [Word], summary: [Word])]

        public init(_ ideas: [Idea]) {
            entries = ideas.map { idea in
                // The real folder counts, and only then the topic the AI had in mind.
                (idea, written(idea.tidy?.title ?? ""), written(IdeaTopic.name(for: idea) ?? ""),
                 written(idea.tidy.map { ([$0.text, $0.picture ?? ""] + $0.actionItems).joined(separator: "\n") } ?? idea.transcript),
                 written(idea.tidy?.summary ?? ""))
            }
        }
    }

    public init(_ typed: String, in ideas: [Idea]) { self.init(typed, in: Index(ideas)) }

    /// Every word has to be in an idea, or at least the start of it, as the last one may still be being typed.
    /// Among equals, the ideas stay in the order they come in.
    public init(_ typed: String, in index: Index) {
        let all = Self.words(in: typed)
        // "the pork" is about pork.
        let telling = all.filter { !OllamaCleaner.common.contains($0) }
        let wanted = telling.isEmpty ? all : telling
        guard !wanted.isEmpty else { (about, mentions) = ([], []); return }
        let typedWords = wanted.map(TypedWord.init)

        var found: [(idea: Idea, score: Int, isAbout: Bool)] = []
        for (idea, title, topic, text, summary) in index.entries {
            var score = 0, isAbout = false, hasAll = true
            for word in typedWords {
                let isInTitle = title.contains { word.matches($0) }
                let isInTopic = topic.contains { word.matches($0) }
                // The summary only repeats the text, so counting it too would make every mention look like two.
                let times = text.count { word.matches($0) }
                guard isInTitle || isInTopic || times > 0 || summary.contains(where: { word.matches($0) }) else { hasAll = false; break }
                score += (isInTitle ? 10 : 0) + (isInTopic ? 5 : 0) + min(times, 4)
                isAbout = isAbout || isInTitle || isInTopic || times > 1
            }
            if hasAll { found.append((idea, score, isAbout)) }
        }
        let ranked = found.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)
        about = ranked.filter(\.isAbout).map(\.idea)
        mentions = ranked.filter { !$0.isAbout }.map(\.idea)
    }

    /// Whether there is anything to look for, and not just spaces or dots.
    public static func canSearch(_ typed: String) -> Bool { !words(in: typed).isEmpty }

    /// A word as it is written, and for "Wi-Fi" also "wi", "fi" and "wifi".
    fileprivate typealias Word = [String]

    /// "tomat" finds "tomatoes", and "tomatoes" finds "tomato".
    private struct TypedWord {
        let letters: [UInt8]
        let text: String
        let isAnywhere: Bool
        /// "tomatoes" without its "es", and so on.
        let shorter: [[UInt8]]

        init(_ typed: String) {
            text = typed
            letters = Array(typed.utf8)
            isAnywhere = typed.unicodeScalars.contains(where: IdeaSearch.standsAlone)
            shorter = ["s", "es", "ing"].filter { typed.hasSuffix($0) && typed.count - $0.count > 2 }.map { Array(typed.dropLast($0.count).utf8) }
        }

        func matches(_ word: Word) -> Bool {
            word.contains { form in
                form.utf8.starts(with: letters) || shorter.contains { form.utf8.elementsEqual($0) } || (isAnywhere && form.contains(text))
            }
        }
    }

    /// Chinese, Japanese, Korean and Thai have no spaces to tell where a word starts, and emoji don't need any.
    fileprivate static func standsAlone(_ sign: Unicode.Scalar) -> Bool {
        (0x2E80...0xD7FF).contains(sign.value) || (0x0E00...0x0EFF).contains(sign.value) || sign.properties.isIdeographic || sign.properties.isEmojiPresentation
    }

    private static func words(in typed: String) -> [String] {
        folded(typed).unicodeScalars.split { !isPartOfWord($0) }.map { String($0) }
    }

    fileprivate static func written(_ text: String) -> [Word] {
        folded(text).unicodeScalars.split { !isPartOfWord($0) && $0 != "-" }.compactMap { word in
            guard word.contains("-") else { return [String(word)] }
            let parts = word.split(separator: "-").map { String($0) }
            return parts.isEmpty ? nil : parts.count == 1 ? parts : parts + [parts.joined()]
        }
    }

    private static func isPartOfWord(_ sign: Unicode.Scalar) -> Bool {
        if sign.isASCII { return (97...122).contains(sign.value) || (48...57).contains(sign.value) || (65...90).contains(sign.value) }
        return sign.properties.isAlphabetic || sign.properties.numericType != nil || standsAlone(sign)
    }

    /// Without capitals, accents and apostrophes, so "cafe" finds "Café" and "dont" finds "Don't".
    private static func folded(_ text: String) -> String {
        let isPlain = text.utf8.allSatisfy { $0 < 128 }
        let folded = isPlain ? text.lowercased()
            : text.replacing("ß", with: "ss").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var scalars = folded.unicodeScalars
        scalars.removeAll { $0 == "'" || $0 == "’" || $0 == "‘" }
        return String(scalars)
    }
}
