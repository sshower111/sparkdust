import AVFoundation
import Foundation
import Testing
@testable import IdeaCore

private actor FakeMac: HTTPTransport {
    private(set) var request: URLRequest?
    let status: Int
    let body: String

    init(status: Int = 200, body: String = #"{"text": " Call Mina. "}"#) { (self.status, self.body) = (status, body) }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        self.request = request
        if status == 0 { throw URLError(.cannotConnectToHost) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

/// A tone, the way a microphone hands it over: in slices, as decimal numbers.
private func tone(rate: Double, channels: AVAudioChannelCount = 1, seconds: Double) -> [AVAudioPCMBuffer] {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let total = Int(rate * seconds)
    return stride(from: 0, to: total, by: 4096).map { start in
        let count = min(4096, total - start)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(channels) {
            for index in 0..<count { buffer.floatChannelData![channel][index] = Float(sin(Double(start + index) / rate * 440 * 2 * .pi)) / 2 }
        }
        return buffer
    }
}

private func temporaryStore() throws -> IdeaStore {
    try IdeaStore(folder: .temporaryDirectory.appending(path: UUID().uuidString))
}

@Suite struct RecordingTests {
    @Test func theVoiceIsKeptWholeEvenWhenTheMicrophoneChanges() async throws {
        let store = try temporaryStore()
        let id = UUID()
        let writer = RecordingWriter(to: store.recordingFile(for: id))
        for buffer in tone(rate: 48_000, seconds: 2) + tone(rate: 24_000, seconds: 1) + tone(rate: 44_100, channels: 2, seconds: 1) { writer.add(buffer) }
        // Readable at any time, without closing the file first.
        let sound = try #require(await store.recording(for: id))
        #expect(abs(Double(sound.count) / 32_000 - 4) < 0.02)
        let loudest = sound.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { abs(Int($0)) }.max() ?? 0 }
        #expect((14_000...20_000).contains(loudest))
    }

    @Test func aRecordingIsDeletedWithItsIdeaOrWithoutOne() async throws {
        let store = try temporaryStore()
        let kept = Idea(transcript: "kept"), empty = Idea(), removed = Idea(transcript: "removed"), lost = UUID()
        for idea in [kept, empty, removed] { try await store.save(idea) }
        for id in [kept.id, empty.id, removed.id, lost] { try Data([1, 0]).write(to: store.recordingFile(for: id)) }
        try await store.delete(removed.id)
        try await store.recoverInterrupted()
        #expect(await store.recording(for: kept.id) != nil)
        for id in [empty.id, removed.id, lost] { #expect(await store.recording(for: id) == nil) }
        await store.deleteRecording(for: kept.id)
        #expect(await store.recording(for: kept.id) == nil)
        #expect(try await store.all().map(\.transcript) == ["kept"])
    }

    @Test func aFileThatCannotBeWrittenDoesNotStopAnything() {
        let writer = RecordingWriter(to: URL(filePath: "/nowhere/voice.pcm"))
        for buffer in tone(rate: 48_000, seconds: 0.2) { writer.add(buffer) }
    }
}

@Suite struct MacListenerTests {
    private let server = URL(string: "http://mac.example.ts.net")!

    @Test func theRecordingIsSentWithTheNames() async throws {
        let mac = FakeMac()
        let sound = Data([1, 0, 2, 0])
        #expect(try await MacListener(server: server, transport: mac).words(in: sound, likelyWords: ["Sparkdust", "Café\nIdeas"]) == "Call Mina.")
        let request = try #require(await mac.request)
        #expect(request.url?.absoluteString == "http://mac.example.ts.net/transcribe")
        #expect(request.httpMethod == "POST" && request.httpBody == sound)
        #expect(request.value(forHTTPHeaderField: "content-type") == "audio/l16")
        #expect(request.value(forHTTPHeaderField: "x-likely-words") == "Sparkdust%2C%20Caf%C3%A9%0AIdeas")
    }

    @Test(arguments: [0, 502, 503, 504])
    func anIdeaWaitsForAMacThatIsAway(status: Int) async {
        await #expect(throws: CleanupFailure.macUnreachable) {
            try await MacListener(server: server, transport: FakeMac(status: status)).words(in: Data([0, 0]), likelyWords: [])
        }
    }

    @Test(arguments: [(403, "{}"), (404, ""), (500, "{}"), (501, "{}"), (200, "no")])
    func aMacThatCannotListenIsNotWaitedFor(status: Int, body: String) async {
        await #expect(throws: CleanupFailure.unreadable) {
            try await MacListener(server: server, transport: FakeMac(status: status, body: body)).words(in: Data([0, 0]), likelyWords: [])
        }
    }
}
