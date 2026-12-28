import Foundation

extension Note {
    /// The tidy version of an idea. The original words stay in the app, where they can be compared.
    public init(_ cleaned: CleanedIdea, of idea: Idea, vault: VaultContents, picture: Data? = nil) {
        var parts: [String] = []

        let paragraphs = Self.paragraphs(of: cleaned.text)
        let summary = Self.plainLine(cleaned.summary, limit: 500)
        // A short idea is its own summary.
        if !summary.isEmpty, paragraphs != [summary] { parts.append("> \(summary)") }
        // Without a usable text, the words as spoken are better than none.
        parts += paragraphs.isEmpty ? [idea.transcript.trimmingCharacters(in: .whitespacesAndNewlines)] : paragraphs

        let seen = Self.plainLine(cleaned.picture ?? "", limit: 600)
        // Without spoken words, the text is already about the picture.
        if picture != nil, idea.hasWords, !seen.isEmpty { parts.append("## In the screenshot\n\n" + seen) }

        let actions = cleaned.actionItems.map { Self.plainLine($0, limit: 200) }.filter { !$0.isEmpty }
        if !actions.isEmpty {
            parts.append("## Action items\n\n" + actions.prefix(20).map { "- [ ] \($0)" }.joined(separator: "\n"))
        }

        let related = Self.known(cleaned.relatedNotes, in: vault.notes)
        if !related.isEmpty {
            parts.append("## Related\n\n" + related.prefix(5).map { "- [[\($0)]]" }.joined(separator: "\n"))
        }

        self.init(
            title: Self.safeName(cleaned.title, limit: 60) ?? Self.title(from: idea.transcript.trimmingCharacters(in: .whitespacesAndNewlines)),
            // A microphone test is kept, but it shouldn't clutter a real topic.
            topic: cleaned.isTest == true ? Self.noTopic : Self.topic(cleaned.topic, existing: vault.topics),
            body: parts.joined(separator: "\n\n"),
            date: idea.createdAt,
            picture: picture
        )
    }

    /// Each paragraph or list as Markdown.
    private static func paragraphs(of text: String) -> [String] {
        TextBlock.blocks(of: text).map { block in
            switch block {
            case .paragraph(let text): plainLine(text, limit: .max)
            case .list(let items, let numbered):
                items.enumerated().map { (numbered ? "\($0.offset + 1). " : "- ") + plainLine($0.element, limit: .max) }.joined(separator: "\n")
            }
        }.filter { !$0.isEmpty }
    }

    /// An existing folder keeps its own spelling, so "gym" doesn't end up next to "Gym".
    private static func topic(_ name: String, existing: [String]) -> String {
        if let match = known([name], in: existing).first { return match }
        // The folder for pictures isn't a topic.
        guard let new = safeName(name, limit: 40), new.caseInsensitiveCompare(attachments) != .orderedSame else { return noTopic }
        return known([new], in: existing).first ?? new
    }

    /// The names that are really in the list, spelled as in the list, each one once.
    private static func known(_ names: [String], in list: [String]) -> [String] {
        var found: [String] = []
        for name in names {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let match = list.first { $0 == name } ?? list.first { $0.caseInsensitiveCompare(name) == .orderedSame }
            if let match, !found.contains(match) { found.append(match) }
        }
        return found
    }

    /// Nil when nothing usable is left, e.g. for "../..".
    private static func safeName(_ text: String, limit: Int) -> String? {
        guard text.contains(where: { $0.isLetter || $0.isNumber || $0.isEmoji }) else { return nil }
        let name = shortened(FileName.clean(text), limit: limit)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .,;-"))
        return name.isEmpty ? nil : name
    }

    /// One line of plain text. Brackets are escaped so that a model can't sneak in links,
    /// images or HTML that Obsidian would act on.
    private static func plainLine(_ text: String, limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = shortened(line, limit: limit)
        return (short == line ? line : short + "…")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "<", with: "\\<")
    }

    /// Cuts at a word boundary where there is one.
    private static func shortened(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        guard text[cut.endIndex] != " ", let space = cut.lastIndex(of: " ") else { return String(cut) }
        return String(cut[..<space])
    }
}

private extension Character {
    var isEmoji: Bool { unicodeScalars.contains { $0.properties.isEmojiPresentation } }
}
