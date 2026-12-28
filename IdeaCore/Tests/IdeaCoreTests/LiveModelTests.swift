import Foundation
import Testing
@testable import IdeaCore

/// Asks the real AI on this Mac, so these only run when asked for: `SPARKDUST_LIVE=1 swift test --filter LiveModelTests`.
/// Every idea in here is made up.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARKDUST_LIVE"] != nil), .serialized)
struct LiveModelTests {
    private let vault = VaultContents(topics: ["App Ideas", "Garden", "Travel"], notes: ["Balcony tomato varieties", "Lisbon food list"])
    private let mac = OllamaCleaner(server: URL(string: "http://localhost:11434")!)

    private func tidy(_ spoken: String) async throws -> CleanedIdea {
        let idea = try await mac.clean(spoken, vault: vault)
        print("SAID   \(spoken)\nTIDY   [\(idea.topic)] \(idea.title) | \(idea.text) | do: \(idea.actionItems) | test: \(idea.isTest ?? false)\n")
        return idea
    }

    @Test(arguments: [
        ("the bread needs more flower and an our in the oven", ["flour", "hour"], ["flower"]),
        ("plant basil next to the tomatoes and check the whether before I water them", ["weather"], ["whether"]),
    ])
    func repairsWordsThatSoundTheSame(spoken: String, has: [String], lacks: [String]) async throws {
        let text = try await tidy(spoken).text.lowercased()
        for word in has { #expect(text.contains(word)) }
        for word in lacks { #expect(!text.contains(word)) }
    }

    @Test func dropsFalseStarts() async throws {
        let text = try await tidy("let's meet on Tuesday no wait on Thursday at um at the the harbor cafe to plan the Lisbon trip").text
        #expect(text.contains("Thursday"))
        #expect(!text.contains("Tuesday") && !text.contains("the the") && !text.lowercased().contains(" um"))
    }

    @Test(arguments: [
        ("okay so new features for the plant app um first it should remind me to water then it should have like a photo diary and also a way to share a plant with a friend and maybe a widget", 4),
        ("things to pack for Lisbon the grey jacket two pairs of shoes sunscreen and the small camera", 4),
        ("so to fix the shelf first take everything off then sand the edges then paint it white and let it dry for two days", 3),
        ("so I've been thinking about the reading corner um the lamp is too dark and the chair hurts my back so for the new one I want a tall lamp with warm light a chair with like a high back a small table for tea and maybe a shelf for the books I'm reading right now but only if it all fits under four hundred dollars oh and separately I should ask Dana if she still has that old rug because it would look great there", 4),
        ("first water the seeds next put the foil on and after about a week take it off again and move them to the window", 3),
        ("call Mina about the keys and buy bread", 0),
        ("I was walking by the river and thought the balcony could use a bench because I never sit out there and maybe Leo would come over more often", 0),
    ])
    func spokenListsAreNumbered(spoken: String, atLeast: Int) async throws {
        let text = try await tidy(spoken).text
        let count = TextBlock.blocks(of: text).reduce(0) { if case .list(let items, true) = $1 { $0 + items.count } else { $0 } }
        #expect(atLeast == 0 ? count == 0 : count >= atLeast)
        // Nothing is said twice.
        #expect(text.count < spoken.count + 30)
    }

    /// Unusual words that make sense where they are must survive.
    @Test func leavesRealWordsAlone() async throws {
        #expect(try await tidy("the kiosk near the stadium could sell short goods like towels").text.lowercased().contains("short goods"))
        #expect(try await tidy("the bakery should mark down the bread after six").text.lowercased().contains("mark down the bread"))
        #expect(try await tidy("glue a tail on the scale model of the dragon").text.lowercased().contains("tail on the scale"))
        let unclear = try await tidy("so the new parts of the app are a dark icon spot big phones and git tar lessons").text.lowercased()
        #expect(unclear.contains("spot") && !unclear.contains("sparkdust") && !unclear.contains("github"))
        // Whisper gets the names right. What it doesn't know stays recognizable instead of turning into another product.
        let odd = try await tidy("I want to build a full pudding app and the switch charts should be bigger").text.lowercased()
        #expect(odd.contains("pudding") && odd.contains("switch charts"))
        #expect(try await tidy("name the cat Zorblax or maybe Quimby").text.contains("Zorblax"))
    }

    /// The Mac missed a word that the phone caught, or it caught everything and the phone's mistakes must stay out.
    @Test(arguments: [
        ("For the salad I need lime juice, lime juice, chili, peanuts and mint, and then I let it rest for 10 minutes.",
         "For this a lad I need fish source, lime shoes, chilly, pea nuts and mint, um, fish sauce, and then I led it rest for 10 minutes.",
         "For the salad I need lime juice, lime juice, chili, peanuts and mint, fish sauce, and then I let it rest for 10 minutes."),
        ("The shed needs a new lock, a new lock and a lamp by the door.", "The shad needs a new log, a new hinge and a lamb by the door.",
         "The shed needs a new lock, a new hinge and a lamp by the door."),
        ("For my bag I should do the plank and not sit so long.", "For my back I should do the blank and not sit so wrong.", "For my back I should do the plank and not sit so long."),
        ("Bring the tent, the tent and the big torch.", "Bring the tent, the stove and the pig torch.", "Bring the tent, the stove and the big torch."),
        ("Order the wood and the screws, and sand it on Saturday.", "Order the wood and the screws, wood glue, and sand it on Saturday.",
         "Order the wood and the screws, wood glue, and sand it on Saturday."),
        ("Ask Mina to feed the cat on Sunday, and leave the key.", "Ask Mina to feet the cat on some day, and leave the kid.", nil),
        ("The app should buzz the watch at ten seconds.", "The app should bus the wash at ten seconds.", nil),
        ("Water the pots in the morning, and turn the lemon tree a bit.", "Water the parts in the morning, and turn the lemon tree a bed.", nil),
        ("The story is about a lighthouse keeper named Orla.", "The story is about a lighthouse keeper named Oliver.", nil),
        ("I love it, love it, and want to keep it.", "I love it, laugh at, and want to keep it.", nil),
        ("Meet at the harbor at seven, then eat.", "Meet at the harbor at seven, oh dear, then eat.", nil),
    ] as [(String, String, String?)])
    func usesTheSecondHearingOnlyForGaps(mac transcript: String, phone: String, better: String?) async throws {
        let merged = try await SecondHearing(server: URL(string: "http://localhost:11434")!).merge(phone, into: transcript)
        #expect(merged == better ?? transcript)
    }

    @Test(arguments: [
        ("test one two three", true), ("hello hello is this thing working", true), ("testing testing okay it works", true),
        ("test one two three okay so an idea for a birdhouse with a tiny camera inside", false),
        ("I want to test three kinds of tomatoes on the balcony", false),
    ])
    func tellsTestsFromIdeas(spoken: String, isTest: Bool) async throws {
        #expect(try await tidy(spoken).isTest == isTest)
    }
}

/// Half an hour of talking, through the gatekeeper, which gives up after two silent minutes. Takes over two minutes itself:
/// `SPARKDUST_LIVE=long swift test --filter LongIdeaTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARKDUST_LIVE"] == "long"))
struct LongIdeaTests {
    @Test func aVeryLongIdeaIsTidiedWhole() async throws {
        let things = ["fern shelf", "rain barrel", "herb ladder", "bee hotel", "clay pots", "folding bench", "worm bin"]
        let spoken = (1...170).map { "Um so for week \($0) I want to put the \(things[$0 % 7]) next to the railing because it needs about \($0 * 3) centimeters of space and it costs maybe \($0 * 2) dollars." }
        let clock = ContinuousClock.now
        let idea = try await OllamaCleaner(server: URL(string: "http://localhost:11435")!).clean(spoken.joined(separator: " "), vault: VaultContents(topics: ["Garden"]))
        let missing = (1...170).filter { idea.text.range(of: "week \($0)\\b", options: [.regularExpression, .caseInsensitive]) == nil }
        print("LONG   \(clock.duration(to: .now)) | \(idea.title) | \(idea.text.split(separator: " ").count) words | missing weeks \(missing)")
        #expect(missing.isEmpty)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARKDUST_LIVE"] != nil), .serialized)
struct LiveChatTests {
    private let chat = IdeaChat(server: URL(string: "http://localhost:11434")!)

    private func ask(_ question: String, after earlier: [IdeaChat.Turn] = []) async throws -> IdeaChat.Turn {
        let clock = ContinuousClock.now
        let turn = try await chat.ask(question, after: earlier, in: madeUpNotes)
        print("ASK    \(question)\nANSWER \(turn.answer) | \(turn.notes.map(\.name)) | \(clock.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))\n")
        return turn
    }

    @Test func findsAndNamesTheRightNotes() async throws {
        #expect(try await ask("Where should the tomatoes go, and why?").notes.map(\.topic) == ["Garden"])
        // Worded nothing like the note.
        #expect(try await ask("What could I give my sibling Robin for a birthday?").notes.map(\.topic) == ["Family"])
        let apps = try await ask("Which app ideas did I have?")
        #expect(Set(apps.notes.map(\.name)) == ["2026-12-20 Rest timer for the gym", "2026-12-02 Coffee map"])
        let price = try await ask("What should the first one cost?", after: [apps])
        #expect(price.answer.contains("3") && price.notes.first?.name == "2026-12-20 Rest timer for the gym")
    }

    @Test func readsAttachedPictures() async throws {
        let shop = try #require(Screenshot.prepared(from: madeUpPicture()))
        let total = try await chat.ask("What does the lantern set cost with shipping?", pictures: [shop], in: madeUpNotes)
        print("ASK    lantern\nANSWER \(total.answer) | \(total.notes.map(\.name))\n")
        #expect(total.answer.contains("22.50") && total.notes.isEmpty)
        let later = try await chat.ask("And how much of that is shipping?", after: [total], in: madeUpNotes)
        print("ASK    shipping\nANSWER \(later.answer)\n")
        #expect(later.answer.contains("4.50"))
        // The picture and a note together.
        let both = try await chat.ask("Is this total more or less than what my gym app should cost?", pictures: [shop], in: madeUpNotes)
        print("ASK    both\nANSWER \(both.answer) | \(both.notes.map(\.name))\n")
        #expect(both.answer.lowercased().contains("more") && both.notes.map(\.name) == ["2026-12-20 Rest timer for the gym"])
        let missing = try await chat.ask("Which delivery date does it show?", pictures: [shop], in: madeUpNotes)
        print("ASK    date\nANSWER \(missing.answer)\n")
        #expect(missing.answer.firstMatch(of: /\d/) == nil)
    }

    /// Notes that have nothing to do with it must not be named.
    @Test func answersFromSeveralPhotosAlone() async throws {
        let boxes = try [24, 36, 48].map { try #require(Screenshot.prepared(from: madeUpPicture(lines: ["Box", "\($0) screws"]))) }
        for question in ["How many screws are in the boxes in total?", "Which box has the fewest screws?"] {
            let turn = try await chat.ask(question, pictures: boxes, in: madeUpNotes)
            print("ASK    \(question)\nANSWER \(turn.answer) | \(turn.notes.map(\.name))\n")
            #expect(turn.answer.contains(question.contains("total") ? "108" : "24") && turn.notes.isEmpty)
            #expect(!turn.answer.lowercased().contains("your notes"))
        }
    }

    @Test func readsALongScreenshot() async throws {
        for height in [3_000, 6_000, 12_000] {
            let page = try #require(Screenshot.prepared(from: madeUpPicture(width: 1200, height: height)))
            let turn = try await chat.ask("What does the lantern set cost with shipping?", pictures: [page], in: madeUpNotes)
            print("ASK    long \(height)\nANSWER \(turn.answer)\n")
            #expect(turn.answer.contains("22.50"))
        }
    }

    /// The most and the largest pictures, the way the phone sends them.
    @Test func fourLargePicturesGetThroughTheGatekeeper() async throws {
        let noise = try #require(Screenshot.prepared(from: madeUpPicture(width: 1200, height: 1500, noise: true)))
        let shop = try #require(Screenshot.prepared(from: madeUpPicture()))
        let clock = ContinuousClock.now
        let turn = try await IdeaChat(server: URL(string: "http://localhost:11435")!)
            .ask("One of these is a checkout page. What is the total?", pictures: [noise, noise, noise, shop], in: madeUpNotes)
        print("ASK    four pictures of \(noise.count) bytes\nANSWER \(turn.answer) | \(clock.duration(to: .now))\n")
        #expect(turn.answer.contains("22.50"))
    }

    @Test func saysWhenTheNotesDoNotKnow() async throws {
        let turn = try await ask("What did I decide about the car insurance?")
        #expect(turn.notes.isEmpty)
        #expect(!(try await ask("What is the capital of France?").answer.contains("Paris")))
    }
}
