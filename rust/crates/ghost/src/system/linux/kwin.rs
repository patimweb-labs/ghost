//! Fragt KWin, was vorn ist. Wayland hat dafür keinen gemeinsamen Weg; KWin
//! antwortet über ein kleines Skript, das per D-Bus zurückruft.

use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Mutex;
use std::time::Duration;

use zbus::blocking::Connection;

const KWIN: &str = "org.kde.KWin";
const PFAD: &str = "/de/weppelmann/ghost";
const NAME: &str = "de.weppelmann.ghost.Ruf";
const NUR_KDE: &str = "Ghost erkennt hier nicht, welches Programm vorn ist, und kann die \
     Sperrliste nicht einhalten. Unterstützt ist KDE Plasma.";

struct Ruf(Sender<(String, String)>);

#[zbus::interface(name = "de.weppelmann.ghost.Ruf")]
impl Ruf {
    fn melden(&self, nummer: String, text: String) {
        let _ = self.0.send((nummer, text));
    }
}

struct Draht {
    bus: Connection,
    antworten: Receiver<(String, String)>,
}

static DRAHT: Mutex<Option<Draht>> = Mutex::new(None);

pub struct Vorn {
    pub klasse: String,
    pub pid: i32,
}

fn verbinden() -> zbus::Result<Draht> {
    let (tx, antworten) = channel();
    let bus = zbus::blocking::connection::Builder::session()?
        .serve_at(PFAD, Ruf(tx))?
        .method_timeout(Duration::from_secs(3))
        .build()?;
    Ok(Draht { bus, antworten })
}

impl Draht {
    /// Führt ein Skript in KWin aus. `RUF(text)` darin meldet eine Antwort.
    fn fragen(&self, skript: &str) -> Result<String, String> {
        static NUMMER: AtomicU32 = AtomicU32::new(0);
        let nr = format!(
            "ghost-{}-{}",
            std::process::id(),
            NUMMER.fetch_add(1, Ordering::SeqCst)
        );
        let ich = self.bus.unique_name().ok_or(NUR_KDE)?;
        let js = format!(
            "function RUF(t) {{ callDBus(\"{ich}\", \"{PFAD}\", \"{NAME}\", \"Melden\", \"{nr}\", String(t)); }}\n{skript}"
        );
        let ordner = std::env::var_os("XDG_RUNTIME_DIR")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(std::env::temp_dir);
        let datei = ordner.join(format!("{nr}.js"));
        std::fs::write(&datei, js).map_err(|e| e.to_string())?;
        let antwort = self.ausfuehren(&datei, &nr);
        let _ = std::fs::remove_file(&datei);
        let _ = self.bus.call_method(
            Some(KWIN),
            "/Scripting",
            Some("org.kde.kwin.Scripting"),
            "unloadScript",
            &(&nr,),
        );
        antwort
    }

    fn ausfuehren(&self, datei: &std::path::Path, nr: &str) -> Result<String, String> {
        let id: i32 = self
            .bus
            .call_method(
                Some(KWIN),
                "/Scripting",
                Some("org.kde.kwin.Scripting"),
                "loadScript",
                &(datei.to_string_lossy(), nr),
            )
            .and_then(|m| m.body().deserialize())
            .map_err(|_| NUR_KDE)?;
        self.bus
            .call_method(
                Some(KWIN),
                format!("/Scripting/Script{id}"),
                Some("org.kde.kwin.Script"),
                "run",
                &(),
            )
            .map_err(|_| NUR_KDE)?;
        loop {
            // Verspätete Antworten früherer Fragen überspringen.
            match self.antworten.recv_timeout(Duration::from_secs(2)) {
                Ok((n, text)) if n == nr => return Ok(text),
                Ok(_) => {}
                Err(_) => return Err("KWin antwortet nicht.".into()),
            }
        }
    }
}

fn mit_draht<T>(tun: impl FnOnce(&Draht) -> Result<T, String>) -> Result<T, String> {
    let mut draht = DRAHT.lock().map_err(|_| NUR_KDE)?;
    if draht.is_none() {
        *draht = Some(verbinden().map_err(|_| NUR_KDE)?);
    }
    draht
        .as_ref()
        .ok_or_else(|| NUR_KDE.to_owned())
        .and_then(tun)
}

pub fn vorn() -> Result<Vorn, String> {
    let text = mit_draht(|d| {
        d.fragen(
            "var w = workspace.activeWindow || workspace.activeClient;\n\
             RUF(w ? w.pid + \" \" + w.resourceClass : \"0 \");",
        )
    })?;
    let (pid, klasse) = text
        .split_once(' ')
        .ok_or("KWin antwortet unverständlich.")?;
    Ok(Vorn {
        klasse: klasse.to_owned(),
        pid: pid.parse().unwrap_or(0),
    })
}

/// Holt ein Fenster von Ghost nach vorn.
pub fn titel_nach_vorn(titel: &'static str) -> Result<(), String> {
    mit_draht(|d| {
        d.fragen(&format!(
            "workspace.windowList().filter(w => String(w.caption) == \"{titel}\")\
             .forEach(w => {{ workspace.activeWindow = w; }});\nRUF(\"\");"
        ))
    })
    .map(drop)
}

/// Ist der Bildschirm gesperrt? Im Zweifel ja.
pub fn gesperrt() -> bool {
    mit_draht(|d| {
        [
            ("org.freedesktop.ScreenSaver", "/ScreenSaver"),
            ("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver"),
        ]
        .into_iter()
        .find_map(|(name, pfad)| {
            d.bus
                .call_method(Some(name), pfad, Some(name), "GetActive", &())
                .and_then(|m| m.body().deserialize::<bool>())
                .ok()
        })
        .ok_or_else(String::new)
    })
    .unwrap_or(true)
}
