import Foundation

/// A paragraph or a list in the tidied text. These are the only layouts a model may use.
public enum TextBlock: Hashable, Sendable {
    case paragraph(String)
    case list([String], numbered: Bool)

    public static func blocks(of text: String) -> [TextBlock] {
        var blocks: [TextBlock] = []
        var sentences: [String] = []
        var items: [(line: String, text: String)] = []
        var numbered = false

        func finishParagraph() {
            if !sentences.isEmpty { blocks.append(.paragraph(sentences.joined(separator: " "))) }
            sentences = []
        }
        func finishList() {
            // A single line that happens to start with a number or a dash is no list.
            if items.count == 1 { blocks.append(.paragraph(items[0].line)) }
            if items.count > 1 { blocks.append(.list(items.map(\.text), numbered: numbered)) }
            items = []
        }
        for line in text.components(separatedBy: .newlines) {
            let line = line.trimmingCharacters(in: .whitespaces)
            let number = line.prefixMatch(of: /[0-9]{1,2}[.)]\s+/)?.range
            if let marker = number ?? line.prefixMatch(of: /[-*•]\s+/)?.range {
                finishParagraph()
                if numbered != (number != nil) { finishList() }
                numbered = number != nil
                items.append((line, String(line[marker.upperBound...])))
            } else if line.isEmpty {
                // A blank line between two items doesn't end the list.
                finishParagraph()
            } else {
                finishList()
                sentences.append(line)
            }
        }
        finishParagraph()
        finishList()
        return blocks
    }
}

/// A piece of a finished note, for showing it without the Markdown marks.
public enum NotePart: Hashable, Sendable {
    case title(String), heading(String), summary(String), text(String)

    public static func parts(of markdown: String) -> [NotePart] {
        markdown.components(separatedBy: "\n\n").compactMap { part in
            let part = part.trimmingCharacters(in: .whitespacesAndNewlines)
            // Pictures stay in the vault.
            if part.isEmpty || part.hasPrefix("![[") { return nil }
            if part.hasPrefix("# ") { return .title(plain(part.dropFirst(2))) }
            if let marks = part.prefixMatch(of: /#{2,6}[ ]/) { return .heading(plain(part[marks.range.upperBound...])) }
            if part.hasPrefix("> ") { return .summary(plain(part.dropFirst(2))) }
            let text = part.replacing(/(?m)^- \[[ x]\][ ]/, with: "- ")
            // The only item of a list.
            return .text(plain(text.hasPrefix("- ") && !text.contains("\n") ? text.dropFirst(2) : text[...]))
        }
    }

    private static func plain(_ text: Substring) -> String {
        String(text).replacing(/\[\[([^\]]+)\]\]/) { $0.1 }.replacing(/\\([\\\[<])/) { $0.1 }
    }
}
