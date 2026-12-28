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

@Suite struct LiveWordsTests {
    private func words(_ steps: [(String, Bool)]) -> [LiveWords] {
        var transcript = Transcript()
        var live = LiveWords()
        return steps.map { words, isFinal in
            transcript.add(words, isFinal: isFinal)
            live.update(to: transcript)
            #expect(live.words.map(\.text).joined(separator: " ") == transcript.text)
            #expect(Set(live.words.map(\.id)).count == live.words.count)
            return live
        }
    }

    @Test func onlyTheWordsThatChangedAreNew() {
        let steps = words([("I want short goods in sport dust", false), ("I want shortcuts in Sparkdust", false)])
        let before = steps[0].words.map(\.id), after = steps[1].words.map(\.id)
        #expect(after[0...1] == before[0...1])
        #expect(after[3] == before[4]) // "in"
        #expect(!before.contains(after[2]) && !before.contains(after[4]))
    }

    @Test func punctuationAndSettlingKeepTheWord() {
        let steps = words([("gym app", false), ("Gym app.", true), ("it", false)])
        #expect(steps[1].words.map(\.id) == steps[0].words.map(\.id))
        #expect(steps[2].words.map(\.isSettled) == [true, true, false])
    }

    @Test func repeatedAndVanishingWords() {
        _ = words([("the the the cat", false), ("the cat the", false), ("", false), ("new", true), ("- new", false), ("new new", true)])
    }
}

@Suite struct LikelyWordsTests {
    @Test func topicsAreAddedOnceAndTheListStaysShort() {
        let list = LikelyWords.list(topics: ["Garden", "Obsidian"] + (0..<100).map { "Topic \($0)" })
        #expect(list.contains("Garden"))
        #expect(list.filter { $0 == "Obsidian" }.count == 1)
        #expect(list.count <= 60)
    }
}

@Suite struct IdeaSearchTests {
    private func idea(_ title: String, _ text: String, topic: String, summary: String = "") -> Idea {
        Idea(transcript: "spoken", tidy: CleanedIdea(title: title, summary: summary, text: text, topic: topic))
    }

    private func titles(_ ideas: [Idea]) -> [String] { ideas.map { $0.tidy?.title ?? $0.transcript } }

    @Test func whatAnIdeaIsAboutComesBeforeAMention() {
        let ideas = [
            idea("Saturday shopping", "Onions, pork, rice and soap.", topic: "Home", summary: "Buy onions, pork, rice and soap."),
            idea("Dumplings", "Half with pork. The pork ones need longer.", topic: "Cooking"),
            idea("Slow pork ramen", "Ready by noon.", topic: "Cooking"),
            idea("Lentil soup", "With lemon.", topic: "Cooking"),
        ]
        let pork = IdeaSearch("Pork", in: ideas)
        #expect(titles(pork.about) == ["Slow pork ramen", "Dumplings"])
        #expect(titles(pork.mentions) == ["Saturday shopping"])
        #expect(titles(IdeaSearch("cooking", in: ideas).about) == ["Dumplings", "Slow pork ramen", "Lentil soup"])
        // Every word counts, except the ones that say nothing.
        #expect(titles(IdeaSearch("the pork soap", in: ideas).mentions) == ["Saturday shopping"])
        #expect(IdeaSearch("pork lemon", in: ideas).isEmpty)
    }

    @Test func wordsMatchFromTheirStart() {
        let ideas = [idea("Café by the sea", "Tomato toast.", topic: "Travel"), Idea(transcript: "Not tidied yet, but about gardens")]
        for typed in ["cafe", "CAF", "café ", "sea"] { #expect(titles(IdeaSearch(typed, in: ideas).about) == ["Café by the sea"], "\(typed)") }
        for typed in ["tom", "tomatoes"] { #expect(titles(IdeaSearch(typed, in: ideas).mentions) == ["Café by the sea"], "\(typed)") }
        #expect(IdeaSearch("garden", in: ideas).mentions.map(\.transcript) == ["Not tidied yet, but about gardens"])
        for typed in ["", "  ", "?", "oast", "tomatillo"] { #expect(IdeaSearch(typed, in: ideas).isEmpty, "\(typed)") }
    }

    @Test func oddWordsAreFoundToo() {
        let ideas = [
            idea("Don’t forget the to-do list", "Wi-Fi at 3.50 per hour, 100% cotton.", topic: "Home"),
            idea("陽台種番茄", "左邊有太陽。", topic: "花園"),
            idea("Straße nach Zürich", "Crème brûlée.", topic: "Travel"),
            idea("🍅🍅", "Only a picture in words.", topic: "Garden"),
            idea("C++ and C#", "x", topic: "Work"),
        ]
        func first(_ typed: String) -> String? { let found = IdeaSearch(typed, in: ideas); return titles(found.about + found.mentions).first }
        for typed in ["don't", "don’t", "dont", "DON'T", "to-do", "todo", "to do", "wi-fi", "wifi", "wi fi", "3.50", "100", "100%"] { #expect(first(typed) == "Don’t forget the to-do list", "\(typed)") }
        for typed in ["番茄", "陽台", "太陽", "花園", "番", "種番茄 太陽"] { #expect(first(typed) == "陽台種番茄", "\(typed)") }
        for typed in ["strasse", "straße", "zurich", "ZÜRICH", "creme brulee"] { #expect(first(typed) == "Straße nach Zürich", "\(typed)") }
        #expect(first("🍅") == "🍅🍅")
        #expect(first("c++") == "C++ and C#")
        // Signs that say nothing on their own.
        for typed in ["-", "...", "%%", "\n", "'", "👻", String(repeating: "x", count: 10_000)] { #expect(first(typed) == nil, "\(typed.prefix(10))") }
    }

    @Test func unfinishedAndUnusualIdeasAreFound() {
        let note = CleanedIdea(title: "Checkout", summary: "A nice button", text: "I like it.", actionItems: ["Call the plumber"], topic: "", picture: "A lantern shop page.")
        let ideas = [
            Idea(transcript: "", hasScreenshot: true),
            Idea(transcript: "Broken pipe", problem: "The vault can't be opened."),
            Idea(transcript: "spoken words", tidy: note, notePath: "Sparkdust/Repairs/2026-12-28 Checkout.md"),
            Idea(transcript: "one two", tidy: CleanedIdea(title: "Microphone test", summary: "", text: "one two", topic: "Test", isTest: true)),
        ]
        #expect(IdeaSearch("pipe", in: ideas).mentions == [ideas[1]])
        for typed in ["plumber", "lantern", "nice"] { #expect(IdeaSearch(typed, in: ideas).mentions == [ideas[2]], "\(typed)") }
        // The real folder counts, even when the AI meant another one.
        #expect(IdeaSearch("repairs", in: ideas).about == [ideas[2]])
        #expect(IdeaSearch("microphone", in: ideas).about == [ideas[3]])
        #expect(IdeaSearch("pipe", in: []).isEmpty)
    }

    @Test func everyIdeaIsFoundOnceAndTheNewestFirst() {
        let ideas = (0..<50).map { idea("Pork \($0)", "pork pork", topic: "Pork") }
        let found = IdeaSearch("pork por po", in: ideas)
        #expect(found.about == ideas && found.mentions.isEmpty)
    }

    /// It runs again with every letter typed.
    @Test func thousandsOfIdeasAreSearchedInAMoment() {
        let long = String(repeating: "The balcony gets sun until two, so the tomatoes go there. ", count: 12)
        let ideas = (0..<3_000).map { idea("Thought \($0)", long, topic: "Garden") }
        let index = IdeaSearch.Index(ideas)
        let time = ContinuousClock().measure { #expect(IdeaSearch("tomatoes 2999", in: index).about.count == 1) }
        print("SEARCH 3000 ideas in \(time)")
    }
}

@Suite struct IdeaTopicTests {
    @Test func ideasAreGroupedByTopicWithTheNewestFirst() {
        func tidy(_ topic: String, isTest: Bool = false) -> CleanedIdea { CleanedIdea(title: "T", summary: "S", text: "T", topic: topic, isTest: isTest) }
        let ideas = [
            Idea(transcript: "1", status: .saved, notePath: "Sparkdust/2026-12-28 Untidied.md"),
            Idea(transcript: "2", status: .saved, tidy: tidy("Plants"), notePath: "Sparkdust/Garden/2026-12-28 Basil.md"),
            Idea(transcript: "3", tidy: tidy("App Ideas")),
            Idea(transcript: "4", tidy: tidy(" garden ")),
            Idea(transcript: "5", tidy: tidy("Test", isTest: true)),
            Idea(transcript: "6"),
        ]
        let topics = IdeaTopic.group(ideas)
        #expect(topics.map(\.name) == ["Garden", "App Ideas", nil])
        #expect(topics.map { $0.ideas.map(\.transcript) } == [["2", "4"], ["3"], ["1", "5", "6"]])
        #expect(Set(topics.map(\.id)).count == 3)
        #expect(IdeaTopic.group([]).isEmpty)
    }
}
