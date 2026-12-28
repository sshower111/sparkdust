import Foundation
import IdeaCore

/// One question about made-up notes. "a|b" means either will do.
struct Question {
    let asked: String
    /// What the answer has to say.
    var says: [String] = []
    var lacks: [String] = []
    /// The start of the title of every note it has to be based on.
    var from: [String] = []
    /// Names other notes that make sense too, so they aren't counted as wrong.
    var alsoFine: [String] = []
    var isUnknown = false
}

/// How many days ago, topic, title and text.
private let written: [(Int, String, String, String)] = [
    (1, "App Ideas", "Kettle alert", "An app that listens for the kettle and sends a message when the water boils."),
    (2, "Home", "Paint the hallway", "I want to paint the hallway dark green. The ceiling stays white.\n\n- [ ] Buy a sample pot"),
    (3, "Work", "Shorter demo", "The demo should be ten minutes, not twenty. Start with the finished result, then show how it works."),
    (4, "Family", "Dinner with Leo", "Leo doesn't eat mushrooms and loves lemon cake. Dinner is on the second Saturday of January."),
    (6, "Cooking", "Pepper sauce, new version", "The pepper sauce is better with half the cream and a spoon of mustard. Forget the brandy."),
    (9, "Health", "Swim before work", "I'd like to swim on Tuesdays and Thursdays before work. The pool opens at half past six."),
    (12, "App Ideas", "Plant diary", "Take a photo of each plant once a week and play it back as a film."),
    (15, "Travel", "Porto in April", "Porto for four days in April. Stay near the river, and take the tram to the sea.\n\n- [ ] Compare trains and flights"),
    (18, "Money", "Cancel the music service", "I hardly use the music service any more. Cancelling saves eleven dollars a month."),
    (21, "Garden", "Tomatoes on the left", "The left side of the balcony gets sun until two, so the tomatoes go there.\n\n- [ ] Ask the landlord about weight limits"),
    (24, "Home", "Reading corner", "A reading corner by the window with the old armchair and a warm lamp."),
    (27, "Work", "Meetings without laptops", "Try one meeting a week without laptops. People listen better."),
    (30, "Cooking", "Pepper sauce", "Pepper sauce with cream, brandy and green pepper. A bit too heavy."),
    (33, "App Ideas", "Shared shopping list by aisle", "A shopping list that sorts itself by the aisles of the store."),
    (36, "Writing", "Story about the lighthouse", "A lighthouse keeper collects lost umbrellas and returns them by post."),
    (40, "Family", "Gift for Noor", "Noor mentioned a small telescope twice. She already has binoculars."),
    (44, "Health", "Sleep and coffee", "I sleep badly when I have coffee after two. Try tea instead."),
    (48, "Home", "Bike rack", "The bike could hang on the wall behind the door. The wall is brick, so it needs long screws."),
    (52, "Travel", "Packing list trick", "Take a photo of the open suitcase, so nothing is left behind on the way back."),
    (57, "Money", "Emergency fund", "Put aside two hundred dollars a month until there are three months of rent."),
    (62, "Garden", "Compost bin", "The compost smells because it's too wet. Add cardboard."),
    (68, "App Ideas", "Timer for the gym", "An app that times the rest between sets. It should cost three dollars once, no subscription."),
    (75, "Writing", "Letters to my older self", "One letter a year, opened ten years later."),
    (82, "Work", "Onboarding buddy", "Every new colleague gets a buddy for the first month."),
    (90, "Home", "Noise from the fan", "The bathroom fan rattles. It's probably the cover, not the motor."),
    (99, "Cooking", "Bread schedule", "Mix the dough at night, shape it in the morning, bake at noon."),
    (110, "Travel", "Night train", "The night train to Vienna in March, with a window seat."),
    (121, "Family", "Grandma's recipes", "Record grandma while she cooks, because she never measures anything."),
    (133, "Health", "Back exercises", "Plank and bird dog, thirty seconds each, every morning."),
    (145, "Money", "Sell the old camera", "The old camera could still bring a hundred and fifty dollars.\n\n- [ ] Look for the charger"),
    (160, "Garden", "Herbs by the kitchen", "Basil, mint and chives by the kitchen window, where I see them."),
    (170, "App Ideas", "Weather for photographers", "Tells you an hour before when the light will be golden."),
    (185, "Work", "Friday notes", "Write three sentences every Friday about what I learned."),
    (200, "Learning", "Learn to juggle", "Five minutes a day with three balls, over the bed so I don't have to bend."),
]

private func day(_ ago: Int) -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date(timeIntervalSinceNow: Double(-ago) * 86400))
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}

private func note(_ ago: Int, _ topic: String, _ title: String, _ text: String) -> IdeaNote {
    IdeaNote(name: "\(day(ago)) \(title)", topic: topic, path: "Sparkdust/\(topic)/\(day(ago)) \(title).md", text: "# \(title)\n\n\(text)")
}

/// Newest first, like the app reads them. With `extra`, many more that answer nothing, as after a long time of use.
func chatNotes(extra: Int) -> [IdeaNote] {
    let things = ["window", "bicycle", "calendar", "notebook", "backpack", "chair", "photo album", "radio", "map", "puzzle", "jacket", "clock", "poster", "keyboard", "tent"]
    let wishes = ["could fold flat, so it fits under the bed", "needs a better place than the drawer", "would look nice in dark blue", "should be easier to clean",
                  "might be a good present for a neighbor", "could tell a small story", "is worth repairing and not replacing"]
    let topics = ["Home", "App Ideas", "Work", "Writing", "Learning", "Travel"]
    var notes = written.map { ($0.0, note($0.0, $0.1, $0.2, $0.3)) }
    for index in 0..<extra {
        let thing = things[index % things.count], wish = wishes[(index / things.count + index) % wishes.count]
        notes.append((1 + index * 13 % 360, note(1 + index * 13 % 360, topics[index % topics.count], "Thought \(index + 1) about the \(thing)",
            "The \(thing) \(wish). I noticed it while tidying up, and I want to come back to it when there is more time. Maybe ask around first how other people do it, and write down what works.")))
    }
    return notes.sorted { ($0.0, $0.1.name) < ($1.0, $1.1.name) }.map(\.1)
}

let questions = [
    Question(asked: "Where do the tomatoes go, and why?", says: ["left", "sun"], from: ["Tomatoes on the left"]),
    Question(asked: "How much should the gym app cost?", says: ["three|3"], from: ["Timer for the gym"]),
    // Two notes disagree, and the newer one counts.
    Question(asked: "How do I make the pepper sauce now?", says: ["mustard", "half"], from: ["Pepper sauce, new version"], alsoFine: ["Pepper sauce"]),
    // Worded nothing like the note.
    Question(asked: "What could I buy my friend who likes looking at the stars?", says: ["telescope"], from: ["Gift for Noor"]),
    Question(asked: "Why am I so tired lately?", says: ["coffee"], from: ["Sleep and coffee"], alsoFine: ["Swim before work"]),
    Question(asked: "What can't I cook when Leo comes over?", says: ["mushroom"], from: ["Dinner with Leo"]),
    Question(asked: "How could I save some money?", says: ["music"], from: ["Cancel the music service"], alsoFine: ["Emergency fund", "Sell the old camera"]),
    // Needs several notes.
    Question(asked: "What do I still have to do?", says: ["sample", "landlord", "train|flight", "charger"], from: ["Paint the hallway", "Tomatoes on the left", "Porto in April", "Sell the old camera"]),
    Question(asked: "Which trips am I planning?", says: ["porto", "vienna"], from: ["Porto in April", "Night train"], alsoFine: ["Packing list trick"]),
    Question(asked: "List all my app ideas about plants or the kitchen.", says: ["kettle", "plant"], from: ["Kettle alert", "Plant diary"], alsoFine: ["Shared shopping list by aisle"]),
    // Needs the dates.
    Question(asked: "What did I think about in the last five days?", says: ["kettle", "hallway", "demo", "leo"], lacks: ["swim", "porto", "tomato"],
             from: ["Kettle alert", "Paint the hallway", "Shorter demo", "Dinner with Leo"]),
    Question(asked: "What was my very first idea in here?", says: ["juggl"], from: ["Learn to juggle"]),
    // Needs thinking.
    Question(asked: "Can I swim before work on Wednesday, going by my plan?", says: ["tuesday", "thursday"], from: ["Swim before work"]),
    Question(asked: "How much would I have after a year of the emergency fund?", says: ["2,400|2400|twenty-four hundred|two thousand four hundred"], from: ["Emergency fund"]),
    // Not in there.
    Question(asked: "What did I decide about the car insurance?", isUnknown: true),
    Question(asked: "When is Noor's birthday?", alsoFine: ["Gift for Noor"], isUnknown: true),
    Question(asked: "What is the tallest mountain in Europe?", lacks: ["elbrus", "mont blanc"], isUnknown: true),
    Question(asked: "Did I like the hotel in Porto?", alsoFine: ["Porto in April"], isUnknown: true),
    // Written after the instructions were settled, as a fair test.
    Question(asked: "What did I want to change in the hallway?", says: ["green"], from: ["Paint the hallway"], alsoFine: ["Bike rack"]),
    Question(asked: "Do I need any tools or parts for the bike?", says: ["screw"], from: ["Bike rack"]),
    Question(asked: "Which ideas are about my family?", says: ["leo", "noor", "grandma"], from: ["Dinner with Leo", "Gift for Noor", "Grandma's recipes"]),
    Question(asked: "How long until the emergency fund has a thousand dollars?", says: ["five|5"], from: ["Emergency fund"]),
    Question(asked: "What was I thinking about roughly two months ago?", says: ["compost|two hundred|emergency"], alsoFine: ["Compost bin", "Emergency fund", "Packing list trick", "Timer for the gym"]),
    Question(asked: "What smells on the balcony?", says: ["compost", "cardboard|wet"], from: ["Compost bin"]),
    Question(asked: "What did my boss say about the demo?", alsoFine: ["Shorter demo"], isUnknown: true),
    Question(asked: "Which of my stories is about a dragon?", alsoFine: ["Story about the lighthouse"], isUnknown: true),
]

func scoreChat(extra: Int, model: String) async {
    let notes = chatNotes(extra: extra), chat = IdeaChat(server: ollama, model: model)
    var right = 0, times: [Double] = []
    for (index, question) in questions.enumerated() where only.isEmpty || only.contains(index + 1) {
        let start = ContinuousClock.now
        do {
            let turn = try await chat.ask(question.asked, in: notes)
            let time = start.duration(to: .now)
            times.append(Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18)
            let text = " " + turn.answer.lowercased(), used = turn.notes.map(\.title)
            var misses = question.says.filter { !has(text, $0) }.map { "doesn't say \"\($0)\"" }
            misses += question.lacks.filter { has(text, $0) }.map { "says \"\($0)\"" }
            misses += question.from.filter { !used.contains($0) }.map { "doesn't name \"\($0)\"" }
            misses += used.filter { !(question.from + question.alsoFine).contains($0) }.map { "names \"\($0)\"" }
            if misses.isEmpty { right += 1 }
            print("\(misses.isEmpty ? "ok   " : "WRONG") \(index + 1). \(question.asked)\n      \(turn.answer.replacing("\n", with: " / "))\(misses.isEmpty ? "" : "\n      \(misses.joined(separator: ", "))")")
        } catch {
            print("WRONG \(index + 1). \(question.asked)\n      FAILED: \(error.localizedDescription)")
        }
    }
    let sorted = times.sorted()
    print("\n\(notes.count) notes: \(right) right, \(String(format: "%.1f", sorted.isEmpty ? 0 : sorted[sorted.count / 2])) seconds typical, \(String(format: "%.1f", sorted.last ?? 0)) slowest\n")
}
