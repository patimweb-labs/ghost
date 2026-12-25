# Ghost 0.3.0

Ghost can now draw, reads windows it could not read before, and starts sooner.

- **Acts while the model is still writing.** With DeepSeek, OpenAI, Mistral and your
  own models, the first step starts as soon as it is complete. With Claude, Ghost
  still waits for the whole answer.
- **Shows you how.** Say "zeig mir, wie ich …" and Ghost draws circles, arrows and
  notes on the screen without clicking.
- **Paints.** Say "mal mir eine Katze" with a drawing app open.
- **Reads remote windows.** On-device text recognition helps with Citrix and with
  programs that expose no readable elements. Ghost can't check there whether text
  went into the right field.
- **Several steps at once.** Ghost finds targets by their label, waits for text to
  appear, and reports whether a step worked, partly worked or had no effect.
- **Stricter safety.** Ghost asks before signing and, in remote windows, before saving
  or posting. It refuses certain commands that would wipe your data.
- **Your pace.** Choose how fast the pointer moves under *Arbeitstempo*.
- Uses cua-driver 0.82.1.

**Please note**

- macOS 26 on Apple Silicon only.
- The app is neither notarized nor signed with a fixed certificate. On first start, choose **Open Anyway** under System Settings › Privacy & Security. After this update you have to grant the permissions again.
- Claude and OpenAI have only been checked with automated tests, not yet with a live account. DeepSeek has been used in practice.
