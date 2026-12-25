<p align="center">
  <img src="assets/icon-dunkel-innen.png" width="128" alt="Ghost">
</p>

<h1 align="center">Ghost</h1>

<p align="center">
  <b>Sag es, Ghost macht's.</b><br>
  Der Computer auf Zuruf: sehen, klicken, tippen — auf deinem Mac, mit deinem Modell.
</p>

## So benutzt man es

Ghost wohnt in der Menüleiste. **Rechte Wahltaste halten, sprechen, loslassen.**
Wer lieber tippt, nimmt im Menü „Auftrag schreiben …“. Das Fenster braucht es
nur zum Einrichten: Rechte, Modelle, Stimme, Sicherheit.

Anhalten: Maus bewegen, zweimal Esc, „Stopp“ oder einfach neu sprechen.

## Wie es arbeitet

1. **Zuhören** – Phonon-2.5 auf der Neural Engine, lokal (aus Tonfeder; ein dort
   schon geladenes Modell wird mitbenutzt).
2. **Planen** – Bildschirmfoto und die Namen der Bedienelemente gehen an das
   planende Modell (DeepSeek, oder jedes OpenAI-kompatible mit Bildern). Es
   antwortet mit bis zu fünf Schritten auf einmal.
3. **Treffen** – zuerst die exakte Lage aus den Bedienungshilfen von macOS.
   Kennt macOS die Stelle nicht, sieht dasselbe Modell einen scharfen Ausschnitt
   und zielt noch einmal. Ein zweites Modell braucht es nicht.
4. **Handeln** – der Zeiger fährt sichtbar hin, dann erst wird geklickt.

In Sprechpausen plant Ghost schon mit und fährt den Zeiger hin. Geklickt wird
erst nach dem Loslassen; passt der Satz noch, gilt der fertige Plan.

## Sicherheit

- **Maus und Tastatur sind ab Werk aus** (Menü: „Maus und Tastatur erlauben“).
- **Gesperrte Apps:** Liegt eine vorn, gibt es kein Foto und keine Eingabe.
- **Bedenkzeit:** drei Sekunden vor Löschen und Kaufen.
- **Der Schlüssel** liegt im Schlüsselbund; an lokale Adressen geht er nie.
- Mit einem Cloud-Planer verlässt das Foto des Hauptbildschirms den Mac, auch
  in Sprechpausen. Das Zuhören bleibt lokal.

## Bauen

```bash
# Homebrews cargo ist zu alt — rustup-Toolchain vorn dran
export PATH="$HOME/.rustup/toolchains/1.100.0-aarch64-apple-darwin/bin:$PATH"
cargo test --workspace
Scripts/bundle-macos.sh   # → build/Ghost.app
```

Braucht Xcode oder die Command Line Tools (Swift-Brücke zu PhononCoreML).
Einmalig `Scripts/make-signing-identity.sh` ausführen, sonst vergisst macOS die
Freigaben bei jedem Build.

Zum Ausprobieren: `Ghost --vorfuehrung` zeigt nur die Bühne, `--auftrag "…"`
führt gleich einen Auftrag aus. Wie genau das eingestellte Modell trifft, misst
`Ghost --treffertest crates/ghost/testbilder/schirm.png crates/ghost/testbilder/ziele.txt`.

## Aufbau

```
crates/ghost          Modell, Logik, Lauf, Einrichtung, Bühne, System (macOS)
crates/stimme         Mikrofon, Spracherkennung, Modell-Download, Sprechtaste
crates/oberflaeche    Themes aus Tokens, Inter Tight, Lucide-Icons, Zeiger, Bausteine
Vendor/               PhononCoreML
tokens/               Design-Tokens (aus der Tonfeder-Fassung übernommen)
docs/adr/             Entscheidungen
```

## Noch nicht drin

Mehrere Bildschirme (Ghost bedient den Hauptbildschirm), gesprochene Antworten,
Skript-Aufzeichnung.
