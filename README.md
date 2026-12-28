<div align="center">

<img src="screenshots/icon.png" width="112" alt="">

# Sparkdust

**Spark it. Spill it. Let it go.**

Tap the brain and speak. Your idea becomes a tidy note, and the brain bursts into dust: your head is free again.

<img src="screenshots/spark-to-note.gif" width="300" alt="Words appear while someone speaks, the brain bursts into dust, and the finished note opens">

Swift 6 · SwiftUI · Metal · Whisper · Gemma 4 on your own Mac

</div>

## Ideas come at bad moments

Typing them out is slow enough to lose them. Voice memos are quick, but nobody listens to them again. Sparkdust is as fast as a voice memo and leaves you with a note you can find, link and act on.

![Ideas gathered by topic, a search for pork, a question about two pictures, and a finished note](screenshots/screens.png)

## What makes it nice

**One tap, then talk.** Tap the brain or press the Action Button. Your words appear as you speak and quietly correct themselves.

**It writes the note you meant.** The ums and false starts are gone. You get a title, a summary, action items, a topic and links to related notes.

**Your ideas, by topic.** Pull down to search. Ideas about your word come first, and those that only mention it come after.

**Ask your ideas.** "What did I want to do in the garden?" Out loud or typed, answered from your own notes, with the ones it used underneath.

**Show it something.** Take photos or pick up to four pictures and ask about them together with your notes.

**The AI lives at home.** Speech and AI run on your own Mac. No subscription, and no AI company reading along.

**Your notes stay yours.** Plain Markdown files, saved straight into the Obsidian vault on your Mac. Nothing to sync, and no file is ever replaced.

## How it works

```mermaid
flowchart LR
    A[Speak on the iPhone] --> B[Apple speech recognition]
    A --> W[Whisper on your Mac]
    B -. if Whisper is missing .-> C[AI on your Mac<br>Ollama and Gemma 4]
    W --> C
    C --> D[Markdown note<br>in Obsidian]
```

<details>
<summary><b>See a finished note</b></summary>

`Sparkdust/Garden/2026-12-28 Balcony garden plan for spring.md`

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

</details>

## Under the hood

- **A brain made of light.** Drawn with Metal at up to 120 frames a second. Swipe to spin it: the faster the swipe, the faster it turns.
- **Two pairs of ears.** Apple's SpeechAnalyzer shows live words, then [Whisper](https://github.com/ggml-org/whisper.cpp) listens again, because it understands accents better. Where they differ, the AI picks the one that makes sense.
- **Nothing gets lost.** A draft is saved while you talk. If the Mac can't be reached, the idea waits on the phone.
- **AI that gets checked.** What it writes can't leave the Sparkdust folder or link to notes that don't exist. The model earned its place on 40 made-up ideas and 26 questions.
- **Reachable anywhere.** [Tailscale](https://tailscale.com) links the phone and the Mac privately, and a [small gatekeeper](mac/gatekeeper.py) lets the phone do just three things: get an answer, get a write-up, and add a note to the Sparkdust folder.
- **117 automated tests** for the app's core, and more for the Mac side.

## Private by design

- With the AI on your own Mac, your ideas aren't sent to an AI company. Claude can be used instead, with your own API key.
- Recordings are deleted once they are written up, and the Mac never saves them.
- Photos and pictures you ask about go only to your own Mac, and nothing keeps them. The app only sees the pictures you pick.
- To tidy an idea, the AI sees your words, the screenshot if there is one, and the names of your folders and notes, never what's inside your other notes. Asking your ideas sends the notes in the Sparkdust folder to your own Mac.

## Try it

You need a Mac with Xcode, an iPhone with iOS 26 or later, and an Obsidian vault. [The setup guide](docs/setup.md) takes you through it.

## About

The ideas and design decisions are mine; the code was written with [Claude Code](https://claude.com/claude-code).
