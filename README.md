# Sparkdust

**Spark it. Spill it. Let it go.**

An iPhone app for getting ideas out of your head. Tap the brain, speak, and your idea becomes a tidy Markdown note in your Obsidian vault. Once it's saved, the brain bursts into dust: your head is free again.

![The brain at rest, while recording, and bursting into dust once an idea is saved](screenshots/blue-and-white.png)

## Why

Ideas come at bad moments, and typing them out is slow enough to lose them. Voice memos are quick, but nobody listens to them again. Sparkdust keeps the speed of a voice memo and leaves you with a note you can find, link and act on.

## What it does

- **One tap to record.** Tap the brain or press the Action Button. Your words appear as you speak, and correct themselves smoothly when the phone understands better.
- **Tidy notes.** An AI removes the ums and false starts, repairs obvious mishearings, and adds a title, a summary, action items, a topic and links to related notes. Your original words stay in the app.
- **Screenshots with a reason.** Share a screenshot to Sparkdust and say why it matters. The note keeps the picture, your reason and what the AI saw in it.
- **Ideas by topic.** The ideas page gathers them by topic. Pull down to search: ideas about your word come first, and those that only mention it come after.
- **Ask your ideas.** Ask out loud or type, and the answer writes itself on the screen. It comes from your own notes and names the ones it used. Attach up to four screenshots with the plus button to ask about those too.
- **Free and private by default.** Live words come from the iPhone. Whisper and the AI run on your own Mac.
- **Nothing gets lost.** A draft is saved while you talk. If the Mac can't be reached, the idea waits on the phone.
- **Your notes stay yours.** They are plain Markdown files in your own vault. The app only adds files and never replaces one.
- **A brain you can play with.** Swipe to spin it: the faster the swipe, the faster it turns.

## How it works

```mermaid
flowchart LR
    A[Speak on the iPhone] --> B[Apple speech recognition]
    A --> W[Whisper on your Mac]
    B -. if Whisper is missing .-> C[AI on your Mac<br>Ollama and Gemma 4]
    W --> C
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
| Speech | Apple's SpeechAnalyzer for live words on the iPhone, then [Whisper](https://github.com/ggml-org/whisper.cpp) large-v3-turbo on the Mac, which understands accents better. Where the two differ, the AI only judges which one makes sense, so a word that Whisper missed can still get in |
| AI | Gemma 4 12B in [Ollama](https://ollama.com), or Claude with your own API key |
| Connection | [Tailscale](https://tailscale.com), a private link between your own devices |

## Privacy

- With the AI on your own Mac, your ideas aren't sent to an AI company.
- With a Mac connected, the recording stays on the iPhone until your Mac has written it up, and is then deleted. The Mac never saves it.
- To tidy an idea, the AI sees your words, the screenshot if there is one, and the names of your folders and notes, never what's inside your other notes.
- A question asked out loud is written up like an idea, and its recording is deleted right after.
- Asking your ideas sends the notes in the Sparkdust folder, and any screenshots you attach, to your own Mac, and never to Claude. Attached screenshots aren't saved.
- [`mac/gatekeeper.py`](mac/gatekeeper.py) lets the phone do two things on the Mac: ask the chosen AI something, and have a recording written up.
- What the AI writes is checked before it is saved, so it can't choose a folder outside Sparkdust or add links to notes that don't exist.

## Project layout

| Folder | What's in it |
| --- | --- |
| `App/` | The iPhone app: screens, recording and the brain |
| `IdeaCore/` | Ideas, notes, the vault and the AI connections, with 110 tests, and a comparison that scores AI models on 40 made-up ideas and 26 questions |
| `mac/` | The gatekeeper, the MCP server and the weekly renewal that run on the Mac |

## Try it

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen), an iPhone with iOS 26 or later, and an Obsidian vault on the iPhone.

**The app**

1. Create `Config/Local.xcconfig` with `DEVELOPMENT_TEAM = YOURTEAMID`.
2. Run `xcodegen`, open `IdeaCapture.xcodeproj` and run it on your iPhone.
3. In Sparkdust's Settings, choose your vault folder.

**The AI on your Mac** (optional: without it, notes are saved as spoken)

1. Install Ollama and run `ollama pull gemma4:12b`.
2. Run `brew install whisper-cpp` and put [`ggml-large-v3-turbo.bin`](https://huggingface.co/ggerganov/whisper.cpp) (1.6 GB) in `~/Library/Application Support/Sparkdust/models/`. Without it, the iPhone's own words are used.
3. Install Tailscale on the Mac and the iPhone, with the same account.
4. Run `python3 mac/gatekeeper.py`, then `tailscale serve --bg --http=80 11435`.
5. In Sparkdust's Settings, enter the Mac's Tailscale address, which ends in `.ts.net`.

**Without a paid developer account** (optional)

With a free Apple account, an installed app stops opening after 7 days. Your Mac can renew it by itself, every few days at night:

1. Build into the project's folder: `xcodebuild -project IdeaCapture.xcodeproj -scheme IdeaCapture -destination generic/platform=iOS -derivedDataPath build-device -allowProvisioningUpdates`, and install that app on your iPhone.
2. Run `python3 mac/renewal.py approve <device id>`. `xcrun devicectl list devices` shows the id.

It only renews the version you approved, waits while an idea is being recorded, and leaves your ideas in place. The Mac has to be on, and the iPhone connected by cable or on the same Wi-Fi. `python3 mac/renewal.py off` stops it.

**Screenshots with Back Tap** (optional)

1. In Shortcuts, make a shortcut with Take Screenshot, followed by Sparkdust's Capture Screenshot.
2. In the Settings app, open Accessibility, Touch, Back Tap, and choose that shortcut.

**Your ideas in other AI apps** (optional)

[`mac/ideas_mcp.py`](mac/ideas_mcp.py) is an MCP server that lets an AI app on your Mac search and read the Sparkdust folder. It can't change anything. Add it to the app with the command `python3` and two arguments: the path to `ideas_mcp.py` and the path to your vault's Sparkdust folder. If that app uses an AI in the cloud, the ideas it reads are sent there.

**Tests**

- `swift test` in `IdeaCore/`. With `SPARKDUST_LIVE=1`, it also checks the real AI on your Mac. With `SPARKDUST_LIVE=long`, half an hour of talking too.
- `python3 mac/test_gatekeeper.py` and `python3 mac/test_ideas_mcp.py` for the Mac side.
- `swift run -c release compare` in `IdeaCore/` scores the AI on your Mac. With `--chat` it scores the answers to questions.

## What's next

- [x] Words that correct themselves while you speak
- [x] Chat with your ideas
- [x] Turn screenshots into notes, including why you took them
- [x] An MCP server, so other AI tools can search your ideas
- [ ] A comparison of local and cloud AI models (the local half is done)

## About

A personal project, still in progress. The ideas and design decisions are mine; the code was written with [Claude Code](https://claude.com/claude-code).
