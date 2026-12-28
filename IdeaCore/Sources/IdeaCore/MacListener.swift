import Foundation

/// Has a recording written up by Whisper on the user's own Mac, which understands accents far better than the phone.
/// `mac/gatekeeper.py` answers there. It forgets the recording as soon as it has the words.
public struct MacListener: Sendable {
    private let server: URL
    private let transport: any HTTPTransport

    public init(server: URL, transport: any HTTPTransport = NetworkTransport()) {
        self.server = server
        self.transport = transport
    }

    /// The words, which are empty when nobody spoke. Only `macUnreachable` is worth waiting for:
    /// after anything else the Mac can't do this, for example because Whisper isn't installed.
    public func words(in recording: Data, likelyWords: [String]) async throws(CleanupFailure) -> String {
        var request = URLRequest(url: server.appending(path: "transcribe"))
        request.httpMethod = "POST"
        // The Mac is silent while it listens, which takes it about a tenth of the time that was spoken.
        request.timeoutInterval = 120 + Double(recording.count) / 32_000 / 4
        request.setValue("audio/l16", forHTTPHeaderField: "content-type")
        request.setValue(likelyWords.joined(separator: ", ").addingPercentEncoding(withAllowedCharacters: .alphanumerics), forHTTPHeaderField: "x-likely-words")
        request.httpBody = recording
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw .macUnreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreadable }
        if [502, 503, 504].contains(status) { throw .macUnreachable }
        guard status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw .unreadable }
        return answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Answer: Decodable { let text: String }
}
