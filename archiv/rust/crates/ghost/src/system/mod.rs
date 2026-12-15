//! Was je nach Betriebssystem anders geht: Freigaben, Bildschirm, Maus und
//! Tastatur. Die Oberfläche und die Logik rufen nur diese Funktionen auf;
//! `cfg` steht hier und nirgends sonst.

use std::path::PathBuf;

#[cfg(target_os = "macos")]
mod mac;
#[cfg(target_os = "macos")]
use mac as plattform;

#[cfg(not(target_os = "macos"))]
mod leer;
#[cfg(not(target_os = "macos"))]
use leer as plattform;

#[cfg(target_os = "macos")]
mod mac_leiste;
#[cfg(target_os = "macos")]
pub use mac_leiste::Leiste;

pub use plattform::*;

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

/// Wo Ghost seine Einstellungen ablegt.
pub fn daten_ordner() -> PathBuf {
    // Eigener Ordner für Tests, damit sie nie echte Einstellungen anfassen.
    if let Some(ordner) = std::env::var_os("GHOST_DATEN") {
        return PathBuf::from(ordner);
    }
    let basis = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    if cfg!(target_os = "macos") {
        basis.join("Library/Application Support/Ghost")
    } else if cfg!(target_os = "windows") {
        std::env::var_os("LOCALAPPDATA")
            .map(PathBuf::from)
            .unwrap_or(basis)
            .join("Ghost")
    } else {
        std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| basis.join(".config"))
            .join("ghost")
    }
}

pub fn einstellungen_pfad() -> PathBuf {
    daten_ordner().join("einstellungen.json")
}

/// Wo das Sprachmodell hinkommt.
pub fn stimme_ordner() -> PathBuf {
    daten_ordner()
        .join("Modelle")
        .join(ghost_stimme::katalog::PHONON_25.ordner)
}

/// Dasselbe Modell, falls Tonfeder es schon geladen hat (nur lesend benutzt).
pub fn stimme_ordner_tonfeder() -> Option<PathBuf> {
    let basis = PathBuf::from(std::env::var_os("HOME")?);
    Some(
        basis
            .join("Library/Application Support/PhononDiktat/Models")
            .join(ghost_stimme::katalog::PHONON_25.ordner),
    )
}

pub fn bildschirmfoto_pfad() -> PathBuf {
    std::env::temp_dir().join(format!("ghost-{}.jpg", std::process::id()))
}
