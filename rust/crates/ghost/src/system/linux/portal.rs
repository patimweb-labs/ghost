//! Das Desktop-Portal: eine Sitzung für Bild, Maus und Tastatur. Der Nutzer
//! erlaubt sie einmal im Dialog seines Desktops und kann sie dort beenden.

use std::collections::HashMap;
use std::io::Read;
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use zbus::blocking::{Connection, Proxy};
use zbus::zvariant::{DynamicType, OwnedFd, OwnedObjectPath, OwnedValue, Value};

const ZIEL: &str = "org.freedesktop.portal.Desktop";
const PFAD: &str = "/org/freedesktop/portal/desktop";
const FERN: &str = "org.freedesktop.portal.RemoteDesktop";
const BILD: &str = "org.freedesktop.portal.ScreenCast";
/// Unter diesem Namen liegt die Erlaubnis im Schlüsselbund.
pub const KONTO: &str = "bildschirm-freigabe";
const BEENDET: &str = "Die Freigabe für den Bildschirm ist beendet.";

type Optionen<'a> = HashMap<&'a str, Value<'a>>;

pub struct Sitzung {
    bus: Connection,
    pfad: OwnedObjectPath,
    strom: u32,
    /// Ursprung und Größe des geteilten Bildschirms in logischen Punkten.
    pub lage: (i32, i32),
    pub groesse: (i32, i32),
}

static SITZUNG: Mutex<Option<Arc<Sitzung>>> = Mutex::new(None);
static FRAGT: AtomicBool = AtomicBool::new(false);

pub fn sitzung() -> Option<Arc<Sitzung>> {
    SITZUNG.lock().ok()?.clone()
}

pub fn offen() -> Result<Arc<Sitzung>, String> {
    sitzung().ok_or_else(|| BEENDET.to_owned())
}

fn d(e: impl std::fmt::Display) -> String {
    format!("Das Desktop-Portal meldet: {e}")
}

/// Fragt im Hintergrund nach der Freigabe; höchstens ein Dialog zur Zeit.
pub fn starten() {
    if sitzung().is_some() || FRAGT.swap(true, Ordering::SeqCst) {
        return;
    }
    std::thread::spawn(|| {
        match oeffnen() {
            Ok(s) => {
                let s = Arc::new(s);
                if let Ok(mut stand) = SITZUNG.lock() {
                    *stand = Some(s.clone());
                }
                std::thread::spawn(move || ende_abwarten(&s));
            }
            Err(f) => eprintln!("portal: {f}"),
        }
        FRAGT.store(false, Ordering::SeqCst);
    });
}

/// Beendet der Nutzer die Freigabe im Desktop, gilt sie sofort nicht mehr.
fn ende_abwarten(s: &Arc<Sitzung>) {
    if let Ok(p) = Proxy::new(
        &s.bus,
        ZIEL,
        s.pfad.clone(),
        "org.freedesktop.portal.Session",
    ) {
        if let Ok(mut signale) = p.receive_signal("Closed") {
            let _ = signale.next();
        }
    }
    if let Ok(mut stand) = SITZUNG.lock() {
        if stand.as_ref().is_some_and(|x| Arc::ptr_eq(x, s)) {
            *stand = None;
        }
    }
}

/// Ruft eine Portalmethode und wartet auf ihre Antwort (ein eigenes Signal).
fn anfrage<'a, B>(
    bus: &Connection,
    teil: &str,
    methode: &str,
    mut optionen: Optionen<'a>,
    koerper: impl FnOnce(Optionen<'a>) -> B,
) -> Result<HashMap<String, OwnedValue>, String>
where
    B: serde::Serialize + DynamicType,
{
    static NUMMER: AtomicU32 = AtomicU32::new(0);
    let marke = format!(
        "ghost{}_{}",
        std::process::id(),
        NUMMER.fetch_add(1, Ordering::SeqCst)
    );
    let ich = bus
        .unique_name()
        .map(|n| n.trim_start_matches(':').replace('.', "_"))
        .ok_or("Kein Name am Bus")?;
    let antwort = Proxy::new(
        bus,
        ZIEL,
        format!("{PFAD}/request/{ich}/{marke}"),
        "org.freedesktop.portal.Request",
    )
    .map_err(d)?;
    // Zuhören, bevor gefragt wird: Die Antwort kann sofort kommen.
    let mut signale = antwort.receive_signal("Response").map_err(d)?;
    optionen.insert("handle_token", marke.into());
    bus.call_method(Some(ZIEL), PFAD, Some(teil), methode, &koerper(optionen))
        .map_err(d)?;
    let m = signale.next().ok_or(BEENDET)?;
    let (code, werte): (u32, HashMap<String, OwnedValue>) = m.body().deserialize().map_err(d)?;
    if code == 0 {
        Ok(werte)
    } else {
        Err("Die Freigabe wurde abgelehnt.".into())
    }
}

fn oeffnen() -> Result<Sitzung, String> {
    let bus = Connection::session().map_err(d)?;
    // Neuere Portale merken sich die Erlaubnis unter diesem Namen.
    let _ = bus.call_method(
        Some(ZIEL),
        PFAD,
        Some("org.freedesktop.host.portal.Registry"),
        "Register",
        &("de.weppelmann.ghost", Optionen::new()),
    );
    let werte = anfrage(
        &bus,
        FERN,
        "CreateSession",
        HashMap::from([("session_handle_token", "ghost".into())]),
        |o| (o,),
    )?;
    let griff: String = werte
        .get("session_handle")
        .and_then(|w| w.try_clone().ok())
        .and_then(|w| w.try_into().ok())
        .ok_or("Das Portal nennt keine Sitzung.")?;
    let pfad = OwnedObjectPath::try_from(griff).map_err(d)?;
    // Tastatur (1) und Zeiger (2); die Erlaubnis gilt, bis sie widerrufen wird.
    let mut geraete: Optionen =
        HashMap::from([("types", 3u32.into()), ("persist_mode", 2u32.into())]);
    if let Some(alt) = super::geheim::laden(KONTO) {
        geraete.insert("restore_token", alt.into());
    }
    anfrage(&bus, FERN, "SelectDevices", geraete, |o| (&pfad, o))?;
    // Ein ganzer Bildschirm (1), ohne Mauszeiger im Bild (1).
    let quellen = HashMap::from([
        ("types", 1u32.into()),
        ("multiple", false.into()),
        ("cursor_mode", 1u32.into()),
    ]);
    anfrage(&bus, BILD, "SelectSources", quellen, |o| (&pfad, o))?;
    let mut werte = anfrage(&bus, FERN, "Start", HashMap::new(), |o| (&pfad, "", o))?;

    let geraete: u32 = werte
        .remove("devices")
        .and_then(|w| w.try_into().ok())
        .unwrap_or(0);
    if geraete & 3 != 3 {
        return Err("Ghost braucht Maus und Tastatur.".into());
    }
    let stroeme: Vec<(u32, HashMap<String, OwnedValue>)> = werte
        .remove("streams")
        .and_then(|w| w.try_into().ok())
        .unwrap_or_default();
    let (strom, mut mehr) = stroeme
        .into_iter()
        .next()
        .ok_or("Kein Bildschirm geteilt.")?;
    let mut paar = |name: &str| -> Option<(i32, i32)> { mehr.remove(name)?.try_into().ok() };
    let groesse = paar("size")
        .filter(|(b, h)| *b > 0 && *h > 0)
        .ok_or("Das Portal nennt keine Bildschirmgröße.")?;
    let lage = paar("position").unwrap_or((0, 0));
    if let Some(marke) = werte
        .remove("restore_token")
        .and_then(|w| String::try_from(w).ok())
    {
        if let Err(f) = super::geheim::sichern(KONTO, "Ghost: Freigabe für den Bildschirm", &marke)
        {
            eprintln!("portal: {f}");
        }
    }
    Ok(Sitzung {
        bus,
        pfad,
        strom,
        lage,
        groesse,
    })
}

impl Sitzung {
    fn melden<B: serde::Serialize + DynamicType>(&self, m: &str, b: &B) -> Result<(), String> {
        self.bus
            .call_method(Some(ZIEL), PFAD, Some(FERN), m, b)
            .map(drop)
            .map_err(d)
    }

    pub fn zeigen(&self, x: f64, y: f64) -> Result<(), String> {
        let x = x.clamp(0.0, f64::from(self.groesse.0 - 1));
        let y = y.clamp(0.0, f64::from(self.groesse.1 - 1));
        self.melden(
            "NotifyPointerMotionAbsolute",
            &(&self.pfad, Optionen::new(), self.strom, x, y),
        )
    }

    pub fn knopf(&self, knopf: i32, unten: bool) -> Result<(), String> {
        self.melden(
            "NotifyPointerButton",
            &(&self.pfad, Optionen::new(), knopf, u32::from(unten)),
        )
    }

    /// Eine Raste am Mausrad, positiv nach unten.
    pub fn rad(&self, raste: i32) -> Result<(), String> {
        self.melden(
            "NotifyPointerAxisDiscrete",
            &(&self.pfad, Optionen::new(), 0u32, raste),
        )
    }

    fn code(&self, code: i32, unten: bool) -> Result<(), String> {
        self.melden(
            "NotifyKeyboardKeycode",
            &(&self.pfad, Optionen::new(), code, u32::from(unten)),
        )
    }

    /// Drückt die Tasten nacheinander und lässt sie rückwärts wieder los, auch
    /// wenn unterwegs etwas schiefgeht.
    pub fn druecken(&self, codes: &[i32]) -> Result<(), String> {
        let mut ergebnis = Ok(());
        let mut unten = Vec::new();
        for &c in codes {
            ergebnis = self.code(c, true);
            if ergebnis.is_err() {
                break;
            }
            unten.push(c);
        }
        std::thread::sleep(Duration::from_millis(6));
        for &c in unten.iter().rev() {
            let los = self.code(c, false);
            ergebnis = ergebnis.and(los);
        }
        ergebnis
    }
}

/// Ein Standbild des geteilten Bildschirms, geholt mit GStreamer.
pub fn foto() -> Result<image::RgbImage, String> {
    let s = offen()?;
    let m = s
        .bus
        .call_method(
            Some(ZIEL),
            PFAD,
            Some(BILD),
            "OpenPipeWireRemote",
            &(&s.pfad, Optionen::new()),
        )
        .map_err(d)?;
    let griff: OwnedFd = m.body().deserialize().map_err(d)?;
    let nr = griff.as_raw_fd();
    let mut befehl = Command::new("gst-launch-1.0");
    befehl
        .arg("-q")
        .args([
            "pipewiresrc",
            &format!("fd={nr}"),
            &format!("path={}", s.strom),
        ])
        .args(["num-buffers=1", "!", "videoconvert", "!"])
        .args(["jpegenc", "quality=92", "!", "fdsink", "fd=1"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    // SAFETY: Nur fcntl, das ist nach fork erlaubt: Das Kind soll diesen einen
    // Griff behalten.
    unsafe {
        befehl.pre_exec(move || {
            if libc::fcntl(nr, libc::F_SETFD, 0) == -1 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    let mut kind = befehl
        .spawn()
        .map_err(|e| format!("GStreamer fehlt (gst-launch-1.0): {e}"))?;
    let mut aus = kind.stdout.take().ok_or("Kein Bild")?;
    let leser = std::thread::spawn(move || {
        let mut roh = Vec::new();
        aus.read_to_end(&mut roh).map(|_| roh)
    });
    let frist = Instant::now() + Duration::from_secs(6);
    while !leser.is_finished() {
        if Instant::now() > frist {
            let _ = kind.kill();
            let _ = kind.wait();
            return Err("Der Bildschirm liefert kein Bild.".into());
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    let _ = kind.wait();
    let roh = leser
        .join()
        .map_err(|_| "Kein Bild")?
        .map_err(|e| e.to_string())?;
    if roh.is_empty() {
        return Err(
            "GStreamer liefert kein Bild. Ist das PipeWire-Modul für GStreamer installiert?".into(),
        );
    }
    crate::bildschirm::lesen(&roh)
}
