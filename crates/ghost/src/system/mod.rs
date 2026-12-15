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

pub use plattform::*;

/// Wo Ghost seine Einstellungen ablegt.
pub fn daten_ordner() -> PathBuf {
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

pub fn bildschirmfoto_pfad() -> PathBuf {
    std::env::temp_dir().join(format!("ghost-{}.png", std::process::id()))
}
