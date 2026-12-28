// Scores how well an AI tidies made-up ideas:
//   swift run -c release compare            the AI on this Mac
//   swift run -c release compare --claude   Claude, paid, with the key in ANTHROPIC_API_KEY
//   swift run -c release compare --chat     how well the chat answers questions, with few and with many ideas
//   … --only 9 12                           just these samples
//   … --heard pairs.json                    what two listeners made of the samples when they were spoken, instead of the samples
//   … --heard pairs.json --one              only the first listener
import Foundation
import IdeaCore

// Each line shows up at once, also in a file.
setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
let usesClaude = arguments.contains("--claude")
struct Heard: Decodable { let transcript: String, alsoHeard: String }
let heard = try arguments.firstIndex(of: "--heard").map { try JSONDecoder().decode([Heard].self, from: Data(contentsOf: URL(filePath: arguments[$0 + 1]))) }
let only = Set(arguments.compactMap(Int.init))
let ollama = URL(string: "http://localhost:11434")!
let cleaner: any IdeaCleaner = usesClaude
    ? ClaudeCleaner(apiKey: ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"])
    : OllamaCleaner(server: ollama)

/// Whole words and phrases, so "ad" isn't found in "add".
func has(_ text: String, _ wanted: String) -> Bool {
    wanted.split(separator: "|").contains { option in
        text.range(of: "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: option.trimmingCharacters(in: .whitespaces)), options: .regularExpression) != nil
    }
}

if arguments.contains("--chat") {
    for extra in arguments.contains("--many") ? [300] : arguments.contains("--few") ? [0] : [0, 300] { await scoreChat(extra: extra, model: OllamaCleaner.defaultModel) }
    exit(0)
}

struct Score { var good = 0, all = 0; mutating func add(_ isGood: Bool) { good += isGood ? 1 : 0; all += 1 } }
var kept = Score(), removed = Score(), topic = Score(), links = Score(), actions = Score(), tests = Score()
var times: [Double] = []

for (index, sample) in samples.enumerated() where only.isEmpty || only.contains(index + 1) {
    let start = ContinuousClock.now
    let idea: CleanedIdea
    do {
        var words = heard?[index].transcript ?? sample.spoken
        if let heard, !arguments.contains("--one") { words = try await SecondHearing(server: ollama).merge(heard[index].alsoHeard, into: words) }
        idea = try await cleaner.clean(words, vault: vault)
    } catch {
        print("\(index + 1). FAILED: \(error.localizedDescription)")
        sample.keeps.forEach { _ in kept.add(false) }
        continue
    }
    let time = start.duration(to: .now)
    times.append(Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18)

    var misses: [String] = []
    func check(_ score: inout Score, _ isGood: Bool, _ miss: String) {
        score.add(isGood)
        if !isGood { misses.append(miss) }
    }
    let text = " " + idea.text.lowercased()
    for word in sample.keeps { check(&kept, has(text, word), "lost \"\(word)\"") }
    for word in sample.drops { check(&removed, !has(text, word), "kept \"\(word)\"") }
    // What the app would really do with the answer, after its own checks.
    let note = Note(idea, of: Idea(transcript: sample.spoken), vault: vault)
    if sample.isTest {
        check(&topic, note.topic.isEmpty, "topic \(note.topic)")
    } else {
        let isRight = sample.topics.isEmpty ? !note.topic.isEmpty && !vault.topics.contains(note.topic) : sample.topics.contains(note.topic)
        check(&topic, isRight, "topic \(note.topic)")
    }
    let linked = vault.notes.filter { note.body.contains("[[\($0)]]") }
    check(&links, Set(linked) == Set(sample.links), "links \(linked)")
    let todo = idea.actionItems.map { " " + $0.lowercased() }
    let isRight = sample.actions.isEmpty ? todo.isEmpty : sample.actions.allSatisfy { word in todo.contains { has($0, word) } }
    check(&actions, isRight, "to do \(idea.actionItems)")
    check(&tests, (idea.isTest ?? false) == sample.isTest, "test \(idea.isTest ?? false)")

    print("\(index + 1). [\(note.topic)] \(idea.title)\n   \(idea.text)" + (misses.isEmpty ? "" : "\n   MISSED: " + misses.joined(separator: ", ")))
}

func line(_ name: String, _ score: Score) {
    print(name.padding(toLength: 30, withPad: " ", startingAt: 0) + "\(score.good) of \(score.all)")
}
print("")
line("Details kept", kept)
line("Filler and mistakes removed", removed)
line("Right topic", topic)
line("Right links", links)
line("Right to-dos", actions)
line("Tests recognized", tests)
let sorted = times.sorted()
if let slowest = sorted.last { print(String(format: "Seconds per idea              %.1f typical, %.1f slowest", sorted[sorted.count / 2], slowest)) }
