# Set up Sparkdust

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen), an iPhone with iOS 26 or later, and an Obsidian vault on the Mac or the iPhone.

## The app

1. Create `Config/Local.xcconfig` with `DEVELOPMENT_TEAM = YOURTEAMID`.
2. Run `xcodegen`, open `IdeaCapture.xcodeproj` and run it on your iPhone.
3. Is your vault on the iPhone? Choose its folder in Sparkdust's Settings: swipe next to the brain to open your ideas, and tap the gear. For a vault on your Mac, see the next section.

## The AI on your Mac (optional: without it, notes are saved as spoken)

1. Install Ollama and run `ollama pull gemma4:12b`.
2. Run `brew install whisper-cpp` and put [`ggml-large-v3-turbo.bin`](https://huggingface.co/ggerganov/whisper.cpp) (1.6 GB) in `~/Library/Application Support/Sparkdust/models/`. Without it, the iPhone's own words are used.
3. Install Tailscale on the Mac and the iPhone, with the same account.
4. Run `python3 mac/gatekeeper.py`, then `tailscale serve --bg --http=80 11435`.
5. In Sparkdust's Settings, enter the Mac's Tailscale address, which ends in `.ts.net`.

To save notes straight into a vault on your Mac, put the path of that vault into a file, for example with `echo "$HOME/My Vault" > ~/Library/Application\ Support/Sparkdust/vault`. Sparkdust finds it by itself, so there is nothing to sync. The gatekeeper only adds files to the vault's Sparkdust folder.

## Without a paid developer account (optional)

With a free Apple account, an installed app stops opening after 7 days. Your Mac can renew it by itself, every few days at night:

1. Build into the project's folder: `xcodebuild -project IdeaCapture.xcodeproj -scheme IdeaCapture -destination generic/platform=iOS -derivedDataPath build-device -allowProvisioningUpdates`, and install that app on your iPhone.
2. Run `python3 mac/renewal.py approve <device id>`. `xcrun devicectl list devices` shows the id.

It only renews the version you approved, waits while an idea is being recorded, and leaves your ideas in place. The Mac has to be on, and the iPhone connected by cable or on the same Wi-Fi. `python3 mac/renewal.py off` stops it.

## Screenshots with Back Tap (optional)

1. In Shortcuts, make a shortcut with Take Screenshot, followed by Sparkdust's Capture Screenshot.
2. In the Settings app, open Accessibility, Touch, Back Tap, and choose that shortcut.

## Your ideas in other AI apps (optional)

[`mac/ideas_mcp.py`](../mac/ideas_mcp.py) is an MCP server that lets an AI app on your Mac search and read the Sparkdust folder. It can't change anything. Add it to the app with the command `python3` and two arguments: the path to `ideas_mcp.py` and the path to your vault's Sparkdust folder. If that app uses an AI in the cloud, the ideas it reads are sent there.

## Tests

- `swift test` in `IdeaCore/`. With `SPARKDUST_LIVE=1`, it also checks the real AI on your Mac. With `SPARKDUST_LIVE=long`, half an hour of talking too.
- `python3 mac/test_gatekeeper.py` and `python3 mac/test_ideas_mcp.py` for the Mac side.
- `swift run -c release compare` in `IdeaCore/` scores the AI on your Mac. With `--chat` it scores the answers to questions.

## Project layout

| Folder | What's in it |
| --- | --- |
| `App/` | The iPhone app: screens, recording and the brain |
| `IdeaCore/` | Ideas, notes, the vault and the AI connections, with 119 tests, and a comparison that scores AI models on 40 made-up ideas and 26 questions |
| `mac/` | The gatekeeper, the MCP server and the weekly renewal that run on the Mac |
