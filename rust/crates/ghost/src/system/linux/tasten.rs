//! Sprechtaste, Esc und Mausbewegung direkt von den Geräten (evdev), denn der
//! Desktop meldet einzelne Zusatztasten nicht. Es wird nur gelesen, nie
//! abgefangen. Was Ghost über das Portal tippt, taucht hier nicht auf.
//! Übernommen aus Tonfeder.

use std::os::fd::AsRawFd;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use evdev::{AbsoluteAxisType, Device, InputEventKind, Key, RelativeAxisType};
use ghost_stimme::ptt::Ereignis;

use crate::modell::Sprechtaste;

/// So lange gilt eine gehaltene Taste ohne Wiederholung noch als gehalten.
const HALTEN_OHNE_WIEDERHOLUNG_MS: u64 = 2_000;
/// Ein Trackpad zählt feiner als eine Maus.
const TRACKPAD: f64 = 0.15;

const ZUSATZTASTEN: [Key; 8] = [
    Key::KEY_LEFTCTRL,
    Key::KEY_RIGHTCTRL,
    Key::KEY_LEFTALT,
    Key::KEY_RIGHTALT,
    Key::KEY_LEFTMETA,
    Key::KEY_RIGHTMETA,
    Key::KEY_LEFTSHIFT,
    Key::KEY_RIGHTSHIFT,
];

fn eigene_taste(t: Sprechtaste) -> Key {
    match t {
        Sprechtaste::WahlRechts => Key::KEY_RIGHTALT,
        Sprechtaste::BefehlRechts => Key::KEY_RIGHTMETA,
        Sprechtaste::ControlRechts | Sprechtaste::Fn => Key::KEY_RIGHTCTRL,
    }
}

/// Reine Auswertung der Tastenereignisse.
struct Auswerter {
    eigene: Key,
    unten: bool,
    zuletzt_ms: u64,
    andere: Vec<Key>,
}

impl Auswerter {
    fn neu(t: Sprechtaste) -> Self {
        Self {
            eigene: eigene_taste(t),
            unten: false,
            zuletzt_ms: 0,
            andere: Vec::new(),
        }
    }

    /// `wert`: 0 oben, 1 unten, 2 Wiederholung.
    fn melden(&mut self, taste: Key, wert: i32, ms: u64) -> Option<Ereignis> {
        if taste == self.eigene {
            if wert != 0 {
                self.zuletzt_ms = ms;
            }
            if wert == 2 {
                return None;
            }
            self.unten = wert == 1;
            return Some(Ereignis::Taste {
                unten: self.unten,
                andere: self.unten && !self.andere.is_empty(),
                ms,
            });
        }
        let zusatz = ZUSATZTASTEN.contains(&taste);
        if zusatz {
            self.andere.retain(|t| *t != taste);
            if wert != 0 {
                self.andere.push(taste);
            }
        }
        // Mausknöpfe sind keine Tasten.
        if wert != 1 || (0x100..0x160).contains(&taste.code()) {
            return None;
        }
        let escape = taste == Key::KEY_ESC;
        if self.unten && zusatz {
            Some(Ereignis::Modifikator)
        } else {
            (self.unten || escape).then_some(Ereignis::Tastendruck { escape })
        }
    }

    fn gehalten(&self, jetzt_ms: u64) -> bool {
        self.unten && jetzt_ms.saturating_sub(self.zuletzt_ms) <= HALTEN_OHNE_WIEDERHOLUNG_MS
    }
}

fn geraete() -> Vec<Device> {
    evdev::enumerate()
        .map(|(_, g)| g)
        .filter(|g| g.supported_keys().is_some())
        .collect()
}

fn ist_tastatur(g: &Device) -> bool {
    g.supported_keys()
        .is_some_and(|k| k.contains(Key::KEY_ESC) && k.contains(Key::KEY_A))
}

/// Lässt sich eine Tastatur lesen? Ein Nein wird alle paar Sekunden neu
/// geprüft, ein Ja bleibt.
pub fn freigabe() -> bool {
    static STAND: Mutex<Option<(bool, Instant)>> = Mutex::new(None);
    let Ok(mut stand) = STAND.lock() else {
        return false;
    };
    match *stand {
        Some((true, _)) => true,
        Some((false, wann)) if wann.elapsed() < Duration::from_secs(3) => false,
        _ => {
            let ja = geraete().iter().any(ist_tastatur);
            *stand = Some((ja, Instant::now()));
            ja
        }
    }
}

/// Der aufsummierte Weg der echten Maus; `None`, solange niemand liest.
static WEG: Mutex<Option<(f64, f64)>> = Mutex::new(None);

pub fn mausweg() -> Option<(f64, f64)> {
    *WEG.lock().ok()?
}

fn bewegt(dx: f64, dy: f64) {
    if let Ok(mut weg) = WEG.lock() {
        let (x, y) = weg.unwrap_or_default();
        *weg = Some((x + dx, y + dy));
    }
}

/// Letzter Ort des Fingers auf einem Trackpad.
#[derive(Default)]
struct Finger {
    x: Option<i32>,
    y: Option<i32>,
}

impl Finger {
    fn lesen(&mut self, art: InputEventKind, wert: i32) {
        match art {
            InputEventKind::Key(Key::BTN_TOUCH) => *self = Self::default(),
            InputEventKind::AbsAxis(AbsoluteAxisType::ABS_X) => {
                if let Some(alt) = self.x.replace(wert) {
                    bewegt(f64::from(wert - alt) * TRACKPAD, 0.0);
                }
            }
            InputEventKind::AbsAxis(AbsoluteAxisType::ABS_Y) => {
                if let Some(alt) = self.y.replace(wert) {
                    bewegt(0.0, f64::from(wert - alt) * TRACKPAD);
                }
            }
            _ => {}
        }
    }
}

pub struct Tasten {
    auswerter: Arc<Mutex<Auswerter>>,
    start: Instant,
    ende: Arc<AtomicBool>,
}

impl Tasten {
    pub fn starten(
        taste: Sprechtaste,
        ziel: Sender<Ereignis>,
        wecken: Arc<dyn Fn() + Send + Sync>,
    ) -> Option<Self> {
        if !freigabe() {
            return None;
        }
        let t = Self {
            auswerter: Arc::new(Mutex::new(Auswerter::neu(taste))),
            start: Instant::now(),
            ende: Arc::default(),
        };
        let (auswerter, start, ende) = (t.auswerter.clone(), t.start, t.ende.clone());
        bewegt(0.0, 0.0);
        std::thread::Builder::new()
            .name("tasten".into())
            .spawn(move || {
                lesen(&ende, &mut |taste, wert| {
                    let ms = start.elapsed().as_millis() as u64;
                    let e = auswerter
                        .lock()
                        .ok()
                        .and_then(|mut a| a.melden(taste, wert, ms));
                    if let Some(e) = e {
                        let _ = ziel.send(e);
                        wecken();
                    }
                })
            })
            .ok()?;
        Some(t)
    }

    pub fn unten(&self) -> bool {
        let ms = self.start.elapsed().as_millis() as u64;
        self.auswerter.lock().is_ok_and(|a| a.gehalten(ms))
    }
}

impl Drop for Tasten {
    fn drop(&mut self) {
        self.ende.store(true, Ordering::SeqCst);
    }
}

fn oeffnen() -> Vec<(Device, Finger)> {
    let geraete = geraete();
    for g in &geraete {
        let fd = g.as_raw_fd();
        // SAFETY: gültiger Griff; `poll` übernimmt das Warten.
        unsafe {
            let alt = libc::fcntl(fd, libc::F_GETFL);
            libc::fcntl(fd, libc::F_SETFL, alt | libc::O_NONBLOCK);
        }
    }
    geraete
        .into_iter()
        .map(|g| (g, Finger::default()))
        .collect()
}

fn anzahl() -> usize {
    std::fs::read_dir("/dev/input").map_or(0, |d| d.count())
}

fn lesen(ende: &AtomicBool, taste: &mut dyn FnMut(Key, i32)) {
    let mut stand = anzahl();
    let mut offen = oeffnen();
    while !ende.load(Ordering::SeqCst) {
        let mut fds: Vec<libc::pollfd> = offen
            .iter()
            .map(|(g, _)| libc::pollfd {
                fd: g.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            })
            .collect();
        // SAFETY: gültiger Puffer mit passender Länge.
        let bereit = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, 400) };
        // Neu angesteckt oder abgezogen?
        let abgezogen = fds
            .iter()
            .any(|f| f.revents & (libc::POLLERR | libc::POLLHUP) != 0);
        if abgezogen || (bereit == 0 && anzahl() != stand) {
            std::thread::sleep(Duration::from_millis(300));
            stand = anzahl();
            offen = oeffnen();
            continue;
        }
        for ((g, finger), f) in offen.iter_mut().zip(&fds) {
            if f.revents & libc::POLLIN == 0 {
                continue;
            }
            let Ok(ereignisse) = g.fetch_events() else {
                continue;
            };
            for e in ereignisse {
                finger.lesen(e.kind(), e.value());
                match e.kind() {
                    InputEventKind::Key(k) => taste(k, e.value()),
                    InputEventKind::RelAxis(RelativeAxisType::REL_X) => {
                        bewegt(f64::from(e.value()), 0.0)
                    }
                    InputEventKind::RelAxis(RelativeAxisType::REL_Y) => {
                        bewegt(0.0, f64::from(e.value()))
                    }
                    _ => {}
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn die_sprechtaste_meldet_sich_und_haelt() {
        let mut a = Auswerter::neu(Sprechtaste::ControlRechts);
        let k = Key::KEY_RIGHTCTRL;
        assert_eq!(
            a.melden(k, 1, 0),
            Some(Ereignis::Taste {
                unten: true,
                andere: false,
                ms: 0
            })
        );
        assert_eq!(a.melden(k, 2, 1500), None);
        assert!(a.gehalten(3000));
        assert!(!a.gehalten(4000));
        assert!(matches!(
            a.melden(k, 0, 3100),
            Some(Ereignis::Taste { unten: false, .. })
        ));
    }

    #[test]
    fn kuerzel_und_esc_werden_gemeldet() {
        let mut a = Auswerter::neu(Sprechtaste::ControlRechts);
        // Esc zählt auch ohne Sprechtaste: zweimal hält Ghost an.
        assert_eq!(
            a.melden(Key::KEY_ESC, 1, 0),
            Some(Ereignis::Tastendruck { escape: true })
        );
        assert_eq!(a.melden(Key::KEY_A, 1, 0), None);
        a.melden(Key::KEY_RIGHTCTRL, 1, 0);
        assert_eq!(
            a.melden(Key::KEY_C, 1, 5),
            Some(Ereignis::Tastendruck { escape: false })
        );
        assert_eq!(
            a.melden(Key::KEY_LEFTALT, 1, 6),
            Some(Ereignis::Modifikator)
        );
        // Ein Mausklick beim Sprechen ist kein Kürzel.
        assert_eq!(a.melden(Key::BTN_LEFT, 1, 7), None);
    }

    #[test]
    fn mit_gehaltener_umschalttaste_ist_es_ein_kuerzel() {
        let mut a = Auswerter::neu(Sprechtaste::ControlRechts);
        a.melden(Key::KEY_LEFTSHIFT, 1, 0);
        assert!(matches!(
            a.melden(Key::KEY_RIGHTCTRL, 1, 1),
            Some(Ereignis::Taste { andere: true, .. })
        ));
    }
}
