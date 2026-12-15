//! Noch kein anderes System: alles meldet ehrlich, dass es hier nichts tut.

use std::sync::mpsc::Sender;
use std::sync::Arc;

use ghost_stimme::ptt::Ereignis;

use super::{Element, LeistenBefehl, LeistenStand};
use crate::modell::Sprechtaste;

const NUR_MAC: &str = "Ghost bedient vorerst nur den Mac.";

pub fn bedienungshilfen() -> bool {
    false
}
pub fn bedienungshilfen_anfragen() {}
pub fn bildschirm_erlaubt() -> bool {
    false
}
pub fn bildschirm_anfragen() {}
pub fn mikrofon_erlaubt() -> bool {
    false
}
pub fn mikrofon_anfragen() {}
pub fn oeffnen(_adresse: &str) {}
pub fn neu_starten() -> bool {
    false
}
pub fn schluessel_laden() -> Option<String> {
    None
}
pub fn schluessel_sichern(_schluessel: &str) -> Result<(), String> {
    Err(NUR_MAC.into())
}
pub fn im_dock(_zeigen: bool) {}
pub fn nach_vorn_selbst() {}
pub fn leise_starten(_optionen: &mut eframe::NativeOptions) {}
pub fn buehne_einrichten() {}
pub fn titelleiste_faerben(_titel: &str, _dunkel: bool, _grund: [u8; 3]) {}
pub fn vordergrund_pid() -> Option<i32> {
    None
}
pub fn nach_vorn(_pid: i32) {}
pub fn elemente(_hoechstens: usize) -> Vec<Element> {
    Vec::new()
}
pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    None
}
pub fn bildschirmfoto(_ziel: &std::path::Path) -> Result<(), String> {
    Err(NUR_MAC.into())
}
pub fn vordergrund_bundle() -> Option<String> {
    None
}
pub fn maus_ort() -> Option<(f64, f64)> {
    None
}
pub fn klick(_x: f64, _y: f64, _rechts: bool, _doppelt: bool) {}
pub fn ziehen(_von: (f64, f64), _nach: (f64, f64)) {}
pub fn scrollen(_x: f64, _y: f64, _dy: i32) {}
pub fn tippen(_text: &str, _weiter: &dyn Fn() -> bool) {}
pub fn taste(_kombi: &str) -> Result<(), String> {
    Err(NUR_MAC.into())
}

pub struct Tasten;
impl Tasten {
    pub fn starten(
        _taste: Sprechtaste,
        _ziel: Sender<Ereignis>,
        _wecken: Arc<dyn Fn() + Send + Sync>,
    ) -> Option<Self> {
        None
    }
    pub fn unten(&self) -> bool {
        false
    }
}

pub struct Leiste;
impl Leiste {
    pub fn neu(_wecken: Arc<dyn Fn() + Send + Sync>) -> Option<Self> {
        None
    }
    pub fn befehle(&self) -> Vec<LeistenBefehl> {
        Vec::new()
    }
    pub fn zeigen(&mut self, _stand: LeistenStand) {}
}
