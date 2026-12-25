//! Linux: Bild und Eingabe über das Desktop-Portal, Sprechtaste über evdev,
//! das vordere Fenster über KWin. Gedacht für KDE Plasma auf Wayland.

use std::os::fd::AsRawFd;
use std::sync::OnceLock;
use std::time::Duration;

use ghost_oberflaeche::egui;

use super::{Element, Texte};
use crate::modell::Sprechtaste;

mod geheim;
mod kwin;
mod portal;
mod tastatur;
mod tasten;

pub use tasten::Tasten;

pub const TEXTE: Texte = Texte {
    system: "Linux",
    rechner: "auf diesem Rechner",
    freigaben: "FREIGABEN VON LINUX",
    bedienen: (
        "Maus, Tastatur und Sprechtaste",
        "Für die Sprechtaste und zum Anhalten kommt dein Konto in die Gruppe „input“. Danach einmal ab- und wieder anmelden.",
    ),
    bildschirm: (
        "Bildschirm teilen und steuern",
        "Der Desktop fragt nach. Wähle den Bildschirm, auf dem Ghost arbeiten soll.",
    ),
    mikrofon: ("Mikrofon", "Zuhören, solange du die Taste hältst"),
    bedienen_fehlt: "Es fehlt der Zugriff auf Tastatur und Maus.",
    bildschirm_fehlt: "Es fehlt die Freigabe für den Bildschirm.",
    neustart: false,
    schluesselort: "Liegt im Schlüsselbund deines Desktops.",
    sperrliste: "Fensterklassen, mit Komma getrennt.",
    stimme_startet: "Das Modell wird geladen …",
    bedient: "einen Linux-Rechner mit KDE Plasma",
    beispieltaste: "ctrl+s",
    programme_oeffnen: "alt+space, warten (500), tippen, warten (800), return",
};

pub const SPERRLISTE: &[&str] = &[
    "keepass",
    "1password",
    "bitwarden",
    "kwalletmanager",
    "seahorse",
    "polkit",
    "tonfeder",
];

/// Die Tasten zum Sprechen, die erste ist voreingestellt.
pub const SPRECHTASTEN: &[(Sprechtaste, &str)] = &[
    (Sprechtaste::ControlRechts, "Rechte Strg-Taste"),
    (Sprechtaste::WahlRechts, "AltGr"),
    (Sprechtaste::BefehlRechts, "Rechte Meta-Taste"),
];

pub const ENTF_IST_HEIKEL: bool = true;

/// Hält die Sperrdatei, solange Ghost läuft.
pub fn einzige_instanz() -> bool {
    static DATEI: OnceLock<std::fs::File> = OnceLock::new();
    let ordner = std::env::var_os("XDG_RUNTIME_DIR")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(super::daten_ordner);
    let _ = std::fs::create_dir_all(&ordner);
    let Ok(datei) = std::fs::File::create(ordner.join("ghost.lock")) else {
        return true;
    };
    // SAFETY: gültiger Dateigriff, der bis zum Prozessende offen bleibt.
    let frei = unsafe { libc::flock(datei.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0;
    let _ = DATEI.set(datei);
    frei
}

pub fn konsole() {}

// MARK: Freigaben

pub fn bedienungshilfen() -> bool {
    tasten::freigabe()
}

/// Nimmt das Konto in die Gruppe „input“ auf; der Desktop fragt nach dem
/// Passwort.
pub fn bedienungshilfen_anfragen() {
    // SAFETY: getpwuid liefert einen statischen Eintrag, der gleich kopiert wird.
    let name = unsafe {
        let p = libc::getpwuid(libc::geteuid());
        if p.is_null() {
            return;
        }
        std::ffi::CStr::from_ptr((*p).pw_name)
            .to_string_lossy()
            .into_owned()
    };
    let _ = std::process::Command::new("pkexec")
        .args(["usermod", "-aG", "input", &name])
        .spawn();
}

pub fn bildschirm_erlaubt() -> bool {
    portal::sitzung().is_some()
}

pub fn bildschirm_anfragen() {
    portal::starten();
}

/// Ob das Mikrofon geht, zeigt sich erst beim Öffnen.
pub fn mikrofon_erlaubt() -> bool {
    true
}

pub fn mikrofon_anfragen() {}

pub fn neu_starten() -> bool {
    false
}

pub fn schluessel_laden() -> Option<String> {
    geheim::laden("modell-schluessel")
}

pub fn schluessel_sichern(schluessel: &str) -> Result<(), String> {
    geheim::sichern(
        "modell-schluessel",
        "Ghost: Schlüssel fürs Modell",
        schluessel,
    )
}

/// Wer den Bildschirm schon einmal geteilt hat, wird nicht noch einmal gefragt.
fn freigabe_wieder_holen() {
    std::thread::spawn(|| {
        if geheim::laden(portal::KONTO).is_some() {
            portal::starten();
        }
    });
}

// MARK: Fenster

pub fn im_dock(_zeigen: bool) {}

/// Das Fenster gibt es erst nach dem nächsten Bild; dann holt KWin es vor.
pub fn nach_vorn_selbst() {
    std::thread::spawn(|| {
        std::thread::sleep(Duration::from_millis(250));
        let _ = kwin::titel_nach_vorn("Ghost-Auftrag");
    });
}

/// Unter Wayland darf ein Fenster weder seinen Ort bestimmen noch oben
/// bleiben. Über XWayland geht beides.
pub fn leise_starten(optionen: &mut eframe::NativeOptions) {
    use winit::platform::x11::EventLoopBuilderExtX11;
    // Nicht jeder Treiber kann Mehrfachabtastung; egui glättet selbst.
    optionen.multisampling = 0;
    optionen.event_loop_builder = Some(Box::new(|b| {
        b.with_x11();
    }));
    freigabe_wieder_holen();
}

/// An der Fensterverwaltung vorbei: oben, ohne Fokus, nicht in der Leiste.
pub fn buehnenfenster(b: egui::ViewportBuilder, durchlaessig: bool) -> egui::ViewportBuilder {
    b.with_override_redirect(true)
        .with_mouse_passthrough(durchlaessig)
}

pub fn buehne_einrichten() {}

pub fn buehne_nativ(_o: Option<&crate::overlay::Overlay>) -> bool {
    false
}

pub fn titelleiste_faerben(_titel: &str, _dunkel: bool, _grund: [u8; 3]) {}

/// KWin gibt den Fokus von selbst zurück; hier zählt nur, dass jemand da war.
pub fn vordergrund_pid() -> Option<i32> {
    kwin::vorn().ok().map(|v| v.pid)
}

pub fn nach_vorn(_pid: i32) {}

/// Wayland verrät nicht, wo Bedienelemente liegen: Ghost sieht im Bild nach.
pub fn elemente(_hoechstens: usize) -> Vec<Element> {
    Vec::new()
}

/// Wartet, bis KWin den Fokus von Ghost weitergegeben hat.
pub fn platz_machen() -> Result<(), String> {
    for _ in 0..12 {
        match kwin::vorn() {
            Ok(v) if v.pid == std::process::id() as i32 => {
                std::thread::sleep(Duration::from_millis(80));
            }
            // Ohne KWin entscheidet die Sperrliste, ob es weitergeht.
            _ => return Ok(()),
        }
    }
    Err(super::SELBST_VORN.into())
}

/// Fensterklasse des Programms vorn.
pub fn vordergrund_app() -> Result<Option<String>, String> {
    kwin::vorn().map(|v| (!v.klasse.is_empty()).then_some(v.klasse))
}

pub fn gesperrt() -> bool {
    kwin::gesperrt()
}

// MARK: Bildschirm

pub fn schirm() -> Option<(f64, f64, f64, f64)> {
    let s = portal::sitzung()?;
    Some((
        s.lage.0.into(),
        s.lage.1.into(),
        s.groesse.0.into(),
        s.groesse.1.into(),
    ))
}

pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    schirm().map(|(_, _, b, h)| (b, h))
}

pub fn bildschirmfoto() -> Result<image::RgbImage, String> {
    portal::foto()
}

// MARK: Maus und Tastatur

/// Kein Ort, sondern der aufsummierte Weg der echten Maus: Das genügt, um zu
/// merken, dass der Mensch übernimmt.
pub fn maus_ort() -> Option<(f64, f64)> {
    tasten::mausweg()
}

const LINKS: i32 = 0x110;
const RECHTS: i32 = 0x111;

pub fn klick(x: f64, y: f64, rechts: bool, doppelt: bool) -> Result<(), String> {
    let s = portal::offen()?;
    s.zeigen(x, y)?;
    std::thread::sleep(Duration::from_millis(60));
    let knopf = if rechts { RECHTS } else { LINKS };
    for _ in 0..if doppelt { 2 } else { 1 } {
        s.knopf(knopf, true)?;
        std::thread::sleep(Duration::from_millis(24));
        s.knopf(knopf, false)?;
        std::thread::sleep(Duration::from_millis(40));
    }
    Ok(())
}

pub fn ziehen(von: (f64, f64), nach: (f64, f64)) -> Result<(), String> {
    let s = portal::offen()?;
    s.zeigen(von.0, von.1)?;
    std::thread::sleep(Duration::from_millis(60));
    s.knopf(LINKS, true)?;
    let weg = (|| {
        std::thread::sleep(Duration::from_millis(60));
        for i in 1..=14 {
            let t = f64::from(i) / 14.0;
            s.zeigen(von.0 + (nach.0 - von.0) * t, von.1 + (nach.1 - von.1) * t)?;
            std::thread::sleep(Duration::from_millis(14));
        }
        Ok(())
    })();
    // Die Maustaste darf nie gedrückt bleiben.
    s.knopf(LINKS, false)?;
    weg
}

pub fn scrollen(x: f64, y: f64, dy: i32) -> Result<(), String> {
    let s = portal::offen()?;
    s.zeigen(x, y)?;
    std::thread::sleep(Duration::from_millis(40));
    for _ in 0..dy.unsigned_abs().min(50) {
        s.rad(-dy.signum())?;
        std::thread::sleep(Duration::from_millis(12));
    }
    Ok(())
}

pub fn tippen(text: &str, weiter: &dyn Fn() -> bool) -> Result<(), String> {
    if tastatur::feststelltaste_an() {
        return Err(
            "Die Feststelltaste ist an. Schalte sie aus, sonst stimmt der Text nicht.".into(),
        );
    }
    let s = portal::offen()?;
    // Erst alles nachschlagen: Halber Text ist schlimmer als keiner.
    for griff in tastatur::Belegung::laden()?.text(text)? {
        if !weiter() {
            return Ok(());
        }
        s.druecken(&griff)?;
        std::thread::sleep(Duration::from_millis(8));
    }
    Ok(())
}

pub fn taste(kombi: &str) -> Result<(), String> {
    let codes = tastatur::Belegung::laden()?.kombi(super::kombi::lesen(kombi)?)?;
    portal::offen()?.druecken(&codes)
}
