import Foundation
import Testing
@testable import IdeaCore

private actor FakeMac: HTTPTransport {
    private(set) var requests: [(path: String, body: [String: String])] = []
    let status: Int
    let body: String?

    init(status: Int = 200, body: String? = nil) { (self.status, self.body) = (status, body) }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if status == 0 { throw URLError(.cannotConnectToHost) }
        let asked = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
        requests.append((request.url!.path(), asked))
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")
        // The first name is taken.
        let answer = body ?? #"{"path": "Sparkdust/\#(asked["folder"]!)/\#(asked["name"]!) 2.\#(asked["type"]!)"}"#
        return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

struct MacVaultTests {
    private let note = Note(title: "Pots: big & small", topic: "Garden", body: "Look for pots.", date: Date(timeIntervalSince1970: 1_798_500_000), picture: Data([1, 2, 3]))

    private func vault(_ mac: FakeMac) -> MacVault {
        MacVault(server: URL(string: "http://localhost:1")!, timeZone: .gmt, transport: mac)
    }

    @Test func sendsThePictureFirstAndLinksItUnderItsRealName() async throws {
        let mac = FakeMac()
        #expect(try await vault(mac).write(note) == "Sparkdust/Garden/2026-12-28 Pots big & small 2.md")
        let sent = await mac.requests
        #expect(sent.map(\.path) == ["/vault/add", "/vault/add"])
        #expect(sent.map { $0.body["folder"] } == ["Attachments", "Garden"])
        #expect(sent[0].body["data"].flatMap { Data(base64Encoded: $0) } == Data([1, 2, 3]))
        let markdown = String(decoding: try #require(sent[1].body["data"].flatMap { Data(base64Encoded: $0) }), as: UTF8.self)
        #expect(markdown == note.markdown(timeZone: .gmt, pictureName: "2026-12-28 Pots big & small 2.jpg"))
    }

    @Test func aNoteWithoutATopicGoesNextToTheTopics() async throws {
        let mac = FakeMac()
        _ = try await vault(mac).write(Note(title: "Pots", topic: Note.noTopic, body: "Pots.", date: .now))
        #expect(await mac.requests.map { $0.body["folder"] } == [""])
    }

    @Test func offersOnlyNamesThatCanBeUsed() async throws {
        let mac = FakeMac(body: #"{"vault": "Mine", "topics": ["Home", "Attachments", "Garden", "a: b"], "notes": ["New", "C#", "Old", "New"]}"#)
        #expect(try await vault(mac).contents() == VaultContents(topics: ["Garden", "Home"], notes: ["New", "Old"]))
        #expect(try await vault(mac).name() == "Mine")
    }

    @Test func readsTheIdeas() async throws {
        let mac = FakeMac(body: #"{"ideas": [{"path": "Sparkdust/Garden/2026-12-11 Pots.md", "markdown": "---\ntype: idea\n---\n\n# Pots"}, {"path": "Sparkdust/Loose.md", "markdown": "Hi"}]}"#)
        #expect(try await vault(mac).ideaNotes() == [
            IdeaNote(name: "2026-12-11 Pots", topic: "Garden", path: "Sparkdust/Garden/2026-12-11 Pots.md", text: "# Pots"),
            IdeaNote(name: "Loose", topic: "", path: "Sparkdust/Loose.md", text: "Hi"),
        ])
    }

    @Test func aNoteIsShownWithoutItsMarks() {
        let note = "# Pots\n\n![[Pots.jpg]]\n\n> Two \\[big] pots.\n\n1. One\n2. Two\n\n## Action items\n\n- [ ] Buy pots\n- [x] Look\n\n## Related\n\n- [[2026-12-20 Planters]]\n"
        #expect(NotePart.parts(of: note) == [
            .title("Pots"), .summary("Two [big] pots."), .text("1. One\n2. Two"), .heading("Action items"), .text("- Buy pots\n- Look"),
            .heading("Related"), .text("2026-12-20 Planters"),
        ])
    }

    @Test func tellsWaitingFromSettingUp() async throws {
        for status in [0, 502, 503] {
            await #expect(throws: CleanupFailure.macUnreachable) { try await vault(FakeMac(status: status, body: "")).contents() }
        }
        for status in [403, 404] {
            await #expect(throws: MacVault.Failure.notSetUp) { try await vault(FakeMac(status: status, body: "{}")).contents() }
        }
        await #expect(throws: MacVault.Failure.trouble) { try await vault(FakeMac(status: 500, body: "{}")).contents() }
        await #expect(throws: MacVault.Failure.trouble) { try await vault(FakeMac(body: "Hello")).contents() }
    }
}
