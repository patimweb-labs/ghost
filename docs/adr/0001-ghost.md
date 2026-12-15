# 0001 – Ghost: der Computer auf Zuruf

## Kontext

OpenAI hat mit Skydive gezeigt, wie ein Rechner auf Zuruf bedient wird:
Bildschirm an ein Modell, das Modell klickt und tippt. Ghost ist die eigene
Fassung – im Aussehen von Tonfeder, mit demselben Anspruch an Freigaben und
Selbstbestimmung.

## Entscheidung

1. **Eigenes Programm.** `crates/ghost` mit eigene Bündel-ID
   `de.weppelmann.ghost`; `crates/oberflaeche` und `tokens/` sind aus Tonfeder
   kopiert, damit Tokens und Themes 1:1 gleich bleiben.
2. **Ein Cloud-Modell als Gehirn, OpenAI-kompatibel.** Voreingestellt DeepSeek
   (Schlüssel per Knopf „Aus pi" aus `~/.pi/agent/auth.json`); derselbe Client
   spricht später mit einem lokalen Modell. Ein Schritt = ein Bild + Auftrag →
   genau eine JSON-Aktion.
3. **Bild auf Abruf, kein Dauerstrom.** Bildschirmfoto auf 1568 px verkleinert,
   pro Schritt; Umrechnung Bildpixel → logische Punkte an einer Stelle.
4. **Die Bühne wie im quiver-browser.** Zeiger (KDE-Bauart, schwarz mit weißem
   Rand und Namensschild), Klick-Ring, Rahmen mit atmendem Schein und Schild,
   Leiste unten mit „Stopp". Die Fahrt (160–420 ms, Bézier, ease-in-out) ist
   aus `bewegung.js` übernommen; geklickt wird erst, wenn der Zeiger da ist.
   Die Bühne wird für das Bildschirmfoto ausgeblendet, damit Ghost seinen
   eigenen Zeiger nicht sieht.
   **Zeichnen:** Kreis, Rechteck, Pfeil, Linie und Text über den Bildschirm
   (wie Skydive: „hier klicken"), blenden nach sechs Sekunden aus; braucht
   keine Schreibfreigabe.
5. **Sicherheit zuerst.** `schreiben` standardmäßig aus; Sperrliste gegen die
   App im Vordergrund bei jeder Aktion; Stopp-Flag vor jeder Aktion.

## Folgen

- Der Loop ist noch der Screenshot-Loop (1–2 s pro Schritt), nicht Skydives
  Videostrom. Der Unterschied ist das Modell, nicht der Code.
- **Vorlauf:** nach 700 ms Tipp-Pause geht der halbe Auftrag an das Modell mit
  dem Hinweis, dass er unvollständig sein kann; es darf `klicken`, `scrollen`
  oder `zeichnen` — oder `warten`. Alles andere (tippen, ziehen, fertig) wird
  im Vorlauf verworfen. Sicherheitsregeln (Schreiben, Sperrliste, Stopp) gelten
  unverändert.
- Nächste Schritte: Stimme (Tonfeder-Erkennung), Skript-Aufzeichnung, lokaler
  Grounder.
