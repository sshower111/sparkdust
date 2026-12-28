import Foundation

/// Talks to a model in Ollama on the user's own Mac. It is free, and nothing goes to a company.
/// https://docs.ollama.com/api/chat
struct OllamaClient: Sendable {
    let server: URL
    let model: String
    let transport: any HTTPTransport

    /// Gives back what the model wrote, which follows the schema unless the model misbehaved.
    /// `onProgress` gets everything written so far, again and again while the model writes.
    /// After a break, the Mac has to load the model first.
    func answer(
        to messages: [[String: Any]], schema: [String: Any], timeout: TimeInterval = 120, longest: Int? = nil,
        onProgress: (@Sendable (String) async -> Void)? = nil
    ) async throws(CleanupFailure) -> String {
        let request: URLRequest
        do { request = try self.request(messages, schema: schema, timeout: timeout, longest: longest) } catch { throw .unreadable }
        do {
            let (lines, response) = try await transport.lines(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CleanupFailure.unreadable }
            // The connection to the Mac works, but nothing answers behind it.
            if [502, 503, 504].contains(status) { throw CleanupFailure.macUnreachable }
            guard status == 200 else {
                var data = Data()
                for try await line in lines { data += line }
                let reason = (try? JSONDecoder().decode(Problem.self, from: data))?.error ?? ""
                throw CleanupFailure.macTrouble(reason: String(reason.prefix(300)))
            }
            // One JSON object per line, each with the next few letters.
            var written = "", isEmpty = true
            for try await line in lines {
                isEmpty = false
                if let problem = try? JSONDecoder().decode(Problem.self, from: line) { throw CleanupFailure.macTrouble(reason: String(problem.error.prefix(300))) }
                guard let part = try? JSONDecoder().decode(Part.self, from: line) else { throw CleanupFailure.unreadable }
                written += part.message.content
                if part.done_reason == "length" { throw CleanupFailure.cutOff }
                if part.done_reason != nil { return written }
                await onProgress?(written)
            }
            // It stopped in the middle, for example because Ollama was restarted.
            throw isEmpty ? CleanupFailure.unreadable : .macUnreachable
        } catch {
            throw error as? CleanupFailure ?? .macUnreachable
        }
    }

    private func request(_ messages: [[String: Any]], schema: [String: Any], timeout: TimeInterval, longest: Int?) throws -> URLRequest {
        var request = URLRequest(url: server.appending(path: "api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var options: [String: Any] = ["temperature": 0, "num_ctx": 16_384]
        options["num_predict"] = longest
        let body: [String: Any] = [
            "model": model,
            // The gatekeeper gives up when Ollama is silent for two minutes. In parts, a long answer never is.
            "stream": true,
            "think": false,
            "format": schema,
            "keep_alive": "10m",
            "options": options,
            "messages": messages,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }

    private struct Part: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
        let done_reason: String?
    }

    private struct Problem: Decodable { let error: String }
}
