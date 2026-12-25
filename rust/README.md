<p align="center">
  <img src="../assets/icon-dunkel-innen.png" width="128" alt="Ghost">
</p>

<h1 align="center">Ghost für Windows, Linux und macOS</h1>

<p align="center"><b>Sag es, Ghost macht's.</b><br>Vorschau, noch nicht auf vielen Rechnern erprobt.</p>

## So benutzt man es

Ghost wohnt im Infobereich oder in der Menüleiste. **Sprechtaste halten, sprechen,
loslassen.** Wer lieber tippt, nimmt im Menü „Auftrag schreiben …“.

| | Sprechtaste ab Werk | Voraussetzung |
| --- | --- | --- |
| **Windows** | rechte Strg-Taste | Windows 10 oder 11, 64 Bit |
| **Linux** | rechte Strg-Taste | KDE Plasma auf Wayland, glibc 2.36 |
| **macOS** | rechte Wahltaste | Apple Silicon, macOS 15 |

Anhalten: Maus bewegen, zweimal Esc, „Stopp“ oder einfach neu sprechen.

## Einrichten

1. **Windows:** ZIP entpacken, den Ordner behalten und `Ghost.exe` starten. Das Programm ist nicht
   signiert; SmartScreen fragt beim ersten Start nach („Weitere Informationen“ › „Trotzdem ausführen“).
   **Linux:** `sudo dnf install ./Ghost-….rpm` oder `sudo apt install ./Ghost-….deb`.
2. Unter **Modelle** Adresse, Modell und Schlüssel eintragen. Es muss Bilder verstehen.
3. Unter **Stimme** das Sprachmodell laden (rund 670 MB).
4. **Linux:** Bildschirmfreigabe bestätigen. Für die Sprechtaste kommt dein Konto in die Gruppe
   `input`; danach einmal abmelden. Programme in dieser Gruppe können alle Tasten mitlesen.
5. Im Menü **„Maus und Tastatur erlauben“** einschalten.

## Wie es arbeitet

1. **Zuhören:** Phonon 2.5 rechnet auf deinem Rechner. Ein Modell von Tonfeder wird mitbenutzt.
2. **Planen:** Bildschirmfoto und die Namen der Bedienelemente gehen an dein Modell.
3. **Treffen:** Windows und macOS verraten, wo Bedienelemente liegen. Sonst, und immer unter Linux,
   sieht das Modell einen scharfen Ausschnitt und zielt noch einmal.
4. **Handeln:** Der Zeiger fährt sichtbar hin, dann erst wird geklickt.

## Sicherheit

- **Maus und Tastatur sind ab Werk aus.**
- **Gesperrte Programme:** Liegt eines vorn, gibt es kein Foto und keine Eingabe. Erkennt Ghost das
  Programm vorn nicht, handelt er nicht.
- **Gesperrter Bildschirm:** Ghost tut nichts.
- **Bedenkzeit:** drei Sekunden vor Löschen und Kaufen.
- **Der Schlüssel** liegt im Schlüsselbund des Systems; an lokale Adressen geht er nie.
- Mit einem Modell im Netz verlässt das Foto des Hauptbildschirms den Rechner, auch in Sprechpausen.
  Das Zuhören bleibt lokal.

## Bauen

```bash
Scripts/pakete.sh          # Windows und Linux, im Container
Scripts/bundle-macos.sh    # auf dem Mac, braucht Xcode
```

Zum Ausprobieren: `ghost --vorfuehrung` zeigt nur die Bühne, `--auftrag "…"` führt einen Auftrag aus.

## Noch nicht drin

Weckwort, Zeichnen und Texterkennung (die gibt es in der Swift-App für den Mac), mehrere Bildschirme,
gesprochene Antworten, Linux ohne KDE.
