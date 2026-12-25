# ADR 0003 — Neustart als reine macOS-App in Swift

Status: angenommen, 2026-12-15; „nur Mac“ ersetzt durch ADR 0004

## Entscheidung

- **Swift statt Rust.** Ghost läuft nur auf dem Mac; Bedienungshilfen, Ton und Spracherkennung sind dort direkt erreichbar.
- **Apples Spracherkennung statt Phonon.** Kurze Wörter wie „Stopp“ erkannte Phonon unzuverlässig, das Laden dauerte über eine Minute.
- **cua-driver als Hände**, eingebettet als Kindprozess, Telemetrie aus, feste Fassung mit Prüfsumme.
- **Scrollen und echte Klicks macht Ghost gezielt selbst bzw. im Vordergrund.** Web-Oberflächen wie Teams ignorieren Hintergrundklicks, und das Rollen Raste für Raste war zu langsam.
- **DeepSeek über die Anmeldung von pi** als Voreinstellung. Der Schlüssel wird bei Bedarf gelesen und nicht kopiert.

## Folgen

Keine anderen Plattformen mehr. Die Rust-Fassung bleibt in `rust/` lesbar.
