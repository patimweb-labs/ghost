<p align="center">
  <img src="assets/icon-dunkel-innen.png" width="128" alt="Ghost">
</p>

<h1 align="center">Ghost</h1>

<p align="center">
  <b>Sag es, Ghost macht's.</b><br>
  Der Mac auf Zuruf: sehen, klicken, tippen, scrollen. Nur mit der Stimme.
</p>

Reine macOS-App in Swift, ab macOS 26. Die frühere Rust-Fassung liegt in `archiv/rust`.

## So benutzt man es

Ghost wohnt in der Menüleiste und wartet auf das Weckwort.

| Sagen | Wirkung |
|---|---|
| „Hey Ghost, öffne den Rechner“ | Auftrag in einem Satz |
| „Hey Ghost“ … „scroll runter“ | erst rufen, dann sprechen |
| „Stopp“ | hält sofort an |
| „Ja“ / „Nein“ | antwortet auf eine Rückfrage, Schweigen heißt nein |
| „Hey Ghost, Diktat“ … „Diktat Ende“ | schreibt mit, wo die Schreibmarke steht |
| „Hey Ghost, geh schlafen“ / „wach auf“ | hört weg und wieder hin |

Ohne Weckwort: rechte Befehlstaste kurz antippen. Anhalten geht auch mit zweimal Esc.

## Wie es arbeitet

1. **Hören:** Apples Spracherkennung auf dem Gerät, dazu eine eigene Erkennung von Sprechpausen und Weckwort.
2. **Sehen:** Elementliste und Bild des aktiven Fensters, getrennt nach „im Bild“ und „weiter oben/unten“.
3. **Denken:** ein Modell mit Werkzeugaufrufen, voreingestellt DeepSeek über die Anmeldung von pi. Andere Anbieter und lokale Adressen gehen auch.
4. **Handeln:** über [cua-driver](https://github.com/trycua/cua) (MIT). Der Zeiger fährt sichtbar hin, danach wird am neuen Stand geprüft.

## Sicherheit

- **Maus und Tastatur sind ab Werk aus.**
- **Rückfrage** vor Löschen, Kaufen und Bezahlen, vor dem Absenden in Nachrichtenprogrammen und vor Befehlen im Terminal. In Webseiten hängt sie beim Absenden davon ab, dass das Modell den Schritt als heikel meldet.
- **Gesperrte Programme** sieht und bedient Ghost nicht.
- **Was den Mac verlässt:** Auftrag, Elementliste und Bild des aktiven Fensters gehen an das eingestellte Modell. Das Mikrofon bleibt lokal.
- **Schlüssel** liegen im Schlüsselbund oder werden aus der Anmeldung von pi gelesen.

## Bauen

```bash
swift test
Scripts/bauen.sh    # holt cua-driver, baut build/Ghost.app
```

Einmalig `Scripts/make-signing-identity.sh` ausführen, sonst vergisst macOS die Freigaben bei jedem Build.

Zum Entwickeln (`swift build`, dann `.build/out/Products/Debug/Ghost …`):

| Option | Zweck |
|---|---|
| `--auftrag "…"` | führt einen Auftrag aus und zeigt die Schritte |
| `--mikrofon` | schreibt Pegel und Verstandenes mit |
| `--stimme a.wav 2 b.wav` | spielt Aufnahmen statt des Mikrofons ein, Zahlen sind Pausen |
| `--einrichtung` | zeigt nur das Einrichtungsfenster |

`GHOST_PROTOKOLL=1` zeigt dazu jeden Werkzeugaufruf. Alles außer `--auftrag` gibt es nur im Debug-Build.
