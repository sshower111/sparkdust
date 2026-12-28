import Foundation

/// Sends one request and gives back whatever came in. Tests use a fake one.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

/// The real network. Nothing about a request is kept on disk.
public struct NetworkTransport: HTTPTransport {
    private static let session = URLSession(configuration: .ephemeral)

    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await Self.session.data(for: request)
    }
}

/// Tidies ideas with Claude, through the Messages API.
/// https://platform.claude.com/docs/en/api/messages/create
public struct ClaudeCleaner: IdeaCleaner {
    public static let defaultModel = "claude-haiku-5-5"

    private let apiKey: String
    private let model: String
    private let transport: any HTTPTransport

    public init(apiKey: String?, model: String = defaultModel, transport: any HTTPTransport = NetworkTransport()) {
        self.apiKey = (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.transport = transport
    }

    public func clean(_ transcript: String, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea {
        guard !apiKey.isEmpty else { throw .noKey }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request(for: transcript, vault: vault))
        } catch {
            throw .noConnection
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreadable }
        guard status == 200 else { throw Self.failure(status: status, body: data) }
        return try Self.answer(in: data)
    }

    // MARK: - Asking

    private func request(for transcript: String, vault: VaultContents) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        // iOS gives about 30 seconds once the user leaves the app. Giving up before that
        // leaves time to save the plain note.
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // The API also takes "Authorization: Bearer", but URLSession reserves that header for itself.
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")

        let body: [String: Any] = [
            "model": model,
            // Counts the model's thinking too, so it is far more than the note needs.
            "max_tokens": 16_000,
            "system": Tidying.instructions,
            "messages": [["role": "user", "content": try Tidying.material(transcript, vault: vault)]],
            "output_config": [
                "effort": "medium",
                "format": ["type": "json_schema", "schema": Tidying.schema],
            ] as [String: Any],
        ]
        // Sorted, because the API prepares each new schema once and a different order counts as new.
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }

    // MARK: - Reading the answer

    private struct Message: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        let content: [Block]
        let stop_reason: String?
    }

    private struct ErrorBody: Decodable {
        struct Problem: Decodable {
            struct Details: Decodable { let error_code: String? }
            let message: String?
            let details: Details?
        }
        let error: Problem
    }

    private static func answer(in data: Data) throws(CleanupFailure) -> CleanedIdea {
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { throw .unreadable }
        // The answer only follows the schema when the model finished by itself.
        switch message.stop_reason {
        case "end_turn": break
        case "max_tokens", "model_context_window_exceeded": throw .cutOff
        case "refusal": throw .refused
        default: throw .unreadable
        }
        guard let text = message.content.last(where: { $0.type == "text" })?.text
        else { throw .unreadable }
        return try Tidying.idea(in: text)
    }

    /// https://platform.claude.com/docs/en/api/errors
    private static func failure(status: Int, body: Data) -> CleanupFailure {
        let problem = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error
        switch status {
        case 401, 403: return .keyRefused
        case 402: return .billing
        // The monthly spending limit also arrives as a 429, but waiting a few minutes doesn't lift it.
        case 429: return problem?.details?.error_code == "enforced_spend_limit_reached" ? .billing : .rateLimited
        case 408, 409, 500...: return .serviceDown
        // Includes being out of credit, which the reason explains.
        case 400..<500: return .rejected(reason: String((problem?.message ?? "").prefix(300)))
        default: return .unreadable
        }
    }
}
