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

fn vorlauf_standard() -> bool {
    true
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
    /// Zugangsschlüssel. Bleibt auf dem Gerät, nie im Protokoll.
    #[serde(default)]
    pub schluessel: String,
    /// Darf Ghost Maus und Tastatur bedienen? Standard: nein.
    #[serde(default)]
    pub schreiben: bool,
    /// Schon handeln, während der Auftrag noch getippt/gesprochen wird?
    #[serde(default = "vorlauf_standard")]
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
            schreiben: false,
            vorlauf: vorlauf_standard(),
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

    pub fn laden() -> Self {
        let Ok(text) = std::fs::read_to_string(system::einstellungen_pfad()) else {
            return Einstellungen::default();
        };
        serde_json::from_str(&text).unwrap_or_default()
    }

    pub fn speichern(&self) {
        let ordner = system::daten_ordner();
        let _ = std::fs::create_dir_all(&ordner);
        if let Ok(text) = serde_json::to_string_pretty(self) {
            let _ = std::fs::write(system::einstellungen_pfad(), text);
        }
    }
}

/// Was das Fenster gerade zeigt.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Bereich {
    Steuern,
    Einstellungen,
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

/// Die zwei Freigaben, die Ghost auf dem Mac braucht.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Freigaben {
    pub bedienungshilfen: bool,
    pub bildschirm: bool,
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
}

impl Modell {
    pub fn neu(einstellungen: Einstellungen, freigaben: Freigaben) -> Self {
        let sperrliste_text = einstellungen.sperrliste.join(", ");
        Modell {
            einstellungen,
            bereich: Bereich::Steuern,
            aufgabe: String::new(),
            zustand: Zustand::Ruhe,
            schritte: Vec::new(),
            freigaben,
            sperrliste_text,
        }
    }

    pub fn start_erlaubt(&self) -> bool {
        !self.zustand.laeuft()
            && !self.aufgabe.trim().is_empty()
            && self.freigaben.vollstaendig()
            && !self.einstellungen.schluessel.trim().is_empty()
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
    BedienungshilfenAnfragen,
    BildschirmAnfragen,
    ThemaWaehlen(Thema),
    BereichWaehlen(Bereich),
    Speichern,
    SchluesselAusPi,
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
        };
        assert!(m.start_erlaubt());
    }
}
