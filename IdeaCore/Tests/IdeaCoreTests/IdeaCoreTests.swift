import Foundation
import Testing
@testable import IdeaCore

private let utc = TimeZone(identifier: "UTC")!
private let day = Date(timeIntervalSince1970: 1_798_416_000) // 2026-12-28 00:00 UTC

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct NoteTests {
    @Test func titleIsTheFirstSentence() {
        #expect(Note.title(from: "Gym app for rest times. It would time each set.") == "Gym app for rest times")
    }

    @Test func longTitleStopsAtAWord() {
        let title = Note.title(from: "I was thinking about an app that would time the rest between my sets at the gym")
        #expect(title == "I was thinking about an app that would time the")
    }

    @Test func oneVeryLongWordIsStillCut() {
        #expect(Note.title(from: String(repeating: "a", count: 200)).count == 50)
    }

    @Test func emptyTextGetsAPlaceholder() {
        #expect(Note.title(from: "  \n ") == "Untitled idea")
        #expect(Note.title(from: "...") == "Untitled idea")
    }

    @Test func markdownMatchesTheDesign() {
        let note = Note(title: "Gym app", topic: "App \"Ideas\"", body: "Time the rest.", date: day)
        #expect(note.markdown(timeZone: utc) == """
        ---
        date: 2026-12-28
        topic: "App \\"Ideas\\""
        type: idea
        ---

        # Gym app

        Time the rest.

        """)
    }

    @Test func fileNamesAreSafeForObsidian() {
        #expect(FileName.clean("What/if: a [new] #app?") == "What if a new app")
        #expect(FileName.clean("..") == "Untitled")
        #expect(FileName.clean("../../secret") == "secret")
    }
}

@Suite struct VaultWriterTests {
    @Test func writesIntoTheTopicFolder() throws {
        let vault = try temporaryFolder()
        let path = try VaultWriter(vault: vault, timeZone: utc)
            .write(Note(plain: Idea(createdAt: day, transcript: "Gym app for rest times.")))
        #expect(path == "Sparkdust/2026-12-28 Gym app for rest times.md")
        let text = try String(contentsOf: vault.appendingPathComponent(path), encoding: .utf8)
        #expect(text.contains("Gym app for rest times."))
        #expect(!text.contains("topic:"))
    }

    @Test func neverReplacesAnExistingNote() throws {
        let vault = try temporaryFolder()
        let writer = VaultWriter(vault: vault, timeZone: utc)
        let first = try writer.write(Note(title: "Same", topic: "Trips", body: "one", date: day))
        let second = try writer.write(Note(title: "Same", topic: "Trips", body: "two", date: day))
        #expect(second == "Sparkdust/Trips/2026-12-28 Same 2.md")
        #expect(try String(contentsOf: vault.appendingPathComponent(first), encoding: .utf8).contains("one"))
    }

    @Test func missingVaultIsReported() throws {
        let gone = try temporaryFolder().appendingPathComponent("gone")
        #expect(throws: VaultWriter.Failure.vaultMissing) {
            try VaultWriter(vault: gone).write(Note(title: "A", topic: "B", body: "C", date: day))
        }
    }
}

@Suite struct IdeaStoreTests {
    @Test func keepsIdeasNewestFirst() async throws {
        let folder = try temporaryFolder()
        let store = try IdeaStore(folder: folder)
        try await store.save(Idea(createdAt: day, transcript: "old", status: .waiting))
        try await store.save(Idea(createdAt: day.addingTimeInterval(60), transcript: "new", status: .waiting))
        let reopened = try IdeaStore(folder: folder)
        #expect(try await reopened.all().map(\.transcript) == ["new", "old"])
    }

    @Test func aDamagedFileDoesNotHideTheRest() async throws {
        let folder = try temporaryFolder()
        let store = try IdeaStore(folder: folder)
        try await store.save(Idea(createdAt: day, transcript: "fine", status: .waiting))
        let damaged = folder.appendingPathComponent("damaged.json")
        try Data("{".utf8).write(to: damaged)
        #expect(try await store.all().map(\.transcript) == ["fine"])
        #expect(FileManager.default.fileExists(atPath: damaged.path))
    }

    @Test func recoversACutOffRecording() async throws {
        let store = try IdeaStore(folder: try temporaryFolder())
        try await store.save(Idea(createdAt: day, transcript: "half a thought", status: .recording))
        try await store.save(Idea(createdAt: day, transcript: "  ", status: .recording))
        try await store.recoverInterrupted()
        let ideas = try await store.all()
        #expect(ideas.map(\.transcript) == ["half a thought"])
        #expect(ideas.first?.status == .waiting)
    }
}

@Suite struct TranscriptTests {
    @Test func guessesAreReplacedAndSettledWordsStay() {
        var transcript = Transcript()
        transcript.add("Jim", isFinal: false)
        transcript.add("Gym app", isFinal: false)
        #expect(transcript.text == "Gym app")
        transcript.add("Gym app.", isFinal: true)
        transcript.add(" It times", isFinal: false)
        #expect(transcript.text == "Gym app. It times")
        #expect(transcript.settled == "Gym app.")
    }

    @Test func emptyResultsAddNothing() {
        var transcript = Transcript()
        transcript.add("One.", isFinal: true)
        transcript.add("  ", isFinal: true)
        #expect(transcript.text == "One.")
    }
}

@Suite struct IdeaDayTests {
    @Test func ideasAreGroupedByDayInOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let ideas = [day.addingTimeInterval(7200), day.addingTimeInterval(3600), day.addingTimeInterval(-60)]
            .map { Idea(createdAt: $0) }
        let days = IdeaDay.group(ideas, calendar: calendar)
        #expect(days.map(\.ideas.count) == [2, 1])
        #expect(days.first?.id == day)
        #expect(IdeaDay.group([], calendar: calendar).isEmpty)
    }
}
