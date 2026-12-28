import Foundation
import Testing
@testable import IdeaCore

/// Says yes to every one of the phone's words.
private struct EagerMac: HTTPTransport {
    let count: Int
    var aMakesSense = false

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let answers = (0..<count).map { ["1_number": $0 + 1, "2_sentenceA": "", "3_aMakesSense": aMakesSense, "4_sentenceB": "", "5_bMakesSense": true] as [String: Any] }
        let content = String(decoding: try JSONSerialization.data(withJSONObject: ["answers": answers]), as: UTF8.self)
        let data = try JSONSerialization.data(withJSONObject: ["message": ["content": content], "done_reason": "stop"])
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct SecondHearingTests {
    private let server = URL(string: "http://mac.example.ts.net")!

    private func differences(_ mac: String, _ phone: String) -> [SecondHearing.Difference] {
        SecondHearing.differences(between: SecondHearing.words(in: mac), and: SecondHearing.words(in: phone))
    }

    @Test func findsWhatTheMacMissed() {
        #expect(differences("I need a lock, a lock and a lamp.", "I need a lock, a hinge and a lamp.") == [.init(range: 5..<6, phone: ["hinge"], isGap: true)])
        #expect(differences("Add chili and mint and let it rest.", "Add chili and mint, um, fish sauce and let it rest.") == [.init(range: 4..<4, phone: ["fish", "sauce"], isGap: true)])
        #expect(differences("Do this for my bag every day.", "Do this for my back every day.") == [.init(range: 4..<5, phone: ["back"], isGap: false)])
    }

    @Test func leavesTheRestAlone() {
        #expect(differences("Same words, here.", "same words here").isEmpty)
        #expect(differences("", "").isEmpty && differences("", "one two").count <= 1 && differences("one two", "").isEmpty)
        // Only filler, only a repetition, and a stretch where the phone was lost.
        #expect(differences("Water the plants in the morning.", "Water the, um, plants in the morning.").isEmpty)
        #expect(differences("Water the plants in the morning.", "Water the plants the plants in the morning.").isEmpty)
        #expect(differences("Then we take the night train to Vienna in March.", "Then we fake a bright rain so enough in March.").isEmpty)
    }

    @Test func theAIOnlyChooses() async throws {
        let mac = "I need a lock, a lock and a lamp for my bag, as always.", phone = "I need a lock, a hinge and a lamp for my back, as always."
        #expect(try await SecondHearing(server: server, transport: EagerMac(count: 2)).merge(phone, into: mac) == "I need a lock, a hinge and a lamp for my back, as always.")
        // Where the Mac's word makes sense, it stays. A missing one is still added.
        #expect(try await SecondHearing(server: server, transport: EagerMac(count: 2, aMakesSense: true)).merge(phone, into: mac) == "I need a lock, a hinge and a lamp for my bag, as always.")
        // An answer that leaves places out changes nothing there.
        #expect(try await SecondHearing(server: server, transport: EagerMac(count: 0)).merge(phone, into: mac) == mac)
        // Nothing to ask, so the Mac isn't needed.
        #expect(try await SecondHearing(server: server, transport: EagerMac(count: 0)).merge("same", into: "Same.") == "Same.")
    }

    @Test func aVeryLongIdeaStaysQuick() {
        let mac = (0..<6000).map { "word\($0 % 900)" }
        var phone = mac
        for place in stride(from: 5, to: 6000, by: 9) { phone[place] = "other\(place)" }
        let clock = ContinuousClock.now
        #expect(SecondHearing.differences(between: mac, and: phone).count == 16)
        #expect(clock.duration(to: .now) < .seconds(5))
    }
}
