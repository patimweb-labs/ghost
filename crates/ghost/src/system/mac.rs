//! Der Mac: Freigaben, Bildschirm, Maus, Tastatur.

use std::time::Duration;

use core_foundation::base::TCFType;
use core_graphics::display::{CGDisplayBounds, CGDisplayPixelsWide, CGMainDisplayID};
use core_graphics::event::{
    CGEvent, CGEventFlags, CGEventTapLocation, CGEventType, CGMouseButton, EventField,
    ScrollEventUnit,
};
use core_graphics::event_source::{CGEventSource, CGEventSourceStateID};
use core_graphics::geometry::CGPoint;
use objc2_app_kit::NSWorkspace;
use unicode_segmentation::UnicodeSegmentation;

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

// MARK: Bildschirm

/// Größe des Hauptbildschirms in logischen Punkten (thread-sicher abfragbar).
pub fn bildschirm_punkte() -> Option<(f64, f64)> {
    // SAFETY: reine Abfrage der Hauptanzeige.
    // SAFETY: reine Abfrage der Hauptanzeige.
    unsafe {
        let id = CGMainDisplayID();
        let r = CGDisplayBounds(id);
        let _pixel = CGDisplayPixelsWide(id);
        Some((r.size.width, r.size.height))
    }
}

pub fn bildschirmfoto(ziel: &std::path::Path) -> Result<(), String> {
    let status = std::process::Command::new("/usr/sbin/screencapture")
        .arg("-x")
        .arg("-t")
        .arg("png")
        .arg(ziel)
        .status()
        .map_err(|e| format!("screencapture ließ sich nicht starten: {e}"))?;
    if !status.success() {
        return Err(format!("screencapture endete mit {status}"));
    }
    Ok(())
}

/// Bundle-ID der App vorn. `None`, wenn sie sich nicht lesen lässt.
pub fn vordergrund_bundle() -> Option<String> {
    let ws = NSWorkspace::sharedWorkspace();
    let app = ws.frontmostApplication()?;
    let id = app.bundleIdentifier()?;
    Some(id.to_string())
}

// MARK: Maus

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

pub fn klick(x: f64, y: f64, rechts: bool, doppelt: bool) {
    let Some(q) = quelle() else { return };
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
}

pub fn ziehen(von: (f64, f64), nach: (f64, f64)) {
    let Some(q) = quelle() else { return };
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
}

pub fn scrollen(x: f64, y: f64, dy: i32) {
    let Some(q) = quelle() else { return };
    bewegen(x, y);
    std::thread::sleep(Duration::from_millis(30));
    if let Ok(e) = CGEvent::new_scroll_event(q, ScrollEventUnit::LINE, 1, dy, 0, 0) {
        e.post(CGEventTapLocation::HID);
    }
}

// MARK: Tastatur

pub fn tippen(text: &str) {
    let Some(q) = quelle() else { return };
    for zeichen in text.graphemes(true) {
        for unten in [true, false] {
            if let Ok(e) = CGEvent::new_keyboard_event(q.clone(), 0, unten) {
                e.set_flags(CGEventFlags::empty());
                e.set_string(zeichen);
                e.post(CGEventTapLocation::Session);
            }
            std::thread::sleep(Duration::from_millis(if unten { 4 } else { 9 }));
        }
    }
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
