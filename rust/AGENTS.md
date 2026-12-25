# AGENTS.md — Ghost

> Verbindliche Arbeitsanweisung für Menschen und Agenten, nach der Vorlage
> aller Weppelmann-Projekte (mcp-quiver, Tonfeder).

## 1. Worum es geht

Der Computer auf Zuruf: Ghost sieht den Bildschirm, fragt ein Modell, was zu
tun ist, und bedient Maus und Tastatur. Ein eigenes Programm (eigene
Bündel-ID `de.weppelmann.ghost`), das Aussehen ist das von Tonfeder.

## 2. Nicht verhandelbar

1. **Datenorientiert.** `modell::Modell` ist die einzige Wahrheit, die Ansicht
   ist `zeichnen(modell) → Aktionen`. Kein Zustand in der Darstellung.
2. **Zustände als Summentypen** (`Zustand`, `llm::Aktion`, `Bereich`).
3. **Keine Logik in der Darstellung.** Rechnen in reinen Funktionen mit
   Unit-Tests (`bewegung`, `bildschirm::Bild::punkt`, `gesperrt`), Ausführen in
   `logik`.
4. **Keine Farben, Größen oder Abstände im Code** — nur Tokens aus `tokens/`.
5. **Drei Themes:** hell, dunkel, mono.
6. **Hand-Cursor auf allem Klickbaren** (`bausteine::klickbar`).
7. **Plattformneutral in der Oberfläche.** `cfg(target_os)` nur in
   `system/`. Unterschiede kommen als Daten.
8. **Robust:** kein `unwrap`/`expect` außerhalb von Tests; ein Ergebnis trägt
   die Nummer seines Laufs und wird verworfen, wenn es veraltet ist.
9. **Tests sind Teil der Lieferung.**
10. **Sicherheit zuerst:** `schreiben` aus per Default, Sperrliste prüfen,
    Stopp vor jeder Aktion, Bühne vor dem Bildschirmfoto ausblenden. Der
   Vorlauf handelt nie. Der Schlüssel steht nur im Schlüsselbund.

## 3. Struktur

```
crates/ghost        Modell, Logik, Lauf (Arbeitsfaden), Ansicht
                    (Einrichtung), Bühne (overlay), Bewegung,
                    System (macOS, Windows, Linux)
crates/stimme       Mikrofon, Phonon-2.5, Modell-Download, Sprechtaste (aus Tonfeder)
crates/oberflaeche  Themes aus Tokens, Schrift, Icons, Bausteine
tokens/             Design-Tokens
```

## 4. Befehle

```bash
# nur Mac:
export PATH="$HOME/.rustup/toolchains/1.100.0-aarch64-apple-darwin/bin:$PATH"
cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace
Scripts/bundle-macos.sh    # Mac: → build/Ghost.app
Scripts/pakete.sh          # Windows und Linux, im Container: → build/pakete
```
