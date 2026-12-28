import Foundation

/// The Obsidian vault on the user's own Mac, so notes don't have to be synced from the phone.
/// `mac/gatekeeper.py` answers there. It only adds notes to the app's own folder, and never changes or deletes one.
public struct MacVault: Sendable {
    public enum Failure: LocalizedError, Hashable {
        case notSetUp, trouble

        public var errorDescription: String? {
            switch self {
            case .notSetUp: "Your Mac has no vault set up for \(appName), or can't find it anymore."
            case .trouble: "Your Mac couldn't save to the vault."
            }
        }
    }

    private let server: URL
    private let timeZone: TimeZone
    private let transport: any HTTPTransport

    public init(server: URL, timeZone: TimeZone = .current, transport: any HTTPTransport = NetworkTransport()) {
        self.server = server
        self.timeZone = timeZone
        self.transport = transport
    }

    /// What the vault's folder is called.
    public func name() async throws -> String { try await ask("names", for: Names.self).vault }

    public func contents() async throws -> VaultContents {
        let names = try await ask("names", for: Names.self)
        return VaultContents(topics: VaultReader.topics(among: names.topics), notes: VaultReader.linkable(names.notes))
    }

    public func ideaNotes() async throws -> [IdeaNote] {
        try await ask("ideas", for: Ideas.self).ideas.map { IdeaNote(path: $0.path, markdown: $0.markdown) }
    }

    /// Returns the path of the new note, relative to the vault. Sending the same note twice doesn't add it twice,
    /// so it can safely be tried again when the answer got lost.
    public func write(_ note: Note) async throws -> String {
        let name = note.fileName(timeZone: timeZone)
        var picture: String?
        if let data = note.picture { picture = try await add(data, to: Note.attachments, as: name, type: "jpg") }
        let markdown = note.markdown(timeZone: timeZone, pictureName: picture.map { ($0 as NSString).lastPathComponent })
        return try await add(Data(markdown.utf8), to: note.topic == Note.noTopic ? "" : FileName.clean(note.topic), as: name, type: "md")
    }

    private func add(_ data: Data, to folder: String, as name: String, type: String) async throws -> String {
        try await ask("add", ["folder": folder, "name": name, "type": type, "data": data.base64EncodedString()], for: Added.self).path
    }

    private func ask<Answer: Decodable>(_ what: String, _ body: [String: String] = [:], for: Answer.Type) async throws -> Answer {
        var request = URLRequest(url: server.appending(path: "vault").appending(path: what))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw CleanupFailure.macUnreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 502, 503, 504: throw CleanupFailure.macUnreachable
        // An older gatekeeper refuses everything it doesn't know.
        case 403, 404: throw Failure.notSetUp
        default: throw Failure.trouble
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw Failure.trouble }
        return answer
    }

    private struct Names: Decodable { let vault: String, topics: [String], notes: [String] }
    private struct Ideas: Decodable { let ideas: [File] }
    private struct File: Decodable { let path: String, markdown: String }
    private struct Added: Decodable { let path: String }
}
