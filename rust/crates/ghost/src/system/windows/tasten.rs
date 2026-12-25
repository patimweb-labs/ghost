//! Sprechtaste und Esc in allen Programmen über einen Tastaturhaken. Der Haken
//! reicht nur weiter: Braucht er zu lange, entfernt Windows ihn still.
//! Nach Tonfeder.

use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use ghost_stimme::ptt::Ereignis;
use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;

use crate::modell::Sprechtaste;

/// Beim Halten wiederholt die Tastatur. Bleibt das so lange aus, ging das
/// Loslassen verloren.
const HALTEN_OHNE_WIEDERHOLUNG_MS: u64 = 2_000;
/// So oft wird der Haken neu gesetzt, falls Windows ihn entfernt hat.
const ERNEUERN_MS: u32 = 30_000;

struct Kontext {
    taste: VIRTUAL_KEY,
    ziel: Sender<Ereignis>,
    start: Instant,
    unten: AtomicBool,
    zuletzt_ms: AtomicU64,
}

static KONTEXT: Mutex<Option<Arc<Kontext>>> = Mutex::new(None);

fn unten(t: VIRTUAL_KEY) -> bool {
    // SAFETY: reine Abfrage.
    unsafe { GetAsyncKeyState(t.0.into()) as u16 & 0x8000 != 0 }
}

const ZUSATZTASTEN: [VIRTUAL_KEY; 8] = [
    VK_LSHIFT,
    VK_RSHIFT,
    VK_LCONTROL,
    VK_RCONTROL,
    VK_LMENU,
    VK_RMENU,
    VK_LWIN,
    VK_RWIN,
];

/// `true` heißt: verschlucken.
fn behandeln(k: &Kontext, taste: VIRTUAL_KEY, runter: bool) -> bool {
    let ms = k.start.elapsed().as_millis() as u64;
    let gehalten = k.unten.load(Ordering::SeqCst);
    if taste == k.taste {
        if runter {
            k.zuletzt_ms.store(ms, Ordering::SeqCst);
        }
        if runter != gehalten {
            k.unten.store(runter, Ordering::SeqCst);
            let andere = runter && ZUSATZTASTEN.iter().any(|t| *t != taste && unten(*t));
            let _ = k.ziel.send(Ereignis::Taste {
                unten: runter,
                andere,
                ms,
            });
        }
        // Die Windows-Taste öffnete sonst beim Loslassen das Startmenü.
        return taste == VK_RWIN;
    }
    if runter {
        let escape = taste == VK_ESCAPE;
        if gehalten && ZUSATZTASTEN.contains(&taste) {
            let _ = k.ziel.send(Ereignis::Modifikator);
        } else if gehalten || escape {
            let _ = k.ziel.send(Ereignis::Tastendruck { escape });
        }
    }
    false
}

unsafe extern "system" fn haken(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        // SAFETY: `l` zeigt für die Dauer des Aufrufs auf ein Ereignis.
        let info = unsafe { &*(l.0 as *const KBDLLHOOKSTRUCT) };
        // Was Ghost selbst tippt, ist kein Befehl an Ghost.
        if info.dwExtraInfo != super::EIGENE {
            let runter = !info.flags.contains(LLKHF_UP);
            let kontext = KONTEXT.lock().ok().and_then(|k| k.clone());
            if kontext.is_some_and(|k| behandeln(&k, VIRTUAL_KEY(info.vkCode as u16), runter)) {
                return LRESULT(1);
            }
        }
    }
    // SAFETY: Das Ereignis geht unverändert weiter.
    unsafe { CallNextHookEx(None, code, w, l) }
}

fn setzen() -> Option<HHOOK> {
    // SAFETY: Der Rückruf hat die verlangte Form und lebt so lange wie Ghost.
    unsafe {
        let ich = GetModuleHandleW(None).ok()?;
        SetWindowsHookExW(WH_KEYBOARD_LL, Some(haken), Some(ich.into()), 0).ok()
    }
}

pub struct Tasten {
    kontext: Arc<Kontext>,
    faden: Arc<AtomicU32>,
}

impl Tasten {
    pub fn starten(
        taste: Sprechtaste,
        ziel: Sender<Ereignis>,
        wecken: Arc<dyn Fn() + Send + Sync>,
    ) -> Option<Self> {
        // Das Wecken wartet manchmal auf das Fenster und darf den Haken nicht
        // aufhalten: Ein eigener Faden reicht weiter.
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            while let Ok(e) = rx.recv() {
                if ziel.send(e).is_err() {
                    break;
                }
                wecken();
            }
        });
        let kontext = Arc::new(Kontext {
            taste: match taste {
                Sprechtaste::BefehlRechts => VK_RWIN,
                _ => VK_RCONTROL,
            },
            ziel: tx,
            start: Instant::now(),
            unten: AtomicBool::new(false),
            zuletzt_ms: AtomicU64::new(0),
        });
        *KONTEXT.lock().ok()? = Some(kontext.clone());
        let faden = Arc::new(AtomicU32::new(0));
        let nr = faden.clone();
        let (bereit, warten) = channel();
        std::thread::Builder::new()
            .name("tasten".into())
            .spawn(move || schleife(&nr, &bereit))
            .ok()?;
        warten.recv().ok()?.then_some(Self { kontext, faden })
    }

    /// Nicht über Windows gefragt: Verschlucktes bleibt dort „oben“.
    pub fn unten(&self) -> bool {
        let k = &self.kontext;
        let jetzt = k.start.elapsed().as_millis() as u64;
        k.unten.load(Ordering::SeqCst)
            && jetzt.saturating_sub(k.zuletzt_ms.load(Ordering::SeqCst))
                <= HALTEN_OHNE_WIEDERHOLUNG_MS
    }
}

fn schleife(nr: &AtomicU32, bereit: &Sender<bool>) {
    let mut m = MSG::default();
    // SAFETY: Haken und Zeitgeber gehören diesem Faden und werden hier wieder
    // entfernt; PeekMessage legt die Warteschlange an, bevor jemand sie nutzt.
    unsafe {
        let _ = PeekMessageW(&mut m, None, 0, 0, PM_NOREMOVE);
        nr.store(GetCurrentThreadId(), Ordering::SeqCst);
        let mut griff = setzen();
        let _ = bereit.send(griff.is_some());
        let uhr = SetTimer(None, 0, ERNEUERN_MS, None);
        while GetMessageW(&mut m, None, 0, 0).0 > 0 {
            if m.message == WM_TIMER {
                // Erst der neue, dann der alte weg: keine Lücke.
                if let Some(neu) = setzen() {
                    if let Some(alt) = griff.replace(neu) {
                        let _ = UnhookWindowsHookEx(alt);
                    }
                }
            }
        }
        let _ = KillTimer(None, uhr);
        if let Some(g) = griff {
            let _ = UnhookWindowsHookEx(g);
        }
    }
}

impl Drop for Tasten {
    fn drop(&mut self) {
        if let Ok(mut k) = KONTEXT.lock() {
            if k.as_ref().is_some_and(|k| Arc::ptr_eq(k, &self.kontext)) {
                *k = None;
            }
        }
        // SAFETY: Die Warteschlange gibt es, seit `starten` zurückkam.
        let _ = unsafe {
            PostThreadMessageW(
                self.faden.load(Ordering::SeqCst),
                WM_QUIT,
                WPARAM(0),
                LPARAM(0),
            )
        };
    }
}
