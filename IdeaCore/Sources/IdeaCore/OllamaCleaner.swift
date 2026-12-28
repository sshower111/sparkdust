import Foundation

/// Tidies ideas with a model on the user's own Mac, through Ollama. It is free, and nothing goes to a company.
/// https://docs.ollama.com/api/chat
public struct OllamaCleaner: IdeaCleaner {
    public static let defaultModel = "gemma4:12b"

    private let server: URL
    private let model: String
    private let transport: any HTTPTransport

    public init(server: URL, model: String = defaultModel, transport: any HTTPTransport = NetworkTransport()) {
        self.server = server
        self.model = model
        self.transport = transport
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

    public func clean(_ transcript: String, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request(for: transcript, vault: vault))
        } catch {
            throw .macUnreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreadable }
        // The connection to the Mac works, but nothing answers behind it.
        if [502, 503, 504].contains(status) { throw .macUnreachable }
        guard status == 200 else {
            let reason = (try? JSONDecoder().decode(Problem.self, from: data))?.error ?? ""
            throw .macTrouble(reason: String(reason.prefix(300)))
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw .unreadable }
        guard answer.done_reason != "length" else { throw .cutOff }
        return try Tidying.idea(in: answer.message.content)
    }

    private func request(for transcript: String, vault: VaultContents) throws -> URLRequest {
        var request = URLRequest(url: server.appending(path: "api/chat"))
        request.httpMethod = "POST"
        // The first idea after a break takes longer, because the Mac has to load the model.
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        // A smaller model does better with fewer names to choose from.
        let nearby = VaultContents(topics: vault.topics, notes: Self.likelyRelated(to: transcript, in: vault.notes))
        let body: [String: Any] = [
            "model": model,
            "stream": false,
            "think": false,
            "format": Tidying.schema,
            "keep_alive": "10m",
            "options": ["temperature": 0, "num_ctx": 16_384],
            "messages": [
                ["role": "system", "content": Tidying.instructions],
                ["role": "user", "content": try Tidying.material(transcript, vault: nearby)],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }

    private struct Answer: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
        let done_reason: String?
    }

    private struct Problem: Decodable { let error: String }

    /// The notes that share a telling word with the transcript, best matches first.
    static func likelyRelated(to transcript: String, in notes: [String], limit: Int = 20) -> [String] {
        let spoken = words(in: transcript)
        let matches = notes.enumerated().map { (place: $0.offset, name: $0.element, shared: words(in: $0.element).intersection(spoken).count) }
        return matches.filter { $0.shared > 0 }
            .sorted { ($1.shared, $0.place) < ($0.shared, $1.place) }
            .prefix(limit).map(\.name)
    }

    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 2 && !$0.allSatisfy(\.isNumber) && !common.contains($0) })
    }

    private static let common: Set<String> = [
        "about", "also", "always", "and", "are", "because", "been", "but", "can", "could", "every", "for", "from", "have",
        "idea", "ideas", "into", "its", "just", "like", "make", "maybe", "more", "need", "not", "note", "notes", "really",
        "should", "some", "something", "than", "that", "the", "them", "then", "there", "they", "thing", "things", "think",
        "this", "want", "was", "what", "when", "where", "which", "will", "with", "would", "you", "your",
    ]
}
