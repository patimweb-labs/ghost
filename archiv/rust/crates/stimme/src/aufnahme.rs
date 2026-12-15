//! Mikrofon → 16-kHz-Mono-`f32`, das Einzige, was das Modell annimmt.
//! Aus Tonfeder übernommen, ohne Geräteauswahl und Echounterdrückung.
//!
//! Der Audio-Thread mischt auf Mono, rechnet im Strom um und hängt unter einer
//! Sperre an; ein Zwischenstand lässt sich deshalb jederzeit herausnehmen.

use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};

use anyhow::{bail, Context, Result};
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, Sample, SizedSample};

pub const TARGET_RATE: u32 = 16_000;
/// Längster Auftrag: zwei Minuten.
const GRENZE: usize = TARGET_RATE as usize * 120;

#[derive(Default)]
struct Geteilt {
    proben: Vec<f32>,
    umrechner: Option<Umrechner>,
    fehler: Option<String>,
    beendet: bool,
}

/// Eine laufende Aufnahme. Das Mikrofon wird in einem eigenen Thread geöffnet
/// und geschlossen (CoreAudio braucht 0,1–1 s) — die Oberfläche wartet nie.
pub struct Aufnahme {
    geteilt: Arc<Mutex<Geteilt>>,
    stopp: Sender<()>,
}

impl Aufnahme {
    /// Nimmt das Standardmikrofon und kehrt sofort zurück. Lässt es sich nicht
    /// öffnen, meldet das [`Aufnahme::fehler`] kurz darauf.
    pub fn starten() -> Result<Self> {
        let geteilt = Arc::new(Mutex::new(Geteilt::default()));
        let (stopp, warten) = std::sync::mpsc::channel::<()>();
        let g = Arc::clone(&geteilt);
        std::thread::Builder::new()
            .name("audio".into())
            .spawn(move || match oeffnen(&g) {
                // Der Strom lebt nur in diesem Thread.
                Ok(strom) => {
                    let _ = warten.recv();
                    let _ = strom.pause();
                }
                Err(f) => {
                    if let Ok(mut x) = g.lock() {
                        x.fehler = Some(format!("{f:#}"));
                    }
                }
            })
            .context("Audio-Thread startet nicht")?;
        Ok(Self { geteilt, stopp })
    }

    /// Einmalig abholen.
    pub fn fehler(&self) -> Option<String> {
        self.geteilt.lock().ok().and_then(|mut g| g.fehler.take())
    }

    /// Alles bisher Aufgenommene (16 kHz mono).
    pub fn stand(&self) -> Vec<f32> {
        self.geteilt
            .lock()
            .map(|g| g.proben.clone())
            .unwrap_or_default()
    }

    /// Pegel der letzten Zehntelsekunde, 0…1.
    pub fn pegel(&self) -> f32 {
        let Ok(g) = self.geteilt.lock() else {
            return 0.0;
        };
        let ab = g.proben.len().saturating_sub(TARGET_RATE as usize / 10);
        pegel(&g.proben[ab..])
    }

    /// Beendet die Aufnahme und gibt alles zurück.
    pub fn beenden(self) -> Vec<f32> {
        let _ = self.stopp.send(());
        let Ok(mut g) = self.geteilt.lock() else {
            return Vec::new();
        };
        g.beendet = true;
        let rest = g
            .umrechner
            .as_mut()
            .map(Umrechner::abschliessen)
            .unwrap_or_default();
        g.proben.extend(rest);
        g.proben.truncate(GRENZE);
        std::mem::take(&mut g.proben)
    }
}

/// RMS auf die Pegelskala abgebildet: Sprache liegt in der Mitte, oben bleibt
/// Platz für echte Spitzen.
pub fn pegel(proben: &[f32]) -> f32 {
    if proben.is_empty() {
        return 0.0;
    }
    let summe: f32 = proben.iter().map(|v| v * v).sum();
    let rms = (summe / proben.len() as f32).sqrt();
    let db = 20.0 * rms.max(1e-7).log10();
    ((db + 62.0) / 60.0).clamp(0.0, 1.0)
}

fn oeffnen(geteilt: &Arc<Mutex<Geteilt>>) -> Result<cpal::Stream> {
    let geraet = cpal::default_host()
        .default_input_device()
        .context("Kein Mikrofon gefunden.")?;
    let config = geraet
        .default_input_config()
        .context("Das Mikrofon meldet kein nutzbares Format.")?;
    if let Ok(mut g) = geteilt.lock() {
        g.umrechner = Some(Umrechner::neu(config.sample_rate(), TARGET_RATE));
    }
    let strom = strom_bauen(&geraet, &config, geteilt)?;
    strom
        .play()
        .map_err(|e| anyhow::anyhow!("Das Mikrofon ließ sich nicht starten ({e})."))?;
    Ok(strom)
}

fn strom_bauen(
    geraet: &cpal::Device,
    config: &cpal::SupportedStreamConfig,
    geteilt: &Arc<Mutex<Geteilt>>,
) -> Result<cpal::Stream> {
    let sc: cpal::StreamConfig = (*config).into();
    let kanaele = config.channels() as usize;
    macro_rules! bauen {
        ($t:ty) => {{
            let ziel = Arc::clone(geteilt);
            geraet
                .build_input_stream(
                    sc.clone(),
                    move |d: &[$t], _| anhaengen(d, &ziel, kanaele),
                    |f: cpal::Error| eprintln!("aufnahme: Stromfehler {f}"),
                    None,
                )
                .map_err(|e| anyhow::anyhow!("Das Mikrofon ließ sich nicht öffnen ({e})."))
        }};
    }
    match config.sample_format() {
        cpal::SampleFormat::F32 => bauen!(f32),
        cpal::SampleFormat::I16 => bauen!(i16),
        cpal::SampleFormat::I32 => bauen!(i32),
        cpal::SampleFormat::U16 => bauen!(u16),
        f => bail!("Das Audioformat des Mikrofons wird nicht unterstützt ({f:?})."),
    }
}

fn anhaengen<T>(daten: &[T], geteilt: &Arc<Mutex<Geteilt>>, kanaele: usize)
where
    T: Sample + SizedSample,
    f32: FromSample<T>,
{
    let mono: Vec<f32> = daten
        .chunks(kanaele.max(1))
        .map(|f| f.iter().map(|&s| f32::from_sample(s)).sum::<f32>() / f.len() as f32)
        .map(|v| if v.is_finite() { v } else { 0.0 })
        .collect();
    let Ok(mut g) = geteilt.lock() else { return };
    if g.beendet || g.proben.len() >= GRENZE {
        return;
    }
    let neu = g
        .umrechner
        .as_mut()
        .map(|u| u.verarbeiten(&mono))
        .unwrap_or_default();
    g.proben.extend(neu);
}

/// Abtastratenwandler im Strom: gefenstertes Sinc mit 64 Stützstellen und
/// Tiefpass beim Verkleinern. Behält zwischen den Stücken so viel Vorlauf,
/// dass die Ränder genau so gerechnet werden wie die Mitte.
pub struct Umrechner {
    schritt: f64,
    grenzfrequenz: f64,
    puffer: Vec<f32>,
    /// Ausgegebene Proben bisher. Die Position der nächsten liegt bei
    /// `ausgegeben * schritt - verworfen` — aus ganzen Zahlen gerechnet, damit
    /// stückweise genau dasselbe herauskommt wie am Stück.
    ausgegeben: u64,
    /// Vorne aus `puffer` entfernte Quellproben.
    verworfen: u64,
    durchreichen: bool,
}

const STUETZEN: isize = 64;
const HALB: isize = STUETZEN / 2;

impl Umrechner {
    pub fn neu(von: u32, nach: u32) -> Self {
        Self {
            schritt: von as f64 / nach as f64,
            grenzfrequenz: (nach as f64 / von as f64).min(1.0),
            puffer: Vec::new(),
            ausgegeben: 0,
            verworfen: 0,
            durchreichen: von == nach || von == 0,
        }
    }

    pub fn verarbeiten(&mut self, eingabe: &[f32]) -> Vec<f32> {
        if self.durchreichen {
            return eingabe.to_vec();
        }
        self.puffer.extend_from_slice(eingabe);
        let mut aus = Vec::with_capacity((eingabe.len() as f64 / self.schritt) as usize + 1);
        while (self.pos() as isize + HALB) < self.puffer.len() as isize {
            aus.push(self.probe(self.pos()));
            self.ausgegeben += 1;
        }
        // Verbrauchtes vorne abschneiden, Vorlauf behalten.
        let weg = (self.pos() as isize - HALB).max(0) as usize;
        if weg > 0 {
            let weg = weg.min(self.puffer.len());
            self.puffer.drain(..weg);
            self.verworfen += weg as u64;
        }
        aus
    }

    /// Rechnet den Rest bis zum Ende aus (Ränder mit Stille).
    pub fn abschliessen(&mut self) -> Vec<f32> {
        if self.durchreichen {
            return Vec::new();
        }
        let mut aus = Vec::new();
        while self.pos() < self.puffer.len() as f64 {
            aus.push(self.probe(self.pos()));
            self.ausgegeben += 1;
        }
        self.puffer.clear();
        self.ausgegeben = 0;
        self.verworfen = 0;
        aus
    }

    fn pos(&self) -> f64 {
        self.ausgegeben as f64 * self.schritt - self.verworfen as f64
    }

    fn probe(&self, mitte: f64) -> f32 {
        let basis = mitte as isize;
        let (mut summe, mut gewicht) = (0.0f64, 0.0f64);
        for k in 0..STUETZEN {
            let i = basis + k - HALB;
            if i < 0 || i >= self.puffer.len() as isize {
                continue;
            }
            let x = mitte - i as f64;
            let fenster =
                0.5 - 0.5 * (2.0 * std::f64::consts::PI * k as f64 / (STUETZEN - 1) as f64).cos();
            let kern = sinc(x * self.grenzfrequenz) * self.grenzfrequenz * fenster;
            summe += self.puffer[i as usize] as f64 * kern;
            gewicht += kern;
        }
        (if gewicht.abs() > 1e-12 {
            summe / gewicht
        } else {
            summe
        }) as f32
    }
}

fn sinc(x: f64) -> f64 {
    if x.abs() < 1e-9 {
        1.0
    } else {
        let px = std::f64::consts::PI * x;
        px.sin() / px
    }
}

#[cfg(test)]
fn resample(proben: &[f32], von: u32, nach: u32) -> Vec<f32> {
    let mut u = Umrechner::neu(von, nach);
    let mut aus = u.verarbeiten(proben);
    aus.extend(u.abschliessen());
    aus
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sinus(rate: u32, hz: f32, sek: f32) -> Vec<f32> {
        (0..(rate as f32 * sek) as usize)
            .map(|i| (i as f32 * hz * 2.0 * std::f32::consts::PI / rate as f32).sin() * 0.5)
            .collect()
    }

    #[test]
    fn laenge_stimmt_nach_umrechnung() {
        let aus = resample(&sinus(48_000, 440.0, 1.0), 48_000, 16_000);
        assert!((aus.len() as i64 - 16_000).abs() <= 2, "{}", aus.len());
    }

    #[test]
    fn stueckweise_gleich_wie_am_stueck() {
        let ein = sinus(44_100, 300.0, 0.5);
        let ganz = resample(&ein, 44_100, 16_000);
        let mut u = Umrechner::neu(44_100, 16_000);
        let mut teile = Vec::new();
        for s in ein.chunks(441) {
            teile.extend(u.verarbeiten(s));
        }
        teile.extend(u.abschliessen());
        assert_eq!(ganz.len(), teile.len());
        for (a, b) in ganz.iter().zip(&teile) {
            assert!((a - b).abs() < 1e-5);
        }
    }

    #[test]
    fn gleichanteil_bleibt_erhalten() {
        let aus = resample(&vec![0.25; 4800], 48_000, 16_000);
        for v in &aus[40..aus.len() - 40] {
            assert!((v - 0.25).abs() < 1e-3);
        }
    }

    #[test]
    fn hohe_frequenzen_werden_gedaempft() {
        // 12 kHz liegen über der neuen Nyquist-Grenze von 8 kHz.
        let aus = resample(&sinus(48_000, 12_000.0, 0.2), 48_000, 16_000);
        let rms = (aus.iter().map(|v| v * v).sum::<f32>() / aus.len() as f32).sqrt();
        assert!(rms < 0.05, "{rms}");
    }

    #[test]
    fn pegel_skala() {
        assert_eq!(pegel(&[]), 0.0);
        assert_eq!(pegel(&[0.0; 100]), 0.0);
        assert!(pegel(&[0.5; 100]) > 0.85);
    }
}
