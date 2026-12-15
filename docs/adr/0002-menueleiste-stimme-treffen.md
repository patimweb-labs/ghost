# 0002 – Menüleiste, Stimme und Treffen

Ersetzt aus 0001: „genau eine JSON-Aktion“ je Schritt und den klickenden Vorlauf.

## Kontext

Skydive (OpenAI, Dezember 2026) streamt laut Presse Bildschirm und Ton in ein
einziges Modell und handelt, während man noch spricht. Dieses Modell haben wir
nicht. Nachbauen lässt sich, was man davon merkt: wenig Wartezeit, genaue
Treffer, jederzeit eingreifen.

## Entscheidung

1. **Menüleiste statt Fenster.** Das Hauptfenster von eframe ist ein
   durchsichtiger 1×1-Anker; alle sichtbaren Fenster hängen daran. Ein
   verstecktes Hauptfenster drosselt eframe auf zehn Bilder pro Sekunde.
   Ghost startet als Zubehör und nimmt nie den Fokus.
2. **Planen und Treffen getrennt, aber mit einem Modell.** Der Planer sagt,
   was; wo genau, klären zuerst die Bedienungshilfen (exakt, kostenlos), sonst
   ein zweiter Blick desselben Modells auf einen scharfen Ausschnitt um seinen
   ersten Punkt. Sieht es das Ziel dort nicht, wird nicht geklickt.
3. **Bis zu fünf Aktionen je Antwort**, gekürzt vor der nächsten, die ein neues
   Bild braucht (`llm::kuerzen`).
4. **Der Vorlauf plant, handelt aber nie.** Ein Satz kann kippen („klick auf
   Löschen … nein“). Dafür wird sein Plan übernommen, wenn der fertige Satz
   derselbe ist.
5. **Jeder Lauf hat Nummer und eigenen Stopp-Schalter.** Vorher legte ein neuer
   Lauf den gemeinsamen Schalter zurück und weckte damit einen gestoppten.
6. **Stimme aus Tonfeder kopiert** (`crates/stimme`), wie schon `oberflaeche`:
   Ghost soll allein baubar bleiben.

## Verworfen: lokales Action-Modell

Gemessen auf einem M2 mit llama.cpp, 17 Ziele in `crates/ghost/testbilder`:

| Modell | Bild | Treffer | Zeit je Suche |
|---|---|---|---|
| Qwen3-VL 4B | ganz (1568 px), dann Ausschnitt | 17 | 13–18 s |
| Qwen3-VL 4B | nur Ausschnitt | 17 | 3 s |
| Holo 3.1 0,8B | ganz (1120 px), dann Ausschnitt | 7 | 2–4 s |
| Holo 3.1 0,8B | nur Ausschnitt | 2 | 1 s |
| Holo 3.1 4B | nur Ausschnitt | 1 | 3 s |

Der Ausschnitt macht den Unterschied, nicht das Modell. Holo lief in fremden
GGUF-Fassungen. Trifft der Planer trotz zweitem Blick schlecht, ist Qwen3-VL 4B
auf dem Ausschnitt die Reserve.

## Folgen

- Ein Cloud-Planer sieht den Bildschirm auch in Sprechpausen (abschaltbar).
- Apps ohne Bedienungshilfen kosten je Klick eine kurze Anfrage mehr.
- In welchem Maß ein Modell Punkte angibt, misst Ghost beim ersten Mal selbst.
