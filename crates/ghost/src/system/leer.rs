//! Noch kein anderes System: alles meldet ehrlich, dass es hier nichts tut.

pub fn bedienungshilfen() -> bool {
    false
}

pub fn bedienungshilfen_anfragen() {}

pub fn bildschirm_erlaubt() -> bool {
    false
}

pub fn bildschirm_anfragen() {}

pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    None
}

pub fn bildschirmfoto(ziel: &std::path::Path) -> Result<(), String> {
    let _ = ziel;
    Err("Ghost bedient vorerst nur den Mac.".into())
}

pub fn vordergrund_bundle() -> Option<String> {
    None
}

pub fn bewegen(_x: f64, _y: f64) {}

pub fn klick(_x: f64, _y: f64, _rechts: bool, _doppelt: bool) {}

pub fn ziehen(_von: (f64, f64), _nach: (f64, f64)) {}

pub fn scrollen(_x: f64, _y: f64, _dy: i32) {}

pub fn tippen(_text: &str) {}

pub fn taste(_kombi: &str) -> Result<(), String> {
    Err("Ghost bedient vorerst nur den Mac.".into())
}
