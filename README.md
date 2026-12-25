<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/marke/logo-dark.svg">
    <img alt="Ghost" src="docs/marke/logo-light.svg" width="420">
  </picture>
</p>

<p align="center">
  <b>Say it, and your Mac does it.</b><br>
  Wake word, seeing, clicking, typing, scrolling. No mouse, no keyboard.
</p>

<p align="center">
  <a href="https://github.com/patimweb-labs/ghost/releases/latest"><b>Download</b></a> ·
  macOS 26 · Apple Silicon ·
  <a href="README.de.md">Deutsch</a>
</p>

<p align="center">
  <img src="docs/bilder/rechner.png" alt="Ghost clicks 23 × 7 in Calculator, one key at a time" width="860">
</p>

> **Windows and Linux:** a preview of the cross-platform app is under
> [Releases](https://github.com/patimweb-labs/ghost/releases). It uses a talk key
> instead of the wake word. Details: [rust/README.md](rust/README.md) (German).

**Contents** ·
[Why Ghost](#why-ghost) ·
[What you say](#what-you-say) ·
[Screenshots](#screenshots) ·
[How it works](#how-it-works) ·
[Models and accounts](#models-and-accounts) ·
[Safety](#safety) ·
[Installation](#installation) ·
[Development](#development)

## Why Ghost

Voice assistants answer questions. Ghost **operates the programs you already
use**: it looks at the window in front, decides what to do, moves a visible
pointer there and clicks. Then it looks again to see whether that worked.

It needs no integration and no plugin. If a program is on your screen, Ghost can
try to use it.

The speech interface is **German only** for now, and so is the app.

## What you say

| Say | What happens |
| --- | --- |
| „Hey Ghost, öffne den Rechner“ | a task in one sentence |
| „Hey Ghost“ … „scroll runter“ | call first, then speak |
| „Stopp“ | stops immediately |
| „Ja“ / „Nein“ | answers a question; silence means no |
| „Hey Ghost, Diktat“ … „Diktat Ende“ | types what you say at the cursor |
| „Hey Ghost, zeig mir, wie ich …“ | draws circles, arrows and notes on the screen without clicking |
| „Hey Ghost, mal mir eine Katze“ | paints with the pointer in the open drawing app |
| „Hey Ghost, geh schlafen“ / „wach auf“ | stops listening and starts again |

Without the wake word, tap the right ⌘ key. Pressing Esc twice also stops.

## Screenshots

| Choose a model and how to sign in | Decide where Ghost must ask |
| --- | --- |
| ![Model settings](docs/bilder/modell.png) | ![Safety settings](docs/bilder/sicherheit.png) |
| **Microphone, wake word, patience** | **Tell Ghost about yourself** |
| ![Listening settings](docs/bilder/hoeren.png) | ![General settings](docs/bilder/einstellungen.png) |

Light, dark and mono themes are built in.

## How it works

1. **Listen.** Apple's speech recognition runs on the device. Ghost adds its own
   pause detection and a wake word that you can rename and train.
2. **See.** Ghost reads the elements of the whole window, not only the visible
   part. It knows what is on screen and what comes after scrolling.
3. **Think.** A model of your choice picks the next step.
4. **Act.** [cua-driver](https://github.com/trycua/cua) clicks, types and
   scrolls. After every round Ghost checks the new state of the window.

## Models and accounts

The model must understand images and tool calls.

| Provider | Account | API key |
| --- | --- | --- |
| **OpenAI** | ChatGPT Plus or Pro, through OpenAI's [sign-in for open-source apps](https://developers.openai.com/siwc/token-sharing-open-source) | ✓ |
| **Claude** | Claude Console, through Anthropic's `ant` CLI | ✓ |
| **DeepSeek** | – | ✓, or the key from [pi](https://pi.dev) |
| **Mistral** | – | ✓, or the key from pi |
| **Your own** | – | any OpenAI-compatible address, local models included |

A Claude Pro or Max plan can't be used here, because Anthropic doesn't allow
claude.ai sign-in in third-party apps. DeepSeek documents API keys only.

## Safety

- **Mouse and keyboard are off** until you switch them on.
- **Ghost asks first** before it deletes, buys or pays, before it sends anything
  in a messaging app, and before commands in a terminal. On websites this depends
  on the model flagging the step, so add your browser to the list if you want to
  be asked every time.
- **Remote windows** such as Citrix are read with on-device text recognition. Ghost
  also asks there before saving or posting. It can't check whether text went into the
  right field in such windows.
- **Blocked programs** are neither read nor operated. Password managers are
  blocked from the start.
- **A locked Mac stays locked.** Ghost does nothing while the screen is locked.
- **What leaves your Mac:** your task (with *Vorarbeiten* on, also the unfinished
  sentence when you pause after the wake word), the element list and a picture of the
  active window go to the model you chose. Audio never leaves the device.
- **What stays on your Mac:** timings and step counts of the last 200 tasks, in
  `~/Library/Application Support/Ghost/messung.jsonl`. No task text, no names.
- **It makes room for you.** When you use the mouse or keyboard yourself, Ghost
  waits, then looks again before it goes on.
- **Keys and tokens** are kept in the macOS keychain. The key from pi is read
  when needed and never copied.

Ghost acts on a language model's decisions and can make mistakes. Watch it when
something matters.

## Installation

1. Download `Ghost-…-macOS-arm64.dmg` from
   **[Releases](https://github.com/patimweb-labs/ghost/releases/latest)** and
   drag Ghost to Applications.
2. The app is not notarized, so macOS blocks the first start. Open **System
   Settings › Privacy & Security** and choose **Open Anyway**.
3. Allow microphone, accessibility and screen recording. Ghost shows what is
   still missing under **Einstellungen › Freigaben**.
4. Pick a model under **Einstellungen › Modell**.

Releases without a fixed signing certificate lose these permissions with every
update. The release notes say whether that applies.

## Hints per program

Ghost knows how some programs like to be used, for example that a recipient in
Outlook has to be clicked. These notes are short Markdown files in `programme/`.
The model gets one the first time its program comes to the front during a task.

Add your own in `~/Library/Application Support/Ghost/programme/`. They replace
the built-in note for the same program:

```markdown
Für: com.example.app
- New entries are created with Command N.
```

## Development

```bash
swift test
Scripts/bauen.sh 0.3.0    # fetches cua-driver, builds build/Ghost.app
Scripts/dmg.sh 0.3.0      # build/Ghost-0.3.0-macOS-arm64.dmg
```

Run `Scripts/make-signing-identity.sh` once, otherwise macOS forgets the
permissions with every build. After `swift build`, the debug program in
`.build/out/Products/Debug/Ghost` accepts these options:

| Option | Purpose |
| --- | --- |
| `--auftrag "…"` | runs one task and prints the steps (also in release builds) |
| `--mikrofon` | prints level and recognized text |
| `--stimme a.wav 2 b.wav` | plays recordings instead of the microphone; numbers are pauses |
| `--einrichtung [modell]` | opens the settings only |

`GHOST_PROTOKOLL=1` also prints every tool call. Structure and rules are in
[AGENTS.md](AGENTS.md). The app for Windows, Linux and
macOS lives in [`rust/`](rust/README.md).

## License

Ghost is MIT-licensed. Thanks to the [cua](https://github.com/trycua/cua) project
for cua-driver. See [NOTICE](NOTICE) for third-party work.
