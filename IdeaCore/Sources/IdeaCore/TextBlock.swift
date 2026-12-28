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
