# Sparkdust

An iPhone app for getting ideas out of your head. Tap the brain, speak, and the idea becomes a tidy Markdown note in your Obsidian vault.

**Work in progress.** Built for personal use, with Claude Code.

![Sparkdust](screenshots/blue-and-white.png)

## How it works

1. Tap the brain, or press the Action Button, and talk. Apple's speech recognition writes down your words on the iPhone.
2. An AI adds a title, a summary, action items, a topic and links to related notes. It only sees the names of your folders and other notes, never what's in them.
3. The note is saved in your vault, in `Sparkdust/<topic>/`. When the AI can't be reached, the idea waits on the phone.

The AI runs on your own Mac with [Ollama](https://ollama.com) and Gemma 4 12B, free and private. Claude can be used instead with your own API key.

## What's inside

- `App/`: the SwiftUI app. The brain is drawn with Metal, at up to 120 frames a second.
- `IdeaCore/`: ideas, notes, the vault and the AI connections, with tests.
- `mac/gatekeeper.py`: runs on the Mac and only lets the app ask the AI to tidy a note.

## Build it

Needs Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and iOS 26 or later.

1. Put `DEVELOPMENT_TEAM = YOURTEAMID` in `Config/Local.xcconfig`.
2. Run `xcodegen`, open `IdeaCapture.xcodeproj` and run it on your iPhone.
3. In the app's Settings, choose your vault folder and connect your Mac.

Run the tests with `swift test` in `IdeaCore/`.
