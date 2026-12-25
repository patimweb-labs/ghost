<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/marke/logo-dark.svg">
    <img alt="Ghost" src="docs/marke/logo-light.svg" width="420">
  </picture>
</p>

<p align="center">
  <b>Sag es, und dein Mac macht es.</b><br>
  Weckwort, sehen, klicken, tippen, scrollen. Ohne Maus und Tastatur.
</p>

<p align="center">
  <a href="https://github.com/patimweb-labs/ghost/releases/latest"><b>Download</b></a> ·
  macOS 26 · Apple Silicon · <a href="rust/README.md">Windows und Linux (Vorschau)</a> ·
  <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/bilder/rechner.png" alt="Ghost klickt 23 × 7 im Rechner, Taste für Taste" width="860">
</p>

## Warum Ghost

Sprachassistenten beantworten Fragen. Ghost **bedient die Programme, die du
schon hast**: Er sieht sich das vordere Fenster an, entscheidet, was zu tun ist,
fährt mit einem sichtbaren Zeiger hin und klickt. Danach sieht er nach, ob es
gewirkt hat. Dafür braucht es keine Anbindung und keine Erweiterung.

## So benutzt man es

| Sagen | Wirkung |
| --- | --- |
| „Hey Ghost, öffne den Rechner“ | Auftrag in einem Satz |
| „Hey Ghost“ … „scroll runter“ | erst rufen, dann sprechen |
| „Stopp“ | hält sofort an |
| „Ja“ / „Nein“ | antwortet auf eine Rückfrage, Schweigen heißt nein |
| „Hey Ghost, Diktat“ … „Diktat Ende“ | schreibt mit, wo die Schreibmarke steht |
| „Hey Ghost, zeig mir, wie ich …“ | zeichnet Kreise, Pfeile und Notizen auf den Bildschirm, ohne zu klicken |
| „Hey Ghost, mal mir eine Katze“ | malt mit dem Zeiger im offenen Malprogramm |
| „Hey Ghost, geh schlafen“ / „wach auf“ | hört weg und wieder hin |

Ohne Weckwort: rechte Befehlstaste kurz antippen. Zweimal Esc hält auch an.

## Bilder

| Modell und Anmeldung | Wo Ghost fragen muss |
| --- | --- |
| ![Modell](docs/bilder/modell.png) | ![Sicherheit](docs/bilder/sicherheit.png) |
| **Mikrofon, Weckwort, Geduld** | **Was Ghost über dich wissen soll** |
| ![Hören](docs/bilder/hoeren.png) | ![Allgemein](docs/bilder/einstellungen.png) |

## Modelle und Konten

Das Modell muss Bilder und Werkzeugaufrufe können.

| Anbieter | Konto | API-Schlüssel |
| --- | --- | --- |
| **OpenAI** | ChatGPT Plus oder Pro, über OpenAIs [Anmeldung für quelloffene Programme](https://developers.openai.com/siwc/token-sharing-open-source) | ✓ |
| **Claude** | Claude Console, über Anthropics Programm `ant` | ✓ |
| **DeepSeek** | – | ✓, oder der Schlüssel aus [pi](https://pi.dev) |
| **Mistral** | – | ✓, oder der Schlüssel aus pi |
| **Eigenes** | – | jede OpenAI-kompatible Adresse, auch lokale Modelle |

Ein Claude-Pro- oder Max-Abo geht nicht: Anthropic erlaubt fremden Programmen die
Anmeldung bei claude.ai nicht. DeepSeek dokumentiert nur API-Schlüssel.

## Sicherheit

- **Maus und Tastatur sind ab Werk aus.**
- **Rückfrage** vor Löschen, Kaufen und Bezahlen, vor dem Absenden in
  Nachrichtenprogrammen und vor Befehlen im Terminal. In Webseiten hängt sie davon
  ab, dass das Modell den Schritt als heikel meldet. Trag deinen Browser in die
  Liste ein, wenn du immer gefragt werden willst.
- **Fernfenster** wie Citrix liest Ghost mit Texterkennung auf dem Mac. Dort fragt er
  auch vor dem Sichern und Buchen. Ob Text im richtigen Feld steht, kann er in
  solchen Fenstern nicht prüfen.
- **Gesperrte Programme** sieht und bedient Ghost nicht. Passwortverwaltungen sind
  es von Anfang an.
- **Bei gesperrtem Mac** tut Ghost nichts.
- **Was den Mac verlässt:** Auftrag (mit *Vorarbeiten* auch der angefangene Satz,
  wenn du nach dem Weckwort kurz absetzt), Elementliste und Bild des aktiven Fensters
  gehen an das gewählte Modell. Ton verlässt das Gerät nie.
- **Was auf dem Mac bleibt:** Zeiten und Schrittzahlen der letzten 200 Aufträge in
  `~/Library/Application Support/Ghost/messung.jsonl`, ohne Auftragstext und Namen.
- **Ghost macht Platz:** Greifst du selbst zu Maus oder Tastatur, wartet er und
  sieht neu hin, bevor er weitermacht.
- **Schlüssel und Tokens** liegen im Schlüsselbund. Der Schlüssel aus pi wird nur
  gelesen, nie kopiert.

Ghost folgt den Entscheidungen eines Sprachmodells und kann sich irren. Sieh zu,
wenn es auf etwas ankommt.

## Hinweise je Programm

Kurze Markdown-Dateien in `programme/` sagen dem Modell, wie ein Programm bedient
werden will. Es bekommt sie, sobald das Programm in einem Auftrag zum ersten Mal
vorn ist. Eigene kommen nach `~/Library/Application Support/Ghost/programme/` und
ersetzen die mitgelieferten für dasselbe Programm. Die erste Zeile lautet
`Für: ` mit der Bündel-ID, danach folgt der Text.

## Installation

1. `Ghost-…-macOS-arm64.dmg` aus den
   **[Releases](https://github.com/patimweb-labs/ghost/releases/latest)** laden und
   Ghost in die Programme ziehen.
2. Die App ist nicht notarisiert, macOS blockiert den ersten Start. Unter
   **Systemeinstellungen › Datenschutz & Sicherheit** auf **Dennoch öffnen** gehen.
3. Mikrofon, Bedienungshilfen und Bildschirmaufnahme erlauben. Was fehlt, steht
   unter **Einstellungen › Freigaben**.
4. Unter **Einstellungen › Modell** einen Anbieter wählen.

Entwicklung, Befehle und Optionen: [README.md](README.md#development) und
[AGENTS.md](AGENTS.md).
