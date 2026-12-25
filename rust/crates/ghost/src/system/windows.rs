//! Windows: Eingabe über SendInput, Bild über GDI, Bedienelemente über UI
//! Automation, der Schlüssel in der Anmeldeinformationsverwaltung.

use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::mpsc::channel;
use std::time::Duration;

use ghost_oberflaeche::egui;
use windows::core::{w, BOOL, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{
    CloseHandle, GetLastError, COLORREF, ERROR_ALREADY_EXISTS, HANDLE, HWND, LPARAM, POINT, RECT,
};
use windows::Win32::Graphics::Dwm::{
    DwmGetWindowAttribute, DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_CLOAKED,
    DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows::Win32::Graphics::Gdi::{
    BitBlt, CreateCompatibleBitmap, CreateCompatibleDC, DeleteDC, DeleteObject, GetDC, GetDIBits,
    GetMonitorInfoW, MonitorFromPoint, ReleaseDC, SelectObject, BITMAPINFO, BITMAPINFOHEADER,
    BI_RGB, CAPTUREBLT, DIB_RGB_COLORS, HMONITOR, MONITORINFO, MONITOR_DEFAULTTOPRIMARY, SRCCOPY,
};
use windows::Win32::Security::Credentials::{
    CredFree, CredReadW, CredWriteW, CREDENTIALW, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC,
};
use windows::Win32::System::Console::{AttachConsole, ATTACH_PARENT_PROCESS};
use windows::Win32::System::StationsAndDesktops::{
    CloseDesktop, GetUserObjectInformationW, OpenInputDesktop, DESKTOP_CONTROL_FLAGS,
    DESKTOP_READOBJECTS, UOI_NAME,
};
use windows::Win32::System::Threading::{
    CreateMutexW, OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
    PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumChildWindows, EnumWindows, FindWindowW, GetCursorPos, GetForegroundWindow, GetShellWindow,
    GetWindowLongW, GetWindowThreadProcessId, IsIconic, IsWindowVisible, SetForegroundWindow,
    GWL_EXSTYLE, SW_SHOWNORMAL, WINDOW_EX_STYLE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
};

use super::kombi::{self, Haupt};
use super::{Element, Texte};
use crate::modell::Sprechtaste;

mod buehne;
mod elemente;
mod tasten;

pub use buehne::buehne_nativ;
pub use tasten::Tasten;

pub const TEXTE: Texte = Texte {
    system: "Windows",
    rechner: "auf diesem PC",
    freigaben: "FREIGABEN VON WINDOWS",
    bedienen: (
        "Maus, Tastatur und Sprechtaste",
        "Programme, die als Administrator laufen, kann Ghost nicht bedienen.",
    ),
    bildschirm: ("Bildschirm", "Sehen, was zu tun ist"),
    mikrofon: (
        "Mikrofon",
        "Zuhören, solange du die Taste hältst. Windows erlaubt es unter Datenschutz › Mikrofon.",
    ),
    bedienen_fehlt: "Windows lässt Ghost Maus und Tastatur nicht bedienen.",
    bildschirm_fehlt: "Windows lässt Ghost den Bildschirm nicht sehen.",
    neustart: false,
    schluesselort: "Liegt in der Anmeldeinformationsverwaltung von Windows.",
    sperrliste: "Namen der Programmdateien, mit Komma getrennt.",
    stimme_startet: "Das Modell wird geladen …",
    bedient: "einen Windows-PC",
    beispieltaste: "ctrl+s",
    programme_oeffnen: "win, warten (600), tippen, warten (900), return",
};

pub const SPERRLISTE: &[&str] = &[
    "keepass",
    "1password",
    "bitwarden",
    "credentialuibroker",
    "consent.exe",
    "lockapp",
    "tonfeder",
];

/// Die Tasten zum Sprechen, die erste ist voreingestellt. AltGr fehlt mit
/// Absicht: Windows erfindet dazu eine linke Strg-Taste.
pub const SPRECHTASTEN: &[(Sprechtaste, &str)] = &[
    (Sprechtaste::ControlRechts, "Rechte Strg-Taste"),
    (Sprechtaste::BefehlRechts, "Rechte Windows-Taste"),
];

pub const ENTF_IST_HEIKEL: bool = true;

/// Daran erkennt der Tastaturhaken, was Ghost selbst drückt.
const EIGENE: usize = 0x4748_4F53;

/// Hält den benannten Mutex, solange Ghost läuft.
pub fn einzige_instanz() -> bool {
    // SAFETY: Name ist konstant; der Griff bleibt bis zum Prozessende offen.
    unsafe {
        let m = CreateMutexW(None, false, w!("de.weppelmann.ghost"));
        m.is_err() || GetLastError() != ERROR_ALREADY_EXISTS
    }
}

/// Aus einer Konsole gestartet, schreibt Ghost auch dorthin.
pub fn konsole() {
    // SAFETY: ohne Konsole beim Elternprozess passiert nichts.
    let _ = unsafe { AttachConsole(ATTACH_PARENT_PROCESS) };
}

// MARK: Freigaben

pub fn bedienungshilfen() -> bool {
    true
}
pub fn bedienungshilfen_anfragen() {}
pub fn bildschirm_erlaubt() -> bool {
    true
}
pub fn bildschirm_anfragen() {}

/// Ob das Mikrofon geht, zeigt sich erst beim Öffnen.
pub fn mikrofon_erlaubt() -> bool {
    true
}

pub fn mikrofon_anfragen() {
    // SAFETY: konstante Zeichenketten.
    unsafe {
        ShellExecuteW(
            None,
            w!("open"),
            w!("ms-settings:privacy-microphone"),
            PCWSTR::null(),
            PCWSTR::null(),
            SW_SHOWNORMAL,
        )
    };
}

pub fn neu_starten() -> bool {
    false
}

// MARK: Schlüssel

const ZIEL: PCWSTR = w!("de.weppelmann.ghost/modell-schluessel");

pub fn schluessel_laden() -> Option<String> {
    let mut eintrag: *mut CREDENTIALW = std::ptr::null_mut();
    // SAFETY: Bei Erfolg zeigt `eintrag` auf einen Eintrag, den CredFree freigibt.
    unsafe {
        CredReadW(ZIEL, CRED_TYPE_GENERIC, None, &mut eintrag).ok()?;
        let e = &*eintrag;
        let roh = if e.CredentialBlob.is_null() {
            Vec::new()
        } else {
            std::slice::from_raw_parts(e.CredentialBlob, e.CredentialBlobSize as usize).to_vec()
        };
        CredFree(eintrag.cast());
        String::from_utf8(roh).ok()
    }
}

pub fn schluessel_sichern(schluessel: &str) -> Result<(), String> {
    let mut roh = schluessel.as_bytes().to_vec();
    let eintrag = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: PWSTR(ZIEL.0.cast_mut()),
        CredentialBlobSize: roh.len() as u32,
        CredentialBlob: roh.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        ..Default::default()
    };
    // SAFETY: alle Zeiger leben bis zum Ende des Aufrufs, Windows kopiert.
    unsafe { CredWriteW(&eintrag, 0) }
        .map_err(|e| format!("Windows nimmt den Schlüssel nicht an: {}", e.message()))
}

// MARK: Fenster

pub fn im_dock(_zeigen: bool) {}
pub fn nach_vorn_selbst() {}

/// Manche Treiber und virtuelle Maschinen bieten keine Mehrfachabtastung;
/// egui glättet seine Kanten ohnehin selbst.
pub fn leise_starten(optionen: &mut eframe::NativeOptions) {
    optionen.multisampling = 0;
}
pub fn buehne_einrichten() {}

/// Mausdurchlässige Fenster von winit zeigt Windows gar nicht an. Die Bühne
/// zeichnet Ghost deshalb selbst (`buehne`); die Karte bleibt anklickbar.
pub fn buehnenfenster(b: egui::ViewportBuilder, _durchlaessig: bool) -> egui::ViewportBuilder {
    b
}

pub fn titelleiste_faerben(titel: &str, dunkel: bool, [r, g, b]: [u8; 3]) {
    let titel = HSTRING::from(titel);
    // SAFETY: Attribute mit passender Größe; ältere Fassungen lehnen nur ab.
    unsafe {
        let Ok(fenster) = FindWindowW(PCWSTR::null(), &titel) else {
            return;
        };
        let dunkel = BOOL::from(dunkel);
        let farbe = COLORREF(u32::from_le_bytes([r, g, b, 0]));
        let _ = DwmSetWindowAttribute(
            fenster,
            DWMWA_USE_IMMERSIVE_DARK_MODE,
            (&raw const dunkel).cast(),
            size_of::<BOOL>() as u32,
        );
        let _ = DwmSetWindowAttribute(
            fenster,
            DWMWA_CAPTION_COLOR,
            (&raw const farbe).cast(),
            size_of::<COLORREF>() as u32,
        );
    }
}

fn prozess(fenster: HWND) -> u32 {
    let mut pid = 0;
    // SAFETY: reine Abfrage.
    unsafe { GetWindowThreadProcessId(fenster, Some(&mut pid)) };
    pid
}

/// Das zuletzt fremde Fenster vorn, für `nach_vorn`.
static ZULETZT: AtomicIsize = AtomicIsize::new(0);

pub fn vordergrund_pid() -> Option<i32> {
    // SAFETY: reine Abfrage.
    let fenster = unsafe { GetForegroundWindow() };
    let pid = prozess(fenster);
    (pid != 0 && pid != std::process::id()).then(|| {
        ZULETZT.store(fenster.0 as isize, Ordering::SeqCst);
        pid as i32
    })
}

pub fn nach_vorn(pid: i32) {
    let fenster = HWND(ZULETZT.load(Ordering::SeqCst) as *mut _);
    if prozess(fenster) == pid as u32 {
        // SAFETY: Ein inzwischen geschlossenes Fenster wird nur abgelehnt.
        let _ = unsafe { SetForegroundWindow(fenster) };
    }
}

/// Das oberste sichtbare Fenster eines anderen Programms.
fn naechstes_fenster() -> Option<HWND> {
    unsafe extern "system" fn pruefen(h: HWND, l: LPARAM) -> BOOL {
        // SAFETY: `l` zeigt auf `gefunden` unten; der Rest sind Abfragen.
        unsafe {
            let stil = WINDOW_EX_STYLE(GetWindowLongW(h, GWL_EXSTYLE) as u32);
            let mut verhuellt = 0u32;
            // Store-Apps im Hintergrund gelten als sichtbar, sind aber verhüllt.
            let _ = DwmGetWindowAttribute(
                h,
                DWMWA_CLOAKED,
                (&raw mut verhuellt).cast(),
                size_of::<u32>() as u32,
            );
            let passt = IsWindowVisible(h).as_bool()
                && !IsIconic(h).as_bool()
                && verhuellt == 0
                && !stil.contains(WS_EX_TOOLWINDOW)
                && !stil.contains(WS_EX_NOACTIVATE)
                && prozess(h) != std::process::id();
            if passt {
                *(l.0 as *mut HWND) = h;
            }
            BOOL::from(!passt)
        }
    }
    let mut gefunden = HWND::default();
    // SAFETY: `gefunden` lebt während der Aufzählung (von oben nach unten).
    unsafe {
        let _ = EnumWindows(Some(pruefen), LPARAM((&raw mut gefunden) as isize));
    }
    (!gefunden.is_invalid()).then_some(gefunden)
}

/// Liegt Ghost selbst vorn, holt er das Programm dahinter vor.
pub fn platz_machen() -> Result<(), String> {
    for _ in 0..12 {
        // SAFETY: reine Abfrage.
        let vorn = unsafe { GetForegroundWindow() };
        if !vorn.is_invalid() && prozess(vorn) != std::process::id() {
            return Ok(());
        }
        // Ohne anderes Fenster bleibt der leere Desktop.
        // SAFETY: Ein inzwischen geschlossenes Fenster wird nur abgelehnt.
        unsafe {
            let ziel = naechstes_fenster().unwrap_or_else(|| GetShellWindow());
            let _ = SetForegroundWindow(ziel);
        }
        std::thread::sleep(Duration::from_millis(80));
    }
    Err(super::SELBST_VORN.into())
}

fn programmdatei(pid: u32) -> Option<String> {
    let mut puffer = [0u16; 1024];
    let mut laenge = puffer.len() as u32;
    // SAFETY: Puffer und Länge passen zusammen; der Griff wird geschlossen.
    unsafe {
        let p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let r = QueryFullProcessImageNameW(
            p,
            PROCESS_NAME_WIN32,
            PWSTR(puffer.as_mut_ptr()),
            &mut laenge,
        );
        let _ = CloseHandle(p);
        r.ok()?;
    }
    let pfad = String::from_utf16_lossy(&puffer[..laenge as usize]);
    pfad.rsplit('\\').next().map(str::to_lowercase)
}

/// Store-Apps stecken in einem fremden Rahmen; gesucht ist der Inhalt.
fn inhalt_des_rahmens(fenster: HWND, rahmen: u32) -> u32 {
    unsafe extern "system" fn kind(h: HWND, l: LPARAM) -> BOOL {
        // SAFETY: `l` zeigt auf das Paar unten, solange aufgezählt wird.
        let (rahmen, gefunden) = unsafe { &mut *(l.0 as *mut (u32, u32)) };
        let pid = prozess(h);
        if pid != 0 && pid != *rahmen {
            *gefunden = pid;
        }
        BOOL::from(*gefunden == 0)
    }
    let mut paar = (rahmen, 0u32);
    // SAFETY: `paar` lebt während der Aufzählung.
    unsafe {
        let _ = EnumChildWindows(Some(fenster), Some(kind), LPARAM((&raw mut paar) as isize));
    }
    if paar.1 == 0 {
        rahmen
    } else {
        paar.1
    }
}

/// Programmdatei des Fensters vorn, klein geschrieben.
pub fn vordergrund_app() -> Result<Option<String>, String> {
    // SAFETY: reine Abfrage.
    let fenster = unsafe { GetForegroundWindow() };
    if fenster.is_invalid() {
        return Ok(None);
    }
    let pid = prozess(fenster);
    let mut name = programmdatei(pid);
    if name.as_deref() == Some("applicationframehost.exe") {
        name = programmdatei(inhalt_des_rahmens(fenster, pid));
    }
    name.map(Some)
        .ok_or_else(|| "Windows verrät nicht, welches Programm vorn ist.".into())
}

pub fn elemente(hoechstens: usize) -> Vec<Element> {
    // Ein hängendes Programm darf Ghost nicht aufhalten: Die Abfrage läuft für
    // sich, und solange eine hängt, beginnt keine zweite.
    static LAEUFT: AtomicBool = AtomicBool::new(false);
    // SAFETY: reine Abfrage.
    let fenster = unsafe { GetForegroundWindow() }.0 as isize;
    let Some((breite, hoehe)) = bildschirm_punkte() else {
        return Vec::new();
    };
    if vordergrund_pid().is_none() || LAEUFT.swap(true, Ordering::SeqCst) {
        return Vec::new();
    }
    let massstab = massstab();
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        let liste = elemente::lesen(HWND(fenster as *mut _)).unwrap_or_default();
        LAEUFT.store(false, Ordering::SeqCst);
        let _ = tx.send(liste);
    });
    rx.recv_timeout(Duration::from_millis(900))
        .unwrap_or_default()
        .into_iter()
        .map(|mut e| {
            e.mitte = (e.mitte.0 / massstab, e.mitte.1 / massstab);
            e
        })
        .filter(|e| (0.0..breite).contains(&e.mitte.0) && (0.0..hoehe).contains(&e.mitte.1))
        .take(hoechstens)
        .collect()
}

/// Bei gesperrtem Bildschirm oder Rückfrage der Benutzerkontensteuerung gehört
/// die Eingabe einem anderen Desktop.
pub fn gesperrt() -> bool {
    let mut name = [0u16; 64];
    // SAFETY: Puffer mit passender Größe; der Griff wird geschlossen.
    let gelesen = unsafe {
        let Ok(d) = OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS) else {
            return true;
        };
        let r = GetUserObjectInformationW(
            HANDLE(d.0),
            UOI_NAME,
            Some(name.as_mut_ptr().cast()),
            size_of_val(&name) as u32,
            None,
        );
        let _ = CloseDesktop(d);
        r.is_ok()
    };
    let ende = name.iter().position(|c| *c == 0).unwrap_or(name.len());
    !gelesen || !String::from_utf16_lossy(&name[..ende]).eq_ignore_ascii_case("default")
}

// MARK: Bildschirm

fn hauptbildschirm() -> HMONITOR {
    // SAFETY: reine Abfrage.
    unsafe { MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY) }
}

/// Pixel je logischem Punkt.
fn massstab() -> f64 {
    let (mut x, mut y) = (96, 96);
    // SAFETY: beide Zeiger sind gültig.
    let _ = unsafe { GetDpiForMonitor(hauptbildschirm(), MDT_EFFECTIVE_DPI, &mut x, &mut y) };
    f64::from(x.max(48)) / 96.0
}

/// Größe des Hauptbildschirms in Pixeln; sein Ursprung ist immer 0, 0.
fn pixel() -> Option<(i32, i32)> {
    let mut i = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: `cbSize` ist gesetzt.
    unsafe { GetMonitorInfoW(hauptbildschirm(), &mut i) }
        .as_bool()
        .then(|| {
            let RECT {
                left,
                top,
                right,
                bottom,
            } = i.rcMonitor;
            (right - left, bottom - top)
        })
}

pub fn schirm() -> Option<(f64, f64, f64, f64)> {
    let (b, h) = pixel()?;
    let m = massstab();
    Some((0.0, 0.0, f64::from(b) / m, f64::from(h) / m))
}

pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    schirm().map(|(_, _, b, h)| (b, h))
}

pub fn bildschirmfoto() -> Result<image::RgbImage, String> {
    let (b, h) = pixel().ok_or("Kein Bildschirm gefunden.")?;
    let mut roh = vec![0u8; b as usize * h as usize * 4];
    let mut info = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: b,
            // Negativ: Zeilen von oben nach unten.
            biHeight: -h,
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    // SAFETY: Jeder Griff wird genau einmal freigegeben; `roh` fasst b·h Pixel.
    let geklappt = unsafe {
        let schirm = GetDC(None);
        let dc = CreateCompatibleDC(Some(schirm));
        let bild = CreateCompatibleBitmap(schirm, b, h);
        let alt = SelectObject(dc, bild.into());
        let kopiert = BitBlt(dc, 0, 0, b, h, Some(schirm), 0, 0, SRCCOPY | CAPTUREBLT);
        SelectObject(dc, alt);
        let zeilen = GetDIBits(
            dc,
            bild,
            0,
            h as u32,
            Some(roh.as_mut_ptr().cast()),
            &mut info,
            DIB_RGB_COLORS,
        );
        let _ = DeleteObject(bild.into());
        let _ = DeleteDC(dc);
        ReleaseDC(None, schirm);
        kopiert.is_ok() && zeilen == h
    };
    if !geklappt {
        return Err("Windows gibt kein Bild vom Bildschirm heraus.".into());
    }
    let rgb = roh
        .as_chunks::<4>()
        .0
        .iter()
        .flat_map(|p| [p[2], p[1], p[0]])
        .collect();
    image::RgbImage::from_raw(b as u32, h as u32, rgb).ok_or_else(|| "Bild unvollständig".into())
}

// MARK: Eingabe

const ABGELEHNT: &str =
    "Windows nimmt die Eingabe nicht an. Läuft das Programm vorn als Administrator?";

fn senden(eingaben: &[INPUT]) -> Result<(), String> {
    // SAFETY: gültige Strukturen, Größe wie verlangt.
    let n = unsafe { SendInput(eingaben, size_of::<INPUT>() as i32) };
    if n as usize == eingaben.len() {
        Ok(())
    } else {
        Err(ABGELEHNT.into())
    }
}

fn maus(flags: MOUSE_EVENT_FLAGS, dx: i32, dy: i32, daten: i32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx,
                dy,
                mouseData: daten as u32,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: EIGENE,
            },
        },
    }
}

pub fn maus_ort() -> Option<(f64, f64)> {
    let mut p = POINT::default();
    // SAFETY: gültiger Zeiger.
    unsafe { GetCursorPos(&mut p) }.ok()?;
    let m = massstab();
    Some((f64::from(p.x) / m, f64::from(p.y) / m))
}

fn bewegen(x: f64, y: f64) -> Result<(), String> {
    let (b, h) = pixel().ok_or("Kein Bildschirm gefunden.")?;
    let m = massstab();
    // Der Hauptbildschirm hat 65536 Stufen je Achse; gezielt wird auf die
    // Mitte des Pixels.
    let stufe = |punkt: f64, ganz: i32| {
        let pixel = (punkt * m).floor().clamp(0.0, f64::from(ganz - 1));
        ((pixel + 0.5) * 65536.0 / f64::from(ganz)) as i32
    };
    senden(&[maus(
        MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE,
        stufe(x, b),
        stufe(y, h),
        0,
    )])
}

pub fn klick(x: f64, y: f64, rechts: bool, doppelt: bool) -> Result<(), String> {
    bewegen(x, y)?;
    std::thread::sleep(Duration::from_millis(30));
    // Wer die Maustasten vertauscht hat, bekommt sonst den falschen Klick.
    // SAFETY: reine Abfrage.
    let vertauscht = unsafe {
        windows::Win32::UI::WindowsAndMessaging::GetSystemMetrics(
            windows::Win32::UI::WindowsAndMessaging::SM_SWAPBUTTON,
        )
    } != 0;
    let (unten, oben) = if rechts != vertauscht {
        (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP)
    } else {
        (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP)
    };
    for _ in 0..if doppelt { 2 } else { 1 } {
        senden(&[maus(unten, 0, 0, 0)])?;
        std::thread::sleep(Duration::from_millis(24));
        senden(&[maus(oben, 0, 0, 0)])?;
        std::thread::sleep(Duration::from_millis(40));
    }
    Ok(())
}

pub fn ziehen(von: (f64, f64), nach: (f64, f64)) -> Result<(), String> {
    bewegen(von.0, von.1)?;
    std::thread::sleep(Duration::from_millis(40));
    senden(&[maus(MOUSEEVENTF_LEFTDOWN, 0, 0, 0)])?;
    std::thread::sleep(Duration::from_millis(60));
    let weg = (1..=14).try_for_each(|i| {
        let t = f64::from(i) / 14.0;
        std::thread::sleep(Duration::from_millis(14));
        bewegen(von.0 + (nach.0 - von.0) * t, von.1 + (nach.1 - von.1) * t)
    });
    // Die Maustaste darf nie gedrückt bleiben.
    senden(&[maus(MOUSEEVENTF_LEFTUP, 0, 0, 0)])?;
    weg
}

pub fn scrollen(x: f64, y: f64, dy: i32) -> Result<(), String> {
    bewegen(x, y)?;
    std::thread::sleep(Duration::from_millis(30));
    for _ in 0..dy.unsigned_abs().min(50) {
        senden(&[maus(MOUSEEVENTF_WHEEL, 0, 0, dy.signum() * 120)])?;
        std::thread::sleep(Duration::from_millis(12));
    }
    Ok(())
}

fn tastendruck(vk: VIRTUAL_KEY, zeichen: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: vk,
                wScan: zeichen,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: EIGENE,
            },
        },
    }
}

fn vk(taste: VIRTUAL_KEY, oben: bool) -> INPUT {
    // SAFETY: reine Abfrage.
    let scan = unsafe { MapVirtualKeyW(taste.0.into(), MAPVK_VK_TO_VSC) } as u16;
    let mut f = KEYBD_EVENT_FLAGS(0);
    if oben {
        f |= KEYEVENTF_KEYUP;
    }
    // Diese Tasten gibt es auch auf dem Ziffernblock.
    if matches!(
        taste,
        VK_LEFT
            | VK_RIGHT
            | VK_UP
            | VK_DOWN
            | VK_HOME
            | VK_END
            | VK_PRIOR
            | VK_NEXT
            | VK_DELETE
            | VK_LWIN
    ) {
        f |= KEYEVENTF_EXTENDEDKEY;
    }
    tastendruck(taste, scan, f)
}

pub fn tippen(text: &str, weiter: &dyn Fn() -> bool) -> Result<(), String> {
    for c in text.chars().filter(|c| *c != '\r') {
        if !weiter() {
            return Ok(());
        }
        match c {
            '\n' => senden(&[vk(VK_RETURN, false), vk(VK_RETURN, true)])?,
            '\t' => senden(&[vk(VK_TAB, false), vk(VK_TAB, true)])?,
            _ => {
                let mut puffer = [0u16; 2];
                let mut folge = Vec::with_capacity(4);
                for &z in c.encode_utf16(&mut puffer).iter() {
                    let f = KEYEVENTF_UNICODE;
                    folge.push(tastendruck(VIRTUAL_KEY(0), z, f));
                    folge.push(tastendruck(VIRTUAL_KEY(0), z, f | KEYEVENTF_KEYUP));
                }
                senden(&folge)?;
            }
        }
        std::thread::sleep(Duration::from_millis(8));
    }
    Ok(())
}

pub fn taste(kombi: &str) -> Result<(), String> {
    let mut k = kombi::lesen(kombi)?;
    let haupt = match k.haupt {
        Haupt::Zeichen(c) => {
            let mut puffer = [0u16; 2];
            let z = c.encode_utf16(&mut puffer)[0];
            // SAFETY: reine Abfrage der Tastaturbelegung.
            let r = unsafe { VkKeyScanW(z) };
            if r == -1 {
                return Err(format!(
                    "Die Taste „{c}“ gibt es auf deiner Tastatur nicht."
                ));
            }
            let zusatz = r >> 8;
            k.umschalt |= zusatz & 1 != 0;
            k.strg |= zusatz & 2 != 0;
            k.alt |= zusatz & 4 != 0;
            VIRTUAL_KEY(r as u16 & 0xff)
        }
        Haupt::F(n) => VIRTUAL_KEY(VK_F1.0 + u16::from(n) - 1),
        Haupt::Meta => VK_LWIN,
        Haupt::Enter => VK_RETURN,
        Haupt::Tab => VK_TAB,
        Haupt::Esc => VK_ESCAPE,
        Haupt::Leer => VK_SPACE,
        Haupt::Rueck => VK_BACK,
        Haupt::Entf => VK_DELETE,
        Haupt::Links => VK_LEFT,
        Haupt::Rechts => VK_RIGHT,
        Haupt::Hoch => VK_UP,
        Haupt::Runter => VK_DOWN,
        Haupt::Pos1 => VK_HOME,
        Haupt::Ende => VK_END,
        Haupt::BildHoch => VK_PRIOR,
        Haupt::BildRunter => VK_NEXT,
    };
    let mut alle: Vec<VIRTUAL_KEY> = [
        (k.strg, VK_CONTROL),
        (k.umschalt, VK_SHIFT),
        (k.alt, VK_MENU),
        (k.meta, VK_LWIN),
    ]
    .into_iter()
    .filter_map(|(an, t)| an.then_some(t))
    .collect();
    alle.push(haupt);
    // In einem Rutsch: So kann keine Zusatztaste hängen bleiben.
    let folge: Vec<INPUT> = alle
        .iter()
        .map(|t| vk(*t, false))
        .chain(alle.iter().rev().map(|t| vk(*t, true)))
        .collect();
    senden(&folge)?;
    std::thread::sleep(Duration::from_millis(40));
    Ok(())
}
