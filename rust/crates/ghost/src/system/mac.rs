//! Der Mac: Freigaben, Bildschirm, Maus, Tastatur.

use std::ffi::c_void;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::sync::Arc;
use std::time::{Duration, Instant};

use block2::RcBlock;
use core_foundation::array::CFArray;
use core_foundation::base::{CFType, CFTypeRef, TCFType};
use core_foundation::string::{CFString, CFStringRef};
use core_graphics::display::{CGDisplayBounds, CGMainDisplayID};
use core_graphics::event::{
    CGEvent, CGEventFlags, CGEventTapLocation, CGEventType, CGMouseButton, EventField,
    ScrollEventUnit,
};
use core_graphics::event_source::{CGEventSource, CGEventSourceStateID};
use core_graphics::geometry::CGPoint;
use ghost_oberflaeche::egui;
use ghost_stimme::ptt::Ereignis;
use objc2::rc::Retained;
use objc2::runtime::{AnyObject, Bool};
use objc2::MainThreadMarker;
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameAqua, NSAppearanceNameDarkAqua,
    NSApplication, NSApplicationActivationOptions, NSApplicationActivationPolicy, NSColor, NSEvent,
    NSEventMask, NSEventModifierFlags, NSEventType, NSRunningApplication, NSScreen,
    NSWindowCollectionBehavior, NSWorkspace,
};
use objc2_foundation::NSString;
use unicode_segmentation::UnicodeSegmentation;

use super::{Element, Texte};
use crate::modell::Sprechtaste;
use crate::overlay::BUEHNE;

pub const TEXTE: Texte = Texte {
    system: "macOS",
    rechner: "auf diesem Mac",
    freigaben: "FREIGABEN VON MACOS",
    bedienen: ("Bedienungshilfen", "Maus, Tastatur und die Sprechtaste"),
    bildschirm: (
        "Bildschirmaufnahme",
        "Sehen, was zu tun ist. Gilt erst nach einem Neustart von Ghost.",
    ),
    mikrofon: ("Mikrofon", "Zuhören, solange du die Taste hältst"),
    bedienen_fehlt: "Es fehlt die Freigabe „Bedienungshilfen“.",
    bildschirm_fehlt: "Es fehlt die Freigabe „Bildschirmaufnahme“.",
    neustart: true,
    schluesselort: "Liegt im Schlüsselbund.",
    sperrliste: "Bundle-IDs, mit Komma getrennt.",
    stimme_startet:
        "macOS bereitet das Modell vor. Beim ersten Mal dauert das ein bis zwei Minuten.",
    bedient: "einen Mac",
    beispieltaste: "cmd+space",
    programme_oeffnen: "cmd+space, tippen, warten (300), return",
};

pub const SPERRLISTE: &[&str] = &[
    "com.apple.keychainaccess",
    "com.apple.Passwords",
    "com.1password.1password",
    "com.bitwarden.desktop",
    "de.weppelmann.phonondiktat",
];

/// Die Tasten zum Sprechen, die erste ist voreingestellt.
pub const SPRECHTASTEN: &[(Sprechtaste, &str)] = &[
    (Sprechtaste::WahlRechts, "Rechte Wahltaste ⌥"),
    (Sprechtaste::BefehlRechts, "Rechte Befehlstaste ⌘"),
    (Sprechtaste::ControlRechts, "Rechte Controltaste ⌃"),
    (Sprechtaste::Fn, "Fn"),
];

/// Löscht hier auch die einzelne Entf-Taste etwas, das man vermisst?
pub const ENTF_IST_HEIKEL: bool = false;

/// macOS startet ein Bündel von selbst nur einmal.
pub fn einzige_instanz() -> bool {
    true
}

pub fn konsole() {}

/// Bei gesperrtem Mac passiert nichts.
pub fn gesperrt() -> bool {
    #[link(name = "CoreGraphics", kind = "framework")]
    extern "C" {
        fn CGSessionCopyCurrentDictionary() -> core_foundation::dictionary::CFDictionaryRef;
    }
    use core_foundation::boolean::CFBoolean;
    use core_foundation::dictionary::CFDictionary;
    // SAFETY: Copy-Regel; ohne Sitzung kommt null zurück.
    let sitzung: CFDictionary<CFString, CFType> = unsafe {
        let roh = CGSessionCopyCurrentDictionary();
        if roh.is_null() {
            return true;
        }
        CFDictionary::wrap_under_create_rule(roh)
    };
    sitzung
        .find(CFString::from_static_string("CGSSessionScreenIsLocked"))
        .and_then(|w| w.downcast::<CFBoolean>())
        .is_some_and(bool::from)
}

/// Der Bildschirm, auf dem Ghost arbeitet: Ursprung und Größe in Punkten.
pub fn schirm() -> Option<(f64, f64, f64, f64)> {
    bildschirm_punkte().map(|(b, h)| (0.0, 0.0, b, h))
}

pub fn buehnenfenster(b: egui::ViewportBuilder, durchlaessig: bool) -> egui::ViewportBuilder {
    b.with_mouse_passthrough(durchlaessig)
}

/// Zeichnet das System die Bühne selbst? Hier nicht.
pub fn buehne_nativ(_o: Option<&crate::overlay::Overlay>) -> bool {
    false
}

#[link(name = "ApplicationServices", kind = "framework")]
extern "C" {
    fn AXIsProcessTrusted() -> bool;
    fn AXIsProcessTrustedWithOptions(options: core_foundation::dictionary::CFDictionaryRef)
        -> bool;
}

#[link(name = "CoreGraphics", kind = "framework")]
extern "C" {
    fn CGPreflightScreenCaptureAccess() -> bool;
    fn CGRequestScreenCaptureAccess() -> bool;
}

// MARK: Freigaben

pub fn bedienungshilfen() -> bool {
    // SAFETY: reine Abfrage ohne Argumente.
    unsafe { AXIsProcessTrusted() }
}

pub fn bedienungshilfen_anfragen() {
    use core_foundation::boolean::CFBoolean;
    use core_foundation::dictionary::CFDictionary;
    use core_foundation::string::CFString;
    let schluessel = CFString::from_static_string("AXTrustedCheckOptionPrompt");
    let optionen = CFDictionary::from_CFType_pairs(&[(schluessel, CFBoolean::true_value())]);
    // SAFETY: gültiges Wörterbuch, lebt während des Aufrufs.
    let erlaubt = unsafe { AXIsProcessTrustedWithOptions(optionen.as_concrete_TypeRef()) };
    if !erlaubt {
        let _ = std::process::Command::new("open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            .spawn();
    }
}

pub fn bildschirm_erlaubt() -> bool {
    // SAFETY: reine Abfrage.
    unsafe { CGPreflightScreenCaptureAccess() }
}

pub fn bildschirm_anfragen() {
    // SAFETY: reine Abfrage, löst beim ersten Mal den Systemdialog aus.
    let erlaubt = unsafe { CGRequestScreenCaptureAccess() };
    if !erlaubt {
        let _ = std::process::Command::new("open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            .spawn();
    }
}

pub fn mikrofon_erlaubt() -> bool {
    mikrofon_stand() == Some(true)
}

/// `None`: noch nicht gefragt. 1 eingeschränkt, 2 verweigert, 3 erlaubt.
fn mikrofon_stand() -> Option<bool> {
    let klasse = objc2::runtime::AnyClass::get(c"AVCaptureDevice")?;
    let art = NSString::from_str("soun");
    // SAFETY: dokumentierte Klassenmethode mit einem NSString, liefert NSInteger.
    let status: isize = unsafe { objc2::msg_send![klasse, authorizationStatusForMediaType: &*art] };
    match status {
        3 => Some(true),
        1 | 2 => Some(false),
        _ => None,
    }
}

/// Fragt beim ersten Mal; nach einem Nein hilft nur noch die Systemeinstellung.
pub fn mikrofon_anfragen() {
    if mikrofon_stand().is_some() {
        oeffnen("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone");
        return;
    }
    let Some(klasse) = objc2::runtime::AnyClass::get(c"AVCaptureDevice") else {
        return;
    };
    let art = NSString::from_str("soun");
    let fertig = RcBlock::new(|_erlaubt: Bool| {});
    // SAFETY: dokumentierte Klassenmethode; AppKit kopiert den Block.
    let _: () = unsafe {
        objc2::msg_send![klasse, requestAccessForMediaType: &*art, completionHandler: &*fertig]
    };
}

#[link(name = "AVFoundation", kind = "framework")]
extern "C" {}

/// Öffnet eine Adresse oder ein Programm mit `open`.
fn oeffnen(adresse: &str) {
    let _ = std::process::Command::new("/usr/bin/open")
        .arg(adresse)
        .spawn();
}

/// Startet das Bündel neu: Die Bildschirmfreigabe gilt erst für einen neuen
/// Prozess. Außerhalb eines Bündels passiert nichts.
pub fn neu_starten() -> bool {
    let Some(app) = std::env::current_exe().ok().and_then(|p| {
        p.ancestors()
            .find(|a| a.extension().is_some_and(|e| e == "app"))
            .map(std::path::Path::to_path_buf)
    }) else {
        return false;
    };
    std::process::Command::new("/bin/sh")
        .args(["-c", "sleep 1; exec /usr/bin/open \"$0\""])
        .arg(app)
        .spawn()
        .is_ok()
}

// MARK: Schlüsselbund

const DIENST: &str = "de.weppelmann.ghost";
const KONTO: &str = "modell-schluessel";

pub fn schluessel_laden() -> Option<String> {
    let roh = security_framework::passwords::get_generic_password(DIENST, KONTO).ok()?;
    String::from_utf8(roh).ok()
}

pub fn schluessel_sichern(schluessel: &str) -> Result<(), String> {
    security_framework::passwords::set_generic_password(DIENST, KONTO, schluessel.as_bytes())
        .map_err(|e| format!("Der Schlüsselbund nimmt den Schlüssel nicht an: {e}"))
}

/// Im Dock zeigen (solange die Einrichtung offen ist) oder nur in der
/// Menüleiste.
pub fn im_dock(zeigen: bool) {
    let Some(mtm) = MainThreadMarker::new() else {
        return;
    };
    let app = NSApplication::sharedApplication(mtm);
    app.setActivationPolicy(if zeigen {
        NSApplicationActivationPolicy::Regular
    } else {
        NSApplicationActivationPolicy::Accessory
    });
    if zeigen {
        nach_vorn_selbst();
    }
}

/// Holt Ghost selbst nach vorn, damit ein Textfeld die Tastatur bekommt.
pub fn nach_vorn_selbst() {
    if let Some(mtm) = MainThreadMarker::new() {
        #[allow(deprecated)]
        NSApplication::sharedApplication(mtm).activateIgnoringOtherApps(true);
    }
}

/// Ghost startet als Zubehör und drängt sich nicht nach vorn: Die App, in der
/// gearbeitet wird, behält die Tastatur.
pub fn leise_starten(optionen: &mut eframe::NativeOptions) {
    use winit::platform::macos::{ActivationPolicy, EventLoopBuilderExtMacOS};
    optionen.event_loop_builder = Some(Box::new(|b| {
        b.with_activation_policy(ActivationPolicy::Accessory)
            .with_activate_ignoring_other_apps(false);
    }));
}

/// Die Fenster der Bühne (Titel „Ghost-…“) auf jedem Schreibtisch und über
/// Vollbild-Apps zeigen, ohne Schatten.
pub fn buehne_einrichten() {
    let Some(mtm) = MainThreadMarker::new() else {
        return;
    };
    // Der Hauptbildschirm (mit der Menüleiste) steht immer an erster Stelle;
    // dort rechnet auch die Maus.
    let schirm = NSScreen::screens(mtm).firstObject().map(|s| s.frame());
    for fenster in NSApplication::sharedApplication(mtm).windows().iter() {
        let titel = fenster.title().to_string();
        if !titel.starts_with("Ghost-") {
            continue;
        }
        // macOS schiebt neue Fenster unter die Menüleiste. Die Bühne muss aber
        // genau auf dem Bildschirm liegen, sonst zeigt der Zeiger daneben.
        if let Some(r) = schirm.filter(|r| titel == BUEHNE && fenster.frame() != *r) {
            fenster.setFrame_display(r, true);
        }
        let verhalten = NSWindowCollectionBehavior::CanJoinAllSpaces
            | NSWindowCollectionBehavior::FullScreenAuxiliary
            | NSWindowCollectionBehavior::Stationary;
        if fenster.collectionBehavior() != verhalten {
            fenster.setCollectionBehavior(verhalten);
            fenster.setHasShadow(false);
            fenster.setLevel(25); // NSStatusWindowLevel
        }
    }
}

/// Färbt die Titelleiste des Fensters mit diesem Titel wie seinen Inhalt.
pub fn titelleiste_faerben(titel: &str, dunkel: bool, grund: [u8; 3]) {
    let Some(mtm) = MainThreadMarker::new() else {
        return;
    };
    // SAFETY: Namen sind unveränderliche Konstanten von AppKit.
    let name = unsafe {
        if dunkel {
            NSAppearanceNameDarkAqua
        } else {
            NSAppearanceNameAqua
        }
    };
    let [r, g, b] = grund.map(|k| k as f64 / 255.0);
    let farbe = NSColor::colorWithSRGBRed_green_blue_alpha(r, g, b, 1.0);
    for fenster in NSApplication::sharedApplication(mtm).windows().iter() {
        if fenster.title().to_string() == titel {
            fenster.setAppearance(NSAppearance::appearanceNamed(name).as_deref());
            fenster.setTitlebarAppearsTransparent(true);
            fenster.setBackgroundColor(Some(&farbe));
        }
    }
}

/// Prozess der App vorn, wenn es nicht Ghost selbst ist.
pub fn vordergrund_pid() -> Option<i32> {
    let app = NSWorkspace::sharedWorkspace().frontmostApplication()?;
    let pid = app.processIdentifier();
    (pid != std::process::id() as i32).then_some(pid)
}

/// Gibt einer App den Fokus zurück.
/// Auf dem Mac bleibt Ghost von sich aus im Hintergrund.
pub fn platz_machen() -> Result<(), String> {
    Ok(())
}

pub fn nach_vorn(pid: i32) {
    if let Some(app) = NSRunningApplication::runningApplicationWithProcessIdentifier(pid) {
        app.activateWithOptions(NSApplicationActivationOptions::empty());
    }
}

// MARK: Bedienelemente

#[link(name = "ApplicationServices", kind = "framework")]
extern "C" {
    fn AXUIElementCreateApplication(pid: i32) -> CFTypeRef;
    fn AXUIElementCopyAttributeValue(
        element: CFTypeRef,
        name: CFStringRef,
        wert: *mut CFTypeRef,
    ) -> i32;
    fn AXUIElementSetAttributeValue(element: CFTypeRef, name: CFStringRef, wert: CFTypeRef) -> i32;
    fn AXUIElementSetMessagingTimeout(element: CFTypeRef, sekunden: f32) -> i32;
    fn AXValueGetValue(wert: CFTypeRef, art: u32, ziel: *mut c_void) -> bool;
}

fn ax_wert(element: &CFType, name: &'static str) -> Option<CFType> {
    let name = CFString::from_static_string(name);
    let mut wert: CFTypeRef = std::ptr::null();
    // SAFETY: gültiges Element, gültiger Name; `wert` gehört bei 0 uns.
    let rc = unsafe {
        AXUIElementCopyAttributeValue(
            element.as_CFTypeRef(),
            name.as_concrete_TypeRef(),
            &mut wert,
        )
    };
    // SAFETY: Copy-Regel — wir übernehmen den Besitz.
    (rc == 0 && !wert.is_null()).then(|| unsafe { CFType::wrap_under_create_rule(wert) })
}

fn ax_text(element: &CFType, name: &'static str) -> Option<String> {
    ax_wert(element, name)?
        .downcast::<CFString>()
        .map(|t| t.to_string())
        .filter(|t| !t.trim().is_empty())
}

/// Liest einen CGPoint (Art 1) oder eine CGSize (Art 2): beides zwei Zahlen.
fn ax_paar(element: &CFType, name: &'static str, art: u32) -> Option<(f64, f64)> {
    let wert = ax_wert(element, name)?;
    let mut paar = [0.0f64; 2];
    // SAFETY: beide Arten sind genau zwei f64; bei falscher Art liefert die
    // Funktion false und schreibt nichts.
    unsafe { AXValueGetValue(wert.as_CFTypeRef(), art, paar.as_mut_ptr().cast()) }
        .then_some((paar[0], paar[1]))
}

fn ax_rolle(rolle: &str) -> Option<&'static str> {
    Some(match rolle {
        "AXButton" => "Knopf",
        "AXLink" => "Link",
        "AXTextField" | "AXTextArea" | "AXComboBox" => "Feld",
        "AXCheckBox" => "Haken",
        "AXRadioButton" => "Auswahl",
        "AXPopUpButton" | "AXMenuButton" => "Menüknopf",
        "AXMenuItem" | "AXMenuBarItem" => "Menü",
        "AXRow" | "AXCell" => "Zeile",
        _ => return None,
    })
}

/// Die benannten Bedienelemente im vorderen Fenster der App vorn, mit ihrer
/// Lage in logischen Punkten. Inhalte von Feldern werden nie gelesen. Hört
/// nach `hoechstens` Elementen oder 400 ms auf.
pub fn elemente(hoechstens: usize) -> Vec<Element> {
    let Some(pid) = vordergrund_pid() else {
        return Vec::new();
    };
    let Some(schirm) = bildschirm_punkte() else {
        return Vec::new();
    };
    // SAFETY: liefert ein neues Element in unserem Besitz.
    let app = unsafe {
        let roh = AXUIElementCreateApplication(pid);
        if roh.is_null() {
            return Vec::new();
        }
        AXUIElementSetMessagingTimeout(roh, 0.15);
        // Electron-Apps zeigen ihre Knöpfe erst, wenn jemand danach fragt.
        let name = CFString::from_static_string("AXManualAccessibility");
        AXUIElementSetAttributeValue(
            roh,
            name.as_concrete_TypeRef(),
            core_foundation::boolean::CFBoolean::true_value().as_CFTypeRef(),
        );
        CFType::wrap_under_create_rule(roh)
    };
    let ende = Instant::now() + Duration::from_millis(400);
    let mut aus = Vec::new();
    let mut offen = std::collections::VecDeque::new();
    offen.extend(ax_wert(&app, "AXFocusedWindow").map(|f| (f, 0)));
    offen.extend(ax_wert(&app, "AXMenuBar").map(|f| (f, 38)));
    while let Some((element, tiefe)) = offen.pop_front() {
        if aus.len() >= hoechstens || Instant::now() >= ende {
            break;
        }
        if let Some(art) = ax_text(&element, "AXRole").as_deref().and_then(ax_rolle) {
            let name = ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXHelp"]
                .into_iter()
                .find_map(|n| ax_text(&element, n));
            if let (Some(name), Some((x, y)), Some((b, h))) = (
                name,
                ax_paar(&element, "AXPosition", 1),
                ax_paar(&element, "AXSize", 2),
            ) {
                let mitte = (x + b / 2.0, y + h / 2.0);
                if b >= 4.0
                    && h >= 4.0
                    && (0.0..schirm.0).contains(&mitte.0)
                    && (0.0..schirm.1).contains(&mitte.1)
                {
                    aus.push(Element {
                        art,
                        name: name.chars().take(60).collect(),
                        mitte,
                    });
                }
            }
        }
        if tiefe >= 40 {
            continue;
        }
        if let Some(kinder) =
            ax_wert(&element, "AXChildren").and_then(|k| k.downcast::<CFArray<*const c_void>>())
        {
            for kind in kinder.iter() {
                // SAFETY: Get-Regel — das Feld hält das Kind, wir zählen mit.
                let kind = unsafe { CFType::wrap_under_get_rule(*kind) };
                offen.push_back((kind, tiefe + 1));
            }
        }
    }
    aus
}

// MARK: Sprechtaste

fn tasten_flagge(taste: Sprechtaste) -> (u16, NSEventModifierFlags) {
    match taste {
        Sprechtaste::BefehlRechts => (54, NSEventModifierFlags::Command),
        Sprechtaste::WahlRechts => (61, NSEventModifierFlags::Option),
        Sprechtaste::ControlRechts => (62, NSEventModifierFlags::Control),
        Sprechtaste::Fn => (63, NSEventModifierFlags::Function),
    }
}

/// Beobachtet die Sprechtaste und Esc in allen Apps. Ohne Bedienungshilfen
/// meldet macOS einfach nichts; nach der Freigabe neu anlegen.
pub struct Tasten {
    flagge: NSEventModifierFlags,
    beobachter: Vec<Retained<AnyObject>>,
}

impl Tasten {
    /// Muss auf dem Haupt-Thread laufen.
    pub fn starten(
        taste: Sprechtaste,
        ziel: Sender<Ereignis>,
        wecken: Arc<dyn Fn() + Send + Sync>,
    ) -> Option<Self> {
        MainThreadMarker::new()?;
        let (code, flagge) = tasten_flagge(taste);
        let start = Instant::now();
        let gehalten = AtomicBool::new(false);
        let behandeln = Arc::new(move |e: &NSEvent| {
            let alle = NSEventModifierFlags::Command
                | NSEventModifierFlags::Control
                | NSEventModifierFlags::Shift
                | NSEventModifierFlags::Option
                | NSEventModifierFlags::Function;
            let mods = e.modifierFlags().intersection(alle);
            let andere = !(mods - flagge).is_empty();
            let ereignis = match e.r#type() {
                NSEventType::FlagsChanged if e.keyCode() == code => {
                    let unten = mods.contains(flagge);
                    gehalten.store(unten, Ordering::SeqCst);
                    Some(Ereignis::Taste {
                        unten,
                        andere,
                        ms: start.elapsed().as_millis() as u64,
                    })
                }
                NSEventType::FlagsChanged => {
                    (gehalten.load(Ordering::SeqCst) && andere).then_some(Ereignis::Modifikator)
                }
                NSEventType::KeyDown if !e.isARepeat() => {
                    let escape = e.keyCode() == 53;
                    (escape || gehalten.load(Ordering::SeqCst))
                        .then_some(Ereignis::Tastendruck { escape })
                }
                _ => None,
            };
            if let Some(x) = ereignis {
                let _ = ziel.send(x);
                wecken();
            }
        });
        let maske = NSEventMask::FlagsChanged | NSEventMask::KeyDown;
        let b = behandeln.clone();
        let global = RcBlock::new(move |e: NonNull<NSEvent>| {
            // SAFETY: AppKit übergibt ein gültiges Ereignis für den Aufruf.
            b(unsafe { e.as_ref() });
        });
        let lokal = RcBlock::new(move |e: NonNull<NSEvent>| -> *mut NSEvent {
            // SAFETY: wie oben; das Ereignis geht unverändert weiter.
            behandeln(unsafe { e.as_ref() });
            e.as_ptr()
        });
        let g = NSEvent::addGlobalMonitorForEventsMatchingMask_handler(maske, &global)?;
        // SAFETY: der Block gibt das unveränderte Ereignis zurück.
        let l = unsafe { NSEvent::addLocalMonitorForEventsMatchingMask_handler(maske, &lokal) }?;
        Some(Self {
            flagge,
            beobachter: vec![g, l],
        })
    }

    /// Ist die Taste laut Fenstersystem noch unten? Fängt verlorenes
    /// Loslassen (Ruhezustand, sichere Eingabe) ab.
    pub fn unten(&self) -> bool {
        NSEvent::modifierFlags_class().contains(self.flagge)
    }
}

impl Drop for Tasten {
    fn drop(&mut self) {
        for b in &self.beobachter {
            // SAFETY: stammt aus `add…MonitorForEvents…`, wird einmal entfernt.
            unsafe { NSEvent::removeMonitor(b) };
        }
    }
}

// MARK: Bildschirm

/// Größe des Hauptbildschirms in logischen Punkten (thread-sicher abfragbar).
pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    // SAFETY: reine Abfrage der Hauptanzeige.
    unsafe {
        let id = CGMainDisplayID();
        let r = CGDisplayBounds(id);
        Some((r.size.width, r.size.height))
    }
}

pub fn bildschirmfoto() -> Result<image::RgbImage, String> {
    let ziel = std::env::temp_dir().join(format!("ghost-{}.jpg", std::process::id()));
    let bild = foto_nach(&ziel).and_then(|()| {
        std::fs::read(&ziel).map_err(|e| format!("Bildschirmfoto nicht lesbar: {e}"))
    });
    let _ = std::fs::remove_file(&ziel);
    crate::bildschirm::lesen(&bild?)
}

fn foto_nach(ziel: &std::path::Path) -> Result<(), String> {
    let status = std::process::Command::new("/usr/sbin/screencapture")
        .arg("-x")
        .arg("-t")
        .arg("jpg")
        .arg(ziel)
        .status()
        .map_err(|e| format!("screencapture ließ sich nicht starten: {e}"))?;
    if !status.success() {
        return Err(format!("screencapture endete mit {status}"));
    }
    Ok(())
}

/// Bundle-ID der App vorn. `None`, wenn sie keine hat.
pub fn vordergrund_app() -> Result<Option<String>, String> {
    Ok(NSWorkspace::sharedWorkspace()
        .frontmostApplication()
        .and_then(|app| app.bundleIdentifier())
        .map(|id| id.to_string()))
}

// MARK: Maus

/// Wo der Mauszeiger steht (logische Punkte, Ursprung oben links).
pub fn maus_ort() -> Option<(f64, f64)> {
    let p = CGEvent::new(quelle()?).ok()?.location();
    Some((p.x, p.y))
}

fn quelle() -> Option<CGEventSource> {
    // Private: eine Quelle ohne geerbten Modifikatorzustand.
    CGEventSource::new(CGEventSourceStateID::Private).ok()
}

pub fn bewegen(x: f64, y: f64) {
    let Some(q) = quelle() else { return };
    if let Ok(e) = CGEvent::new_mouse_event(
        q,
        CGEventType::MouseMoved,
        CGPoint::new(x, y),
        CGMouseButton::Left,
    ) {
        e.post(CGEventTapLocation::HID);
    }
}

const KEINE_QUELLE: &str = "Keine Ereignisquelle";

pub fn klick(x: f64, y: f64, rechts: bool, doppelt: bool) -> Result<(), String> {
    let q = quelle().ok_or(KEINE_QUELLE)?;
    bewegen(x, y);
    std::thread::sleep(Duration::from_millis(30));
    let (unten, oben, knopf) = if rechts {
        (
            CGEventType::RightMouseDown,
            CGEventType::RightMouseUp,
            CGMouseButton::Right,
        )
    } else {
        (
            CGEventType::LeftMouseDown,
            CGEventType::LeftMouseUp,
            CGMouseButton::Left,
        )
    };
    let mal = if doppelt { 2 } else { 1 };
    for i in 1..=mal {
        for (j, art) in [unten, oben].into_iter().enumerate() {
            if let Ok(e) = CGEvent::new_mouse_event(q.clone(), art, CGPoint::new(x, y), knopf) {
                if i > 1 {
                    e.set_integer_value_field(EventField::MOUSE_EVENT_CLICK_STATE, i as i64);
                }
                e.post(CGEventTapLocation::HID);
            }
            std::thread::sleep(Duration::from_millis(if j == 0 { 24 } else { 40 }));
        }
    }
    Ok(())
}

pub fn ziehen(von: (f64, f64), nach: (f64, f64)) -> Result<(), String> {
    let q = quelle().ok_or(KEINE_QUELLE)?;
    bewegen(von.0, von.1);
    std::thread::sleep(Duration::from_millis(40));
    if let Ok(e) = CGEvent::new_mouse_event(
        q.clone(),
        CGEventType::LeftMouseDown,
        CGPoint::new(von.0, von.1),
        CGMouseButton::Left,
    ) {
        e.post(CGEventTapLocation::HID);
    }
    std::thread::sleep(Duration::from_millis(60));
    let schritte = 14;
    for s in 1..=schritte {
        let t = s as f64 / schritte as f64;
        let x = von.0 + (nach.0 - von.0) * t;
        let y = von.1 + (nach.1 - von.1) * t;
        if let Ok(e) = CGEvent::new_mouse_event(
            q.clone(),
            CGEventType::LeftMouseDragged,
            CGPoint::new(x, y),
            CGMouseButton::Left,
        ) {
            e.post(CGEventTapLocation::HID);
        }
        std::thread::sleep(Duration::from_millis(14));
    }
    if let Ok(e) = CGEvent::new_mouse_event(
        q,
        CGEventType::LeftMouseUp,
        CGPoint::new(nach.0, nach.1),
        CGMouseButton::Left,
    ) {
        e.post(CGEventTapLocation::HID);
    }
    Ok(())
}

pub fn scrollen(x: f64, y: f64, dy: i32) -> Result<(), String> {
    let q = quelle().ok_or(KEINE_QUELLE)?;
    bewegen(x, y);
    std::thread::sleep(Duration::from_millis(30));
    if let Ok(e) = CGEvent::new_scroll_event(q, ScrollEventUnit::LINE, 1, dy, 0, 0) {
        e.post(CGEventTapLocation::HID);
    }
    Ok(())
}

// MARK: Tastatur

/// Tippt `text`, solange `weiter` es erlaubt — „Stopp“ wirkt mitten im Wort.
pub fn tippen(text: &str, weiter: &dyn Fn() -> bool) -> Result<(), String> {
    let q = quelle().ok_or(KEINE_QUELLE)?;
    for zeichen in text.graphemes(true) {
        if !weiter() {
            return Ok(());
        }
        for unten in [true, false] {
            if let Ok(e) = CGEvent::new_keyboard_event(q.clone(), 0, unten) {
                e.set_flags(CGEventFlags::empty());
                e.set_string(zeichen);
                e.post(CGEventTapLocation::Session);
            }
            std::thread::sleep(Duration::from_millis(if unten { 4 } else { 9 }));
        }
    }
    Ok(())
}

/// Virtueller Tastencode (ANSI). Nur so viel, wie man wirklich braucht.
fn tasten_code(name: &str) -> Option<u16> {
    let t = name.trim().to_lowercase();
    let code = match t.as_str() {
        "a" => 0,
        "s" => 1,
        "d" => 2,
        "f" => 3,
        "h" => 4,
        "g" => 5,
        "z" => 6,
        "x" => 7,
        "c" => 8,
        "v" => 9,
        "b" => 11,
        "q" => 12,
        "w" => 13,
        "e" => 14,
        "r" => 15,
        "y" => 16,
        "t" => 17,
        "1" => 18,
        "2" => 19,
        "3" => 20,
        "4" => 21,
        "6" => 22,
        "5" => 23,
        "9" => 25,
        "7" => 26,
        "8" => 28,
        "0" => 29,
        "o" => 31,
        "u" => 32,
        "i" => 34,
        "p" => 35,
        "l" => 37,
        "j" => 38,
        "k" => 40,
        "n" => 45,
        "m" => 46,
        "esc" | "escape" => 53,
        "return" | "enter" => 36,
        "tab" => 48,
        "space" | "leer" => 49,
        "backspace" | "delete" | "loeschen" => 51,
        "left" | "links" => 123,
        "right" | "rechts" => 124,
        "down" | "unten" => 125,
        "up" | "oben" => 126,
        "komma" => 43,
        "punkt" => 47,
        "minus" => 27,
        "plus" => 24,
        "slash" => 44,
        _ => return None,
    };
    Some(code)
}

pub fn taste(kombi: &str) -> Result<(), String> {
    let mut flags = CGEventFlags::empty();
    let mut code = None;
    for teil in kombi.split('+').map(|t| t.trim().to_lowercase()) {
        match teil.as_str() {
            "cmd" | "command" | "⌘" => flags |= CGEventFlags::CGEventFlagCommand,
            "shift" | "⇧" => flags |= CGEventFlags::CGEventFlagShift,
            "alt" | "option" | "opt" | "⌥" => flags |= CGEventFlags::CGEventFlagAlternate,
            "ctrl" | "control" | "⌃" => flags |= CGEventFlags::CGEventFlagControl,
            "" => {}
            anderes => {
                code = Some(
                    tasten_code(anderes)
                        .ok_or_else(|| format!("Unbekannte Taste in „{kombi}“: {anderes}"))?,
                );
            }
        }
    }
    let code = code.ok_or_else(|| format!("Keine Haupttaste in „{kombi}“"))?;
    let Some(q) = quelle() else {
        return Err("Keine Ereignisquelle".into());
    };
    for unten in [true, false] {
        if let Ok(e) = CGEvent::new_keyboard_event(q.clone(), code, unten) {
            e.set_flags(flags);
            e.post(CGEventTapLocation::HID);
        }
        std::thread::sleep(Duration::from_millis(24));
    }
    Ok(())
}
