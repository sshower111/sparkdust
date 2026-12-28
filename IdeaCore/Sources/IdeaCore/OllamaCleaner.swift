import Foundation

/// Tidies ideas with a model on the user's own Mac, through Ollama.
public struct OllamaCleaner: IdeaCleaner {
    public static let defaultModel = "gemma4:12b"

    private let client: OllamaClient

    public init(server: URL, model: String = defaultModel, transport: any HTTPTransport = NetworkTransport()) {
        client = OllamaClient(server: server, model: model, transport: transport)
    }

    /// Accepts what people type, such as "mac-mini.example.ts.net" or "localhost:11434".
    /// Only this Mac, the home network and Tailscale (ts.net), which encrypts everything itself, may go without HTTPS.
    public static func server(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        guard let typed = URLComponents(string: text.contains("://") ? text : "https://" + text),
              let host = typed.host, !host.isEmpty, typed.user == nil, typed.password == nil
        else { return nil }
        let isLocal = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
        var clean = URLComponents()
        clean.scheme = isLocal || host.hasSuffix(".ts.net") ? "http" : "https"
        clean.host = host
        clean.port = typed.port ?? (isLocal ? 11434 : nil)
        return clean.url
    }

    public func clean(_ transcript: String, screenshot: Data?, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea {
        // A smaller model does better with fewer names to choose from.
        let nearby = VaultContents(topics: vault.topics, notes: Self.likelyRelated(to: transcript, in: vault.notes))
        guard let material = try? Tidying.material(transcript, vault: nearby) else { throw .unreadable }
        return try Tidying.idea(in: await client.answer(
            to: [
                ["role": "system", "content": screenshot == nil ? Tidying.instructions : Tidying.screenshotInstructions],
                ["role": "user", "content": material].merging(screenshot.map { ["images": [$0.base64EncodedString()]] } ?? [:]) { $1 },
            ],
            schema: Tidying.schema(hasScreenshot: screenshot != nil),
            timeout: Self.timeout(for: transcript)
        ))
    }

    /// Loading the model takes longer than tidying a short idea. It can also read its instructions ahead of time,
    /// as they are the same for every idea. What it answers doesn't matter.
    public func getReady() async {
        _ = try? await client.answer(
            to: [["role": "system", "content": Tidying.instructions], ["role": "user", "content": "{}"]],
            schema: Tidying.schema(hasScreenshot: false), longest: 1
        )
    }

    /// The Mac writes out everything that was said, so half an hour of talking takes it over two minutes.
    /// Giving up too early would send the same idea again and again, with every newer one stuck behind it.
    static func timeout(for transcript: String) -> TimeInterval { 120 + Double(transcript.count) / 50 }

    /// The notes that share a telling word with the transcript, best matches first.
    static func likelyRelated(to transcript: String, in notes: [String], limit: Int = 20) -> [String] {
        let spoken = words(in: transcript)
        let matches = notes.enumerated().map { (place: $0.offset, name: $0.element, shared: words(in: $0.element).count { name in spoken.contains { alike($0, name) } }) }
        return matches.filter { $0.shared > 0 }
            .sorted { ($1.shared, $0.place) < ($0.shared, $1.place) }
            .prefix(limit).map(\.name)
    }

    /// "garden" also finds "gardens" and "gardening".
    static func alike(_ first: String, _ second: String) -> Bool {
        first == second || (min(first.count, second.count) >= 4 && (first.hasPrefix(second) || second.hasPrefix(first)))
    }

    static func words(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 2 && !$0.allSatisfy(\.isNumber) && !common.contains($0) })
    }

    static let common: Set<String> = [
        "about", "also", "always", "and", "are", "because", "been", "but", "can", "could", "every", "for", "from", "have",
        "idea", "ideas", "into", "its", "just", "like", "make", "maybe", "more", "need", "not", "note", "notes", "really",
        "should", "some", "something", "than", "that", "the", "them", "then", "there", "they", "thing", "things", "think",
        "this", "want", "was", "what", "when", "where", "which", "will", "with", "would", "you", "your",
    ]
}
