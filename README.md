<p align="center"><img src="Resources/AppIcon.png" width="96" alt="Cue"></p>

<h1 align="center">Cue for Mac</h1>

<p align="center">A teleprompter in your MacBook's notch that follows your voice. Everything runs on your Mac.</p>

Paste your script and press **⌃⌥P**. The notch grows into a black panel right under the camera, and shrinks back into it when you stop. Macs without a notch, and external displays, get a notch-sized one at the top centre. As you talk, Cue listens, lights up the next words you need to say, and rolls finished lines up. Screenshots, recordings and screen sharing leave it out; you still see it.

- **Local first.** Speech recognition runs on your Mac with Apple's on-device models. Nothing you say leaves it unless you choose a cloud judge.
- **Follows your voice.** Filler words, small slips and skipped sentences don't throw it off. Numbers work as you'd say them: "2026" matches "twenty twenty six".
- **Checklist mode.** No script? List your talking points. Each ticks off once you've covered it. Key words decide on their own; Apple Intelligence also understands when you say it in your own words.
- **Hidden from recordings.** The prompter stays out of screen capture and screen sharing. Press **⌃⌥H** to show it in a recording.
- **Never in the way.** It never takes focus from the app you're presenting. Drag it anywhere, switch on click-through, or use global shortcuts.
- **Pace and time left**, from how fast you're actually speaking.
- **Import** `.txt`, `.md`, `.docx` and `.rtf` scripts, or drop a file on the editor.

## Requirements

- macOS 26 (Tahoe) or later on Apple silicon.
- A microphone.
- For paraphrase judging on the Mac: Apple Intelligence turned on. Without it, key words still tick points off, or point Cue at a local model server.

## Install

Download the **Cue-dmg** artifact from the latest CI run on the Actions page (or `Cue-<version>.dmg` from Releases once a version is tagged), open it and drag Cue to Applications.

The build isn't notarized yet. On first launch macOS will refuse to open it: go to **System Settings → Privacy & Security** and click **Open Anyway**.

macOS asks for the microphone the first time you press Start (and for Speech Recognition only if you pick classic Dictation).

## Using it

1. Paste your script into the **Script** tab, or click **Import…**. On first launch there is a short sample script that explains Cue as you read it.
2. Press **Start** or **⌃⌥P** from anywhere.
3. Read. The next few words are bright white, words you've read go dim, and the faded line at the bottom shows more is coming. At the last word the notch shows Done and tucks itself away.

Put stage directions in `[square brackets]`, for example `[show the demo]`. Cue shows them in italics and doesn't wait for you to say them.

### Shortcuts

| Keys | Does |
|---|---|
| ⌃⌥P | Start · pause · resume |
| ⌃⌥R | Restart from the top |
| ⌃⌥← / ⌃⌥→ | Previous / next sentence (checklist: bring back / tick off a point) |
| ⌃⌥. | Stop and hide |
| ⌃⌥H | Hide from recordings on · off |
| ⌃⌥T | Click-through on · off |

You can change them in **Settings → Shortcuts**. Over the prompter: drag to move it, scroll to nudge your place, right-click for more.

## Speech, on your Mac

Two recognisers, both on-device:

- **Apple on-device speech** (default): SpeechAnalyzer in macOS 26. It uses Apple's long-form model where the Mac can run it, and otherwise Apple's Dictation model, which also takes names from your script as hints. macOS downloads the model the first time, and it only needs microphone permission.
- **Apple Dictation, classic**: the older SFSpeechRecognizer, forced to run on the Mac. It also asks for Speech Recognition permission. If on-device speech can't start, Cue falls back to this for that session.

Cue never sends audio to Apple's servers unless you turn on **Settings → Speech → Allow Apple's servers**.

## Checklist judge

Key words always work offline. For paraphrases, pick a judge in **Settings → Checklist**:

- **Apple Intelligence** (default): runs on the Mac.
- **Local model server**: any OpenAI-compatible server such as Ollama (`http://localhost:11434/v1`), LM Studio (`http://localhost:1234/v1`) or llama.cpp.
- **Cloud API**: any OpenAI-compatible API, such as OpenRouter. What you say about each point is sent there. The key is kept in your keychain.

**Test the judge** checks your choice with a sample paraphrase.

## Hiding from recordings

Cue sets its prompter window's sharing type to none, which macOS honours for screenshots, QuickTime, and recording and screen-sharing apps that respect window privacy. The pill shows **Hidden** (a hollow ring) or **In recordings** (a lit dot). A camera pointed at the screen, or a capture card, still sees it. Record a few seconds and check before an important take.

## Build from source

```sh
swift test                         # core tests (also run on Linux and Windows)
./Scripts/build-app.sh --install   # build Cue.app and copy it to /Applications
./Scripts/make-dmg.sh              # build/Cue-<version>.dmg
```

This needs Xcode 26 or later. `CueCore` (script following, checklist matching, pace, import, the judge loop and settings) is plain Swift; the app target uses AppKit, SwiftUI, Speech and FoundationModels.

An ad-hoc signed build gets new privacy permissions after each rebuild. Set `SIGN_IDENTITY` to a stable certificate to keep them.

Settings live in `~/Library/Application Support/Cue/settings.json`, and the log is in `~/Library/Logs/Cue/cue.log`.
