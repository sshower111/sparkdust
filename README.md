# Sparkdust

**Spark it. Spill it. Let it go.**

An iPhone app for getting ideas out of your head. Tap the brain, speak, and your idea becomes a tidy Markdown note in your Obsidian vault. Once it's saved, the brain bursts into dust: your head is free again.

![The brain at rest, while recording, and bursting into dust once an idea is saved](screenshots/blue-and-white.png)

## Why

Ideas come at bad moments, and typing them out is slow enough to lose them. Voice memos are quick, but nobody listens to them again. Sparkdust keeps the speed of a voice memo and leaves you with a note you can find, link and act on.

## What it does

- **One tap to record.** Tap the brain or press the Action Button. Your words appear as you speak.
- **Tidy notes.** An AI adds a title, a summary, action items, a topic and links to related notes. Your original words stay in the app.
- **Free and private by default.** Speech is recognized on the iPhone, and the AI runs on your own Mac.
- **Nothing gets lost.** A draft is saved while you talk. If the Mac can't be reached, the idea waits on the phone.
- **Your notes stay yours.** They are plain Markdown files in your own vault. The app only adds files and never replaces one.
- **A brain you can play with.** Swipe to spin it: the faster the swipe, the faster it turns.

## How it works

```mermaid
flowchart LR
    A[Speak on the iPhone] --> B[Apple speech recognition]
    B --> C[AI on your Mac<br>Ollama and Gemma 4]
    C --> D[Markdown note<br>in Obsidian]
    D --> E[GitHub<br>optional, with GitSync]
```

This is what a note looks like, in `Sparkdust/Garden/2026-12-28 Balcony garden plan for spring.md`:

```markdown
---
date: 2026-12-28
topic: "Garden"
type: idea
---

# Balcony garden plan for spring

> I want to turn my balcony into a garden this spring, but I need to check weight limits.

I want to turn the balcony into a little garden this spring. The left side gets sun
until about two, so that's where the tomatoes should go...

## Action items

- [ ] Look for used pots
- [ ] Ask the landlord about weight limits
```

## Built with

| Part | Technology |
| --- | --- |
| App | Swift 6, SwiftUI, App Intents |
| The brain | Metal, drawn at up to 120 frames a second |
| Speech | Apple's SpeechAnalyzer, on the iPhone |
| AI | Gemma 4 12B in [Ollama](https://ollama.com), or Claude with your own API key |
| Connection | [Tailscale](https://tailscale.com), a private link between your own devices |

## Privacy

- With the AI on your own Mac, your ideas aren't sent to an AI company.
- The AI sees your words and the names of your folders and notes, never what's inside your other notes.
- [`mac/gatekeeper.py`](mac/gatekeeper.py) lets the phone do one thing on the Mac: ask the AI to tidy a note.
- What the AI writes is checked before it is saved, so it can't choose a folder outside Sparkdust or add links to notes that don't exist.

## Project layout

| Folder | What's in it |
| --- | --- |
| `App/` | The iPhone app: screens, recording and the brain |
| `IdeaCore/` | Ideas, notes, the vault and the AI connections, with 52 tests |
| `mac/` | The gatekeeper that runs on the Mac |

## Try it

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen), an iPhone with iOS 26 or later, and an Obsidian vault on the iPhone.

**The app**

1. Create `Config/Local.xcconfig` with `DEVELOPMENT_TEAM = YOURTEAMID`.
2. Run `xcodegen`, open `IdeaCapture.xcodeproj` and run it on your iPhone.
3. In Sparkdust's Settings, choose your vault folder.

**The AI on your Mac** (optional: without it, notes are saved as spoken)

1. Install Ollama and run `ollama pull gemma4:12b`.
2. Install Tailscale on the Mac and the iPhone, with the same account.
3. Run `python3 mac/gatekeeper.py`, then `tailscale serve --bg --http=80 11435`.
4. In Sparkdust's Settings, enter the Mac's Tailscale address, which ends in `.ts.net`.

Run the tests with `swift test` in `IdeaCore/`.

## What's next

- [ ] Words that correct themselves while you speak
- [ ] Chat with your ideas
- [ ] Turn screenshots into notes, including why you took them
- [ ] An MCP server, so other AI tools can search your ideas
- [ ] A comparison of local and cloud AI models

## About

A personal project, still in progress. The ideas and design decisions are mine; the code was written with [Claude Code](https://claude.com/claude-code).
