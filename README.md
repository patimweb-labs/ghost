<p align="center">
  <img src="assets/icon-dunkel-innen.png" width="128" alt="Ghost">
</p>

<h1 align="center">Ghost</h1>

<p align="center">
  <b>Sag es, Ghost macht's.</b><br>
  Der Computer auf Zuruf: sehen, klicken, tippen — auf deinem Mac, mit deinem Modell.
</p>

## Was es tut

- **Auftrag in Worten**, Ghost sieht den Bildschirm, klickt, tippt, scrollt, zieht.
- **Ein Schritt nach dem anderen**: Bildschirmfoto → Modell → genau eine Aktion.
  Jede Aktion wird gezeigt: Zeiger fährt hin, Klick-Ring, Leiste mit „Stopp".
- **Modell frei wählbar**, OpenAI-kompatibel (DeepSeek voreingestellt, lokal später
  genauso möglich). Der Schlüssel bleibt auf dem Gerät.
- **Sicherheit zuerst**: `Schreiben` ist standardmäßig aus; eine Sperrliste
  (Bundle-IDs, u. a. Schlüsselbund, Passwörter, 1Password, Tonfeder) wird bei
  jeder Aktion gegen die App im Vordergrund geprüft; „Stopp" wirkt sofort.

## Bauen

```bash
# Homebrews cargo ist zu alt — rustup-Toolchain vorn dran
export PATH="$HOME/.rustup/toolchains/1.100.0-aarch64-apple-darwin/bin:$PATH"
cargo test --workspace
Scripts/bundle-macos.sh   # → build/Ghost.app
```

Freigaben beim ersten Start: **Bedienungshilfen** (Maus/Tastatur) und
**Bildschirmaufnahme** (sehen). Beide Knöpfe stehen im Fenster.

## Aufbau

```
crates/ghost          Modell, Logik, Ansicht, Bühne (Zeiger/Ring/Leiste), System (macOS)
crates/oberflaeche    Themes aus Tokens, Inter Tight, Lucide-Icons, Bausteine
tokens/               Design-Tokens (aus der Tonfeder-Fassung übernommen)
docs/adr/             Entscheidungen
Scripts/              Bündel, Icon
```

## Noch nicht drin

Stimme (Push-to-Talk, lokale Erkennung), Vorlauf (schon handeln, während der
Satz noch läuft), Skript-Aufzeichnung, lokaler Grounder.
