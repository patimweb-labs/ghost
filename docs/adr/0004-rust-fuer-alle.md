# ADR 0004 — Eine App für alle Systeme, in Rust

Status: angenommen, 2026-12-25

## Entscheidung

- **Die Rust-App läuft auf Windows, Linux und macOS**, wie bei Tonfeder. Sie liegt in `rust/`.
- **Unterschiede stehen nur in `system/`** und kommen als Daten in den Rest.
- **Spracherkennung überall mit Phonon 2.5:** auf dem Mac über Core ML, sonst über sherpa-onnx.
- **Linux heißt KDE Plasma auf Wayland.** Bild und Eingabe laufen über das Desktop-Portal. Wo Ghost das Programm vorn nicht erkennt, handelt er nicht.

## Folgen

Die Swift-App bleibt vorerst die Ausgabe für den Mac, denn Weckwort, Zeichnen und Texterkennung fehlen der Rust-App noch.
