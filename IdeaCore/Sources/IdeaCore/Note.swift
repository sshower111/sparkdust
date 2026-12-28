import Foundation

/// A note ready to be written to the vault.
public struct Note: Hashable, Sendable {
    public var title: String
    public var topic: String
    public var body: String
    public var date: Date
    /// A JPEG shown at the top of the note.
    public var picture: Data?

    /// Everything the app writes goes into this folder of the vault. Tidied notes are in a topic folder inside it.
    public static let home = appName
    /// Stands for a note that has no topic yet. It sits directly in the app's folder.
    public static let noTopic = ""

    /// Where the pictures go, next to the topics.
    static let attachments = "Attachments"

    public init(title: String, topic: String, body: String, date: Date, picture: Data? = nil) {
        self.title = title
        self.topic = topic
        self.body = body
        self.date = date
        self.picture = picture
    }

    /// The plain version of an idea: the words as spoken, titled by how they start.
    public init(plain idea: Idea, picture: Data? = nil) {
        let body = idea.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = body.isEmpty && picture != nil ? "Screenshot" : Self.title(from: body)
        self.init(title: title, topic: Self.noTopic, body: body, date: idea.createdAt, picture: picture)
    }

    /// The first sentence, cut at a word boundary so it works as a file name.
    static func title(from text: String, limit: Int = 50) -> String {
        let firstSentence = text
            .split(whereSeparator: { ".!?\n".contains($0) })
            .first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        var title = ""
        for word in firstSentence.split(separator: " ") {
            let next = title.isEmpty ? String(word) : title + " " + word
            if next.count > limit { break }
            title = next
        }
        if title.isEmpty { title = String(firstSentence.prefix(limit)) }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-"))
        return title.isEmpty ? "Untitled idea" : title
    }

    /// `pictureName` is the picture's file name in the vault, once it has one.
    public func markdown(timeZone: TimeZone = .current, pictureName: String? = nil) -> String {
        """
        ---
        date: \(DayStamp.string(from: date, timeZone: timeZone))\(topic == Self.noTopic ? "" : "\ntopic: \(Self.quoted(topic))")
        type: idea
        ---

        # \(title)

        \([pictureName.map { "![[\($0)]]" }, body.isEmpty ? nil : body].compactMap(\.self).joined(separator: "\n\n"))

        """
    }

    public func fileName(timeZone: TimeZone = .current) -> String {
        "\(DayStamp.string(from: date, timeZone: timeZone)) \(FileName.clean(title))"
    }

    /// Topics can hold characters that mean something in YAML, so they are always quoted.
    private static func quoted(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

enum DayStamp {
    /// Always YYYY-MM-DD, whatever calendar the phone is set to.
    static func string(from date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

public enum FileName {
    /// Removes characters that the file system or Obsidian links can't handle.
    public static func clean(_ text: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.controlCharacters).union(.newlines)
        let words = text
            .components(separatedBy: banned)
            .joined(separator: " ")
            .split(separator: " ")
            .joined(separator: " ")
        let name = words.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return name.isEmpty ? "Untitled" : String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }
}
