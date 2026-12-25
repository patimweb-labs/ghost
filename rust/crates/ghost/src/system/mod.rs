//! Was je nach Betriebssystem anders geht: Freigaben, Bildschirm, Maus und
//! Tastatur. Die Oberfläche und die Logik rufen nur diese Funktionen auf;
//! `cfg` steht hier und nirgends sonst.

use std::path::PathBuf;

use crate::modell::Sprechtaste;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod mac;
#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "linux")]
use linux as plattform;
#[cfg(target_os = "macos")]
use mac as plattform;
#[cfg(target_os = "windows")]
use windows as plattform;

#[cfg(any(target_os = "windows", test))]
mod buehnenbild;
#[cfg(not(target_os = "macos"))]
mod kombi;
mod leiste;
pub use leiste::Leiste;

pub use plattform::*;

/// Was auf jedem System anders heißt. Die Oberfläche zeigt nur diese Texte.
pub struct Texte {
    pub system: &'static str,
    /// „auf diesem Mac“, „auf diesem PC“.
    pub rechner: &'static str,
    pub freigaben: &'static str,
    /// Titel und Erklärung der drei Freigaben.
    pub bedienen: (&'static str, &'static str),
    pub bildschirm: (&'static str, &'static str),
    pub mikrofon: (&'static str, &'static str),
    pub bedienen_fehlt: &'static str,
    pub bildschirm_fehlt: &'static str,
    /// Gilt die Bildschirmfreigabe erst nach einem Neustart?
    pub neustart: bool,
    pub schluesselort: &'static str,
    pub sperrliste: &'static str,
    pub stimme_startet: &'static str,
    /// Für das Modell: was es bedient und wie man dort Programme öffnet.
    pub bedient: &'static str,
    pub beispieltaste: &'static str,
    pub programme_oeffnen: &'static str,
}

/// Wie die Taste auf diesem System heißt.
pub fn tastenname(t: Sprechtaste) -> &'static str {
    SPRECHTASTEN
        .iter()
        .find(|(s, _)| *s == t)
        .map_or("Sprechtaste", |(_, name)| name)
}

/// Ein Bedienelement, wie es das Betriebssystem kennt.
#[derive(Debug, Clone, PartialEq)]
pub struct Element {
    pub art: &'static str,
    pub name: String,
    /// Mitte in logischen Punkten.
    pub mitte: (f64, f64),
}

/// Was im Menü des Symbols gewählt wurde.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LeistenBefehl {
    Auftrag,
    Stopp,
    Schreiben,
    Einrichtung,
    Beenden,
}

/// Was das Menü gerade zeigt.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LeistenStand {
    pub text: String,
    pub laeuft: bool,
    pub schreiben: bool,
}

/// Fehler, wenn Ghost den Platz vorn nicht loswird.
#[cfg(not(target_os = "macos"))]
const SELBST_VORN: &str = "Ghost ist selbst vorn. Klicke erst das Programm an, um das es geht.";

/// Das Benutzerverzeichnis.
pub fn heim() -> PathBuf {
    std::env::var_os(if cfg!(target_os = "windows") {
        "USERPROFILE"
    } else {
        "HOME"
    })
    .map(PathBuf::from)
    .unwrap_or_else(|| PathBuf::from("."))
}

/// Ein Ordner aus der Umgebung, sonst der übliche Platz im Benutzerverzeichnis.
fn umgebung(name: &str, sonst: &str) -> PathBuf {
    std::env::var_os(name)
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| heim().join(sonst))
}

/// Wo Ghost seine Einstellungen ablegt.
pub fn daten_ordner() -> PathBuf {
    // Eigener Ordner für Tests, damit sie nie echte Einstellungen anfassen.
    if let Some(ordner) = std::env::var_os("GHOST_DATEN") {
        return PathBuf::from(ordner);
    }
    let basis = heim();
    if cfg!(target_os = "macos") {
        basis.join("Library/Application Support/Ghost")
    } else if cfg!(target_os = "windows") {
        umgebung("LOCALAPPDATA", "AppData/Local").join("Ghost")
    } else {
        umgebung("XDG_CONFIG_HOME", ".config").join("ghost")
    }
}

pub fn einstellungen_pfad() -> PathBuf {
    daten_ordner().join("einstellungen.json")
}

/// Wo das Sprachmodell hinkommt.
pub fn stimme_ordner() -> PathBuf {
    // Unter Linux gehören 670 MB nicht zu den Einstellungen.
    let basis = if cfg!(target_os = "linux") && std::env::var_os("GHOST_DATEN").is_none() {
        umgebung("XDG_DATA_HOME", ".local/share").join("ghost")
    } else {
        daten_ordner()
    };
    basis
        .join("Modelle")
        .join(ghost_stimme::katalog::MODELL.ordner)
}

/// Dasselbe Modell, falls Tonfeder es schon geladen hat (nur lesend benutzt).
pub fn stimme_ordner_tonfeder() -> PathBuf {
    let modelle = if cfg!(target_os = "macos") {
        heim().join("Library/Application Support/PhononDiktat/Models")
    } else if cfg!(target_os = "windows") {
        umgebung("APPDATA", "AppData/Roaming").join("Tonfeder/Models")
    } else {
        umgebung("XDG_DATA_HOME", ".local/share").join("tonfeder/Models")
    };
    modelle.join(ghost_stimme::katalog::MODELL.ordner)
}
