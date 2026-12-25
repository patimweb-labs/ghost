# AGENTS.md — Ghost

> Verbindliche Arbeitsanweisung für Menschen und Agenten, nach der Vorlage
> aller Weppelmann-Projekte (mcp-quiver, Tonfeder).

## 1. Worum es geht

Der Mac auf Zuruf: Ghost hört auf sein Weckwort, sieht das aktive Fenster,
fragt ein Modell, was zu tun ist, und bedient Maus und Tastatur. Reine
macOS-App in Swift (Bündel-ID `de.weppelmann.ghost`).

Daneben steht in `rust/` die eine App für Windows, Linux und macOS. Sie hat
eigene Regeln in `rust/AGENTS.md`; alles Folgende gilt für die Swift-Fassung.

## 2. Nicht verhandelbar

1. **Datenorientiert.** `Ablauf` ist die einzige Wahrheit über das Gespräch:
   Zustand + Ereignis → Zustand + Wirkungen. Kein Zustand in der Darstellung.
2. **Zustände als Summentypen** (`Zustand`, `Ereignis`, `Wirkung`, `Aktion`).
3. **Keine Logik in der Darstellung.** Rechnen in reinen Funktionen in
   `GhostKern` mit Unit-Tests, Ausführen in `GhostSystem`.
4. **Keine Farben, Größen oder Abstände im Code** — nur Tokens aus `tokens/`.
5. **Drei Themes:** hell, dunkel, mono.
6. **Hand-Cursor auf allem Klickbaren.**
7. **`GhostKern` kennt kein AppKit.** Was macOS braucht, steht in `GhostSystem`.
8. **Robust:** kein erzwungenes Auspacken außerhalb von Tests; ein Ergebnis
   trägt die Nummer seines Laufs und wird verworfen, wenn es veraltet ist.
9. **Tests sind Teil der Lieferung.**
10. **Sicherheit zuerst:** `bedienen` aus per Default, Sperrliste prüfen,
    Stopp vor jeder Aktion, Rückfrage vor allem, was sich nicht zurückholen
    lässt. Die Bühne gehört nicht ins Bild fürs Modell. Schlüssel nur im
    Schlüsselbund oder live aus der Anmeldung von pi oder `ant`, nie in Dateien
    oder Ausgaben. Bei gesperrtem Mac passiert nichts.

## 3. Struktur

```
Sources/GhostKern    Ablauf, Agent, Aktionen, Blickfeld, Weckwort, Sicherheit (rein)
Sources/GhostSystem  Mikrofon, Spracherkennung, cua-driver, Rechte, Schlüssel, Konten
Sources/Ghost        Menüleiste, Bühne, Leiste, Einrichtung
Tests/               Tests für GhostKern und GhostSystem
tokens/              Design-Tokens
programme/           Bedienhinweise je Programm, selbst geschrieben, kurz, ohne Sendekürzel
Scripts/             Bauen, cua-driver holen, Signatur
rust/                 App für Windows, Linux und macOS
```

## 4. Befehle

```bash
swift build && swift test
Scripts/bauen.sh 0.3.0    # → build/Ghost.app
Scripts/dmg.sh 0.3.0      # → build/Ghost-0.3.0-macOS-arm64.dmg
```

Release: `RELEASE_NOTES.md` anpassen, Tag `vX.Y.Z` pushen. Den Rest macht
`.github/workflows/macos-dmg.yml`.
