import Foundation

/// Sends one request and gives back whatever came in. Tests use a fake one.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
    /// The answer line by line, each as soon as it arrives.
    func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, URLResponse)
}

extension HTTPTransport {
    /// All lines at once, when the whole answer has arrived.
    public func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, URLResponse) {
        let (data, response) = try await send(request)
        return (AsyncThrowingStream { continuation in
            for line in data.split(separator: UInt8(ascii: "\n")) { continuation.yield(Data(line)) }
            continuation.finish()
        }, response)
    }
}

/// The real network. Nothing about a request is kept on disk.
public struct NetworkTransport: HTTPTransport {
    private static let session = URLSession(configuration: .ephemeral)

    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await Self.session.data(for: request)
    }

    public func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, any Error>, URLResponse) {
        let (bytes, response) = try await Self.session.bytes(for: request)
        return (AsyncThrowingStream { continuation in
            let reading = Task {
                do {
                    var line = Data()
                    for try await byte in bytes {
                        if byte != UInt8(ascii: "\n") {
                            line.append(byte)
                        } else if !line.isEmpty {
                            continuation.yield(line)
                            line = Data()
                        }
                    }
                    if !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }, response)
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

    public func clean(_ transcript: String, screenshot: Data?, vault: VaultContents) async throws(CleanupFailure) -> CleanedIdea {
        guard !apiKey.isEmpty else { throw .noKey }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request(for: transcript, screenshot: screenshot, vault: vault))
        } catch {
            throw .noConnection
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreadable }
        guard status == 200 else { throw Self.failure(status: status, body: data) }
        return try Self.answer(in: data)
    }

    // MARK: - Asking

    private func request(for transcript: String, screenshot: Data?, vault: VaultContents) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        // iOS gives about 30 seconds once the user leaves the app. Giving up before that
        // leaves time to save the plain note.
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // The API also takes "Authorization: Bearer", but URLSession reserves that header for itself.
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")

        let material = try Tidying.material(transcript, vault: vault)
        // https://platform.claude.com/docs/en/build-with-claude/vision
        let content: Any = screenshot.map { picture -> Any in [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": picture.base64EncodedString()]],
            ["type": "text", "text": material],
        ] as [[String: Any]] } ?? material
        let body: [String: Any] = [
            "model": model,
            // Counts the model's thinking too, so it is far more than the note needs.
            "max_tokens": 16_000,
            "system": screenshot == nil ? Tidying.instructions : Tidying.screenshotInstructions,
            "messages": [["role": "user", "content": content]],
            "output_config": [
                "effort": "medium",
                "format": ["type": "json_schema", "schema": Tidying.schema(hasScreenshot: screenshot != nil)],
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
