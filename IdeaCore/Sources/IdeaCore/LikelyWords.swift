/// Names a speech engine wouldn't expect, so it hears them right more often.
/// The AI that tidies doesn't get them: it would put them where they were never said.
public enum LikelyWords {
    static let names = [appName, "Obsidian", "Markdown", "Shortcuts", "Ollama", "Gemma", "Claude", "Tailscale", "GitHub", "iPhone"]

    public static func list(topics: [String]) -> [String] {
        // Topics that are already in the list aren't repeated, and a long list would weaken every hint in it.
        names + topics.filter { !names.contains($0) }.prefix(50)
    }
}
