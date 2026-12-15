//! Das Datenmodell des Ghost-Fensters — die einzige Wahrheit.
//! Die Ansicht liest es und liefert Aktionen; kein Zustand in der Darstellung.

use std::path::PathBuf;

use ghost_oberflaeche::thema::Thema;
use serde::{Deserialize, Serialize};

use crate::system;

/// Höchstzahl Schritte, wenn nichts anderes eingestellt ist.
pub const MAX_SCHRITTE_STANDARD: u32 = 12;

fn sperrliste_standard() -> Vec<String> {
    vec![
        "com.apple.keychainaccess".into(),
        "com.apple.Passwords".into(),
        "com.1password.1password".into(),
        "com.bitwarden.desktop".into(),
        "de.weppelmann.phonondiktat".into(),
    ]
}

fn max_schritte_standard() -> u32 {
    MAX_SCHRITTE_STANDARD
}

fn an() -> bool {
    true
}

/// In welchem Maß ein Modell Punkte im Bild angibt.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Koordinaten {
    /// Pixel des gezeigten Bildes.
    #[default]
    Pixel,
    /// 0–1000 je Achse (z. B. Qwen3-VL).
    Tausendstel,
}

impl Koordinaten {
    /// Faktoren, die eine Angabe des Modells in Bildpixel umrechnen.
    pub fn faktoren(self, breite: u32, hoehe: u32) -> (f64, f64) {
        match self {
            Koordinaten::Pixel => (1.0, 1.0),
            Koordinaten::Tausendstel => (breite as f64 / 1000.0, hoehe as f64 / 1000.0),
        }
    }
}

/// Die Taste, die man zum Sprechen hält. Nur Modifikatoren der rechten Seite
/// und Fn: Sie tippen nichts und stören keine App.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Sprechtaste {
    #[default]
    WahlRechts,
    BefehlRechts,
    ControlRechts,
    Fn,
}

impl Sprechtaste {
    pub const ALLE: [Sprechtaste; 4] = [
        Sprechtaste::WahlRechts,
        Sprechtaste::BefehlRechts,
        Sprechtaste::ControlRechts,
        Sprechtaste::Fn,
    ];

    pub fn titel(self) -> &'static str {
        match self {
            Sprechtaste::WahlRechts => "Rechte Wahltaste ⌥",
            Sprechtaste::BefehlRechts => "Rechte Befehlstaste ⌘",
            Sprechtaste::ControlRechts => "Rechte Controltaste ⌃",
            Sprechtaste::Fn => "Fn",
        }
    }
}

/// Alles, was der User einstellt. Wird als JSON abgelegt.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Einstellungen {
    /// Name des Themes (`light`, `dark`, `mono`).
    pub thema: String,
    /// OpenAI-kompatible Basis, z. B. `https://api.deepseek.com/v1`.
    pub basis_url: String,
    /// Modellname beim Anbieter.
    pub modell: String,
    /// Zugangsschlüssel. Liegt im Schlüsselbund, nie in der Datei: gelesen
    /// wird er dort nur noch, um alte Fassungen zu übernehmen.
    #[serde(default, skip_serializing)]
    pub schluessel: String,
    /// Wie das planende Modell Punkte angibt.
    #[serde(default)]
    pub koordinaten: Koordinaten,
    /// Für welchen Anbieter und welches Modell `koordinaten` gemessen ist.
    #[serde(default)]
    pub gemessen_fuer: String,
    /// Vor dem Klick ein zweites Mal hinsehen, wenn macOS die Stelle nicht
    /// kennt?
    #[serde(default = "an")]
    pub nachsehen: bool,
    /// Taste zum Sprechen.
    #[serde(default)]
    pub sprechtaste: Sprechtaste,
    /// Darf Ghost Maus und Tastatur bedienen? Standard: nein.
    #[serde(default)]
    pub schreiben: bool,
    /// Schon handeln, während der Auftrag noch getippt/gesprochen wird?
    #[serde(default = "an")]
    pub vorlauf: bool,
    /// Apps (Bundle-IDs), in denen Ghost nichts ändert.
    #[serde(default = "sperrliste_standard")]
    pub sperrliste: Vec<String>,
    /// Wie viele Schritte eine Aufgabe höchstens dauern darf.
    #[serde(default = "max_schritte_standard")]
    pub max_schritte: u32,
}

impl Default for Einstellungen {
    fn default() -> Self {
        Einstellungen {
            thema: "system".into(),
            basis_url: "https://api.deepseek.com/v1".into(),
            modell: "deepseek-flash".into(),
            schluessel: String::new(),
            koordinaten: Koordinaten::Pixel,
            gemessen_fuer: String::new(),
            nachsehen: true,
            sprechtaste: Sprechtaste::default(),
            schreiben: false,
            vorlauf: true,
            sperrliste: sperrliste_standard(),
            max_schritte: MAX_SCHRITTE_STANDARD,
        }
    }
}

impl Einstellungen {
    /// Liest `~/.pi/agent/auth.json` und nimmt den DeepSeek-Schlüssel, wenn
    /// dort einer liegt und hier noch keiner steht. Nie andersherum.
    pub fn schluessel_aus_pi() -> Option<String> {
        let pfad = PathBuf::from(std::env::var_os("HOME")?).join(".pi/agent/auth.json");
        let text = std::fs::read_to_string(pfad).ok()?;
        let wert: serde_json::Value = serde_json::from_str(&text).ok()?;
        wert.pointer("/deepseek/key")
            .and_then(|w| w.as_str())
            .map(str::to_owned)
    }

    pub fn thema(&self) -> Thema {
        Thema::aus_name(&self.thema).unwrap_or(Thema::Hell)
    }

    /// Ein Modell auf diesem Rechner braucht keinen Schlüssel — und bekommt
    /// auch keinen geschickt.
    pub fn lokal(&self) -> bool {
        let rest = self
            .basis_url
            .split_once("://")
            .map_or(self.basis_url.as_str(), |(_, r)| r);
        let rechner = rest.split(['/', ':']).next().unwrap_or_default();
        matches!(rechner, "localhost" | "127.0.0.1")
    }

    /// Wofür das Maß der Koordinaten gilt.
    pub fn kennung(&self) -> String {
        format!("{} {}", self.basis_url.trim(), self.modell.trim())
    }

    /// Reicht es, um den Anbieter überhaupt zu fragen?
    pub fn erreichbar(&self) -> bool {
        !self.basis_url.trim().is_empty() && (self.lokal() || !self.schluessel.trim().is_empty())
    }

    /// Ist das planende Modell so eingerichtet, dass man es fragen kann?
    pub fn zugang(&self) -> bool {
        self.erreichbar() && !self.modell.trim().is_empty()
    }

    /// Liest die Datei und den Schlüsselbund. Steht noch ein Schlüssel in der
    /// Datei (Fassungen bis 0.1), zieht er um.
    pub fn laden() -> Self {
        let mut e: Einstellungen = std::fs::read_to_string(system::einstellungen_pfad())
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        e.luecken_fuellen();
        if e.schluessel.trim().is_empty() {
            e.schluessel = system::schluessel_laden().unwrap_or_default();
        } else if system::schluessel_sichern(e.schluessel.trim()).is_ok() {
            let _ = e.speichern();
        }
        e
    }

    /// Leere Pflichtfelder bekommen den Standard (DeepSeek). Eine fremde
    /// Adresse behält ihr leeres Modellfeld: Dort kennt Ghost keinen Namen.
    fn luecken_fuellen(&mut self) {
        let standard = Einstellungen::default();
        if self.basis_url.trim().is_empty() {
            self.basis_url.clone_from(&standard.basis_url);
        }
        if self.modell.trim().is_empty() && self.basis_url == standard.basis_url {
            self.modell = standard.modell;
        }
    }

    /// Legt alles außer dem Schlüssel ab.
    pub fn speichern(&self) -> Result<(), String> {
        let ordner = system::daten_ordner();
        std::fs::create_dir_all(&ordner).map_err(|e| format!("{}: {e}", ordner.display()))?;
        let text = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        std::fs::write(system::einstellungen_pfad(), text)
            .map_err(|e| format!("Einstellungen nicht gespeichert: {e}"))
    }
}

/// Was das Fenster gerade zeigt.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Bereich {
    Rechte,
    Modelle,
    Stimme,
    Sicherheit,
    Ablauf,
}

impl Bereich {
    pub const ALLE: [Bereich; 5] = [
        Bereich::Rechte,
        Bereich::Modelle,
        Bereich::Stimme,
        Bereich::Sicherheit,
        Bereich::Ablauf,
    ];

    pub fn titel(self) -> &'static str {
        match self {
            Bereich::Rechte => "Rechte",
            Bereich::Modelle => "Modelle",
            Bereich::Stimme => "Stimme",
            Bereich::Sicherheit => "Sicherheit",
            Bereich::Ablauf => "Ablauf",
        }
    }
}

/// Das Zuhören.
#[derive(Debug, Clone, PartialEq, Default)]
pub enum Hoeren {
    #[default]
    Aus,
    /// Taste gehalten: Pegel und was bisher verstanden wurde.
    An { pegel: Vec<f32>, text: String },
    /// Taste los, der Rest wird noch erkannt.
    Versteht { text: String },
}

/// Ein Modell auf der Platte: fehlt, kommt, startet, ist da.
#[derive(Debug, Clone, PartialEq, Default)]
pub enum Ladestand {
    #[default]
    Fehlt,
    Laedt {
        anteil: f32,
        was: String,
    },
    Startet(String),
    Bereit,
    Fehler(String),
}

/// Der Verbindungstest des planenden Modells.
#[derive(Debug, Clone, PartialEq, Default)]
pub enum Probe {
    #[default]
    Offen,
    Laeuft,
    Gut(String),
    Schlecht(String),
}

/// Der Lauf einer Aufgabe.
#[derive(Debug, Clone, PartialEq)]
pub enum Zustand {
    Ruhe,
    Laeuft { schritt: u32, von: u32 },
    Fertig(String),
    Fehler(String),
    Gestoppt,
}

impl Zustand {
    pub fn laeuft(&self) -> bool {
        matches!(self, Zustand::Laeuft { .. })
    }
}

/// Eine Zeile im Ablaufprotokoll.
#[derive(Debug, Clone, PartialEq)]
pub struct Schritt {
    pub nummer: u32,
    pub titel: String,
    pub text: String,
}

/// Die Freigaben, die Ghost auf dem Mac braucht. Das Mikrofon zählt nicht zu
/// `vollstaendig`: Ein getippter Auftrag geht auch ohne.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Freigaben {
    pub bedienungshilfen: bool,
    pub bildschirm: bool,
    pub mikrofon: bool,
}

impl Freigaben {
    pub fn vollstaendig(self) -> bool {
        self.bedienungshilfen && self.bildschirm
    }
}

/// Der ganze Fensterzustand.
pub struct Modell {
    pub einstellungen: Einstellungen,
    pub bereich: Bereich,
    pub aufgabe: String,
    pub zustand: Zustand,
    pub schritte: Vec<Schritt>,
    pub freigaben: Freigaben,
    /// Was der User gerade tippt (Sperrliste als Text, eine Zeile).
    pub sperrliste_text: String,
    pub hoeren: Hoeren,
    pub stimme: Ladestand,
    pub probe: Probe,
    /// Was der Anbieter an Modellen hat (leer: noch nicht gefragt).
    pub modelle: Vec<String>,
    /// Ist das Einrichtungsfenster offen?
    pub einrichtung_offen: bool,
    /// Ist das Feld für einen getippten Auftrag offen?
    pub eingabe_offen: bool,
    /// Etwas, das der User wissen muss (z. B. Schlüsselbund verweigert).
    pub hinweis: Option<String>,
}

impl Modell {
    pub fn neu(einstellungen: Einstellungen, freigaben: Freigaben) -> Self {
        let sperrliste_text = einstellungen.sperrliste.join(", ");
        Modell {
            einstellungen,
            bereich: Bereich::Rechte,
            aufgabe: String::new(),
            zustand: Zustand::Ruhe,
            schritte: Vec::new(),
            freigaben,
            sperrliste_text,
            hoeren: Hoeren::Aus,
            stimme: Ladestand::Fehlt,
            probe: Probe::Offen,
            modelle: Vec::new(),
            einrichtung_offen: false,
            eingabe_offen: false,
            hinweis: None,
        }
    }

    /// Was einem Auftrag noch im Weg steht, in Worten. `None`: kann losgehen.
    pub fn fehlt(&self) -> Option<&'static str> {
        if !self.freigaben.bedienungshilfen {
            Some("Es fehlt die Freigabe „Bedienungshilfen“.")
        } else if !self.freigaben.bildschirm {
            Some("Es fehlt die Freigabe „Bildschirmaufnahme“.")
        } else if !self.einstellungen.zugang() {
            Some("Das planende Modell ist noch nicht eingerichtet.")
        } else {
            None
        }
    }

    /// Der Reiter, auf dem noch etwas zu tun ist.
    pub fn bereich_zum_einrichten(&self) -> Bereich {
        if !self.freigaben.vollstaendig() || !self.freigaben.mikrofon {
            Bereich::Rechte
        } else if !self.einstellungen.zugang() {
            Bereich::Modelle
        } else if matches!(self.stimme, Ladestand::Fehlt | Ladestand::Fehler(_)) {
            Bereich::Stimme
        } else {
            self.bereich
        }
    }

    /// Fertig eingerichtet, auch zum Sprechen?
    pub fn eingerichtet(&self) -> bool {
        self.fehlt().is_none() && self.freigaben.mikrofon && self.stimme != Ladestand::Fehlt
    }

    pub fn start_erlaubt(&self) -> bool {
        !self.zustand.laeuft() && !self.aufgabe.trim().is_empty() && self.fehlt().is_none()
    }

    pub fn logs(&mut self, nummer: u32, titel: impl Into<String>, text: impl Into<String>) {
        self.schritte.push(Schritt {
            nummer,
            titel: titel.into(),
            text: text.into(),
        });
        if self.schritte.len() > 200 {
            self.schritte.remove(0);
        }
    }
}

/// Eine Aktion aus der Ansicht (Klick auf einen Knopf).
#[derive(Debug, Clone, PartialEq)]
pub enum Aktion {
    Start,
    Stopp,
    EingabeSchliessen,
    EinrichtungSchliessen,
    BedienungshilfenAnfragen,
    BildschirmAnfragen,
    MikrofonAnfragen,
    NeuStarten,
    ThemaWaehlen(Thema),
    BereichWaehlen(Bereich),
    Speichern,
    SchluesselSichern,
    SchluesselAusPi,
    ModellProben,
    ModellWaehlen(String),
    TasteWaehlen(Sprechtaste),
    StimmeLaden,
    LadenAbbrechen,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn standard_laesst_schreiben_aus() {
        assert!(!Einstellungen::default().schreiben);
    }

    #[test]
    fn vorlauf_ist_an_schreiben_bleibt_aus() {
        let e = Einstellungen::default();
        assert!(e.vorlauf);
        assert!(!e.schreiben);
    }

    #[test]
    fn sperrliste_nennt_den_schluesselbund() {
        let e = Einstellungen::default();
        assert!(e.sperrliste.iter().any(|s| s.contains("keychain")));
    }

    #[test]
    fn start_braucht_freigaben_schluessel_und_aufgabe() {
        let mut m = Modell::neu(Einstellungen::default(), Freigaben::default());
        m.aufgabe = "Klick auf OK".into();
        m.einstellungen.schluessel = "x".into();
        assert!(!m.start_erlaubt());
        m.freigaben = Freigaben {
            bedienungshilfen: true,
            bildschirm: true,
            mikrofon: false,
        };
        assert!(m.start_erlaubt());
        m.einstellungen.schluessel.clear();
        assert!(!m.start_erlaubt());
    }

    #[test]
    fn der_schluessel_steht_nie_in_der_datei() {
        let e = Einstellungen {
            schluessel: "geheim".into(),
            ..Default::default()
        };
        let text = serde_json::to_string(&e).unwrap();
        assert!(!text.contains("geheim"));
        // Alte Dateien werden aber noch gelesen.
        let alt = r#"{"thema":"dark","basis_url":"u","modell":"m","schluessel":"alt"}"#;
        let e: Einstellungen = serde_json::from_str(alt).unwrap();
        assert_eq!(e.schluessel, "alt");
        assert!(e.nachsehen);
    }

    #[test]
    fn deepseek_hat_immer_ein_modell() {
        let mut e = Einstellungen {
            modell: String::new(),
            ..Default::default()
        };
        e.luecken_fuellen();
        assert_eq!(e.modell, "deepseek-flash");
        e.basis_url = "http://127.0.0.1:1/v1".into();
        e.modell.clear();
        e.luecken_fuellen();
        assert!(e.modell.is_empty());
    }

    #[test]
    fn die_einrichtung_oeffnet_wo_etwas_fehlt() {
        let mut m = Modell::neu(Einstellungen::default(), Freigaben::default());
        assert_eq!(m.bereich_zum_einrichten(), Bereich::Rechte);
        m.freigaben = Freigaben {
            bedienungshilfen: true,
            bildschirm: true,
            mikrofon: true,
        };
        assert_eq!(m.bereich_zum_einrichten(), Bereich::Modelle);
        m.einstellungen.schluessel = "x".into();
        assert_eq!(m.bereich_zum_einrichten(), Bereich::Stimme);
    }

    #[test]
    fn nur_dieser_rechner_gilt_als_lokal() {
        let mut e = Einstellungen::default();
        assert!(!e.lokal());
        assert!(!e.zugang());
        e.basis_url = "http://127.0.0.1:11434/v1".into();
        assert!(e.lokal() && e.zugang());
        e.basis_url = "http://localhost.boese.example/v1".into();
        assert!(!e.lokal());
    }
}
