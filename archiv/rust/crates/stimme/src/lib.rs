//! Zuhören: Mikrofon auf, 16-kHz-Mono hinein, Text heraus. Alles lokal.
//! Übernommen aus Tonfeder, auf das gekürzt, was Ghost braucht.

use std::path::Path;
use std::sync::Arc;

pub mod aufnahme;
pub mod katalog;
pub mod laden;
pub mod ptt;

#[cfg(target_os = "macos")]
mod phonon;
#[cfg(target_os = "macos")]
use phonon::Innen;

#[cfg(not(target_os = "macos"))]
struct Innen;
#[cfg(not(target_os = "macos"))]
impl Innen {
    fn laden(_: &Path, _: &mut dyn FnMut(&str, Option<f32>)) -> Result<Self, String> {
        Err("Ghost hört vorerst nur auf dem Mac zu.".into())
    }
    fn erkennen(&self, _: &[f32]) -> Result<String, String> {
        Ok(String::new())
    }
}

/// Ein geladenes Modell, zwischen Threads teilbar; Aufrufe laufen nacheinander.
#[derive(Clone)]
pub struct Erkenner(Arc<Innen>);

impl Erkenner {
    /// Kann beim ersten Mal lange dauern (die Neural Engine übersetzt das
    /// Modell) — nie auf dem Fensterfaden aufrufen.
    pub fn laden(
        ordner: &Path,
        fortschritt: &mut dyn FnMut(&str, Option<f32>),
    ) -> Result<Self, String> {
        Innen::laden(ordner, fortschritt).map(|i| Self(Arc::new(i)))
    }

    /// Leeres Audio ergibt leeren Text.
    pub fn erkennen(&self, samples: &[f32]) -> Result<String, String> {
        if samples.is_empty() {
            return Ok(String::new());
        }
        self.0.erkennen(samples).map(|t| glaetten(&t))
    }
}

/// Leerraum zusammenfassen, kein Leerzeichen vor Satzzeichen.
fn glaetten(text: &str) -> String {
    let mut aus = String::with_capacity(text.len());
    for wort in text.split_whitespace() {
        let nur_zeichen = wort
            .chars()
            .all(|c| matches!(c, '.' | ',' | '!' | '?' | ';' | ':' | '…'));
        if !aus.is_empty() && !nur_zeichen {
            aus.push(' ');
        }
        aus.push_str(wort);
    }
    aus
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn glaetten_fasst_leerraum_zusammen() {
        assert_eq!(glaetten("  Hallo \n Welt  "), "Hallo Welt");
        assert_eq!(glaetten("zu sein . Und , gut ?"), "zu sein. Und, gut?");
    }
}
