//! Der Arbeitsfaden eines Auftrags: sehen, planen, treffen, handeln.
//!
//! Jeder Lauf hat eine Nummer und einen eigenen Stopp-Schalter. Was ein alter
//! Lauf noch meldet, verwirft das Fenster; seinen Schalter legt niemand mehr um.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

use ghost_oberflaeche::egui;

use crate::bildschirm::{self, Bild};
use crate::llm::{self, Aktion, Fund, Lage};
use crate::modell::{Einstellungen, Zustand};
use crate::overlay::Figur;
use crate::system::{self, Element};

/// So viele Bedienelemente bekommt das planende Modell höchstens zu lesen.
const MAX_ELEMENTE: usize = 120;
/// Bedenkzeit vor allem, was sich schlecht zurücknehmen lässt.
const BEDENKZEIT: Duration = Duration::from_secs(3);
/// Kurz Luft zwischen zwei Aktionen, damit die App den Fokus setzen kann.
const ZWISCHEN_AKTIONEN: Duration = Duration::from_millis(60);
/// So lange bekommt eine App, die noch gar nicht reagiert hat.
const REAKTION: Duration = Duration::from_millis(250);
/// So weit darf ein genanntes Element neben dem genannten Punkt liegen
/// (Anteil der Bildbreite), wenn sein Name nicht zur Beschreibung passt.
const ELEMENT_ABSTAND: f64 = 0.12;
/// Passt der Name, darf der geschätzte Punkt weiter daneben liegen.
const NAMENS_ABSTAND: f64 = 0.3;

/// Was der Arbeitsfaden ans Fenster meldet.
pub enum Meldung {
    Zustand(Zustand),
    Schritt {
        nummer: u32,
        titel: &'static str,
        text: String,
    },
    /// Bühne fürs Bildschirmfoto ausblenden; der Empfänger bekommt ein
    /// Zeichen, sobald ein Bild ohne Bühne gezeichnet ist.
    FotoBitte(Sender<()>),
    FotoFertig,
    /// Zeiger zum Punkt fahren und melden, wenn er da ist.
    FahreZu {
        x: f64,
        y: f64,
        fertig: Sender<()>,
    },
    Geklickt {
        x: f64,
        y: f64,
    },
    Zeichnen(Vec<Figur>),
    /// Der Vorlauf ist durch, vielleicht mit einem Plan.
    VorlaufFertig(Option<Vorplan>),
}

/// Ein Plan samt dem Blick, auf dem er beruht.
pub struct Vorplan {
    pub text: String,
    pub wann: Instant,
    plan: Vec<Aktion>,
    blick: Blick,
}

impl Vorplan {
    /// Passt der Plan noch zum fertigen Auftrag und zum Bildschirm?
    pub fn gilt_fuer(&self, aufgabe: &str) -> bool {
        self.wann.elapsed() < Duration::from_secs(5)
            && gleicher_auftrag(&self.text, aufgabe)
            && !matches!(self.plan.first(), None | Some(Aktion::Warten { .. }))
    }
}

struct Blick {
    bild: Bild,
    elemente: Vec<Element>,
}

/// Was ein Lauf wissen muss.
pub struct Auftrag {
    pub aufgabe: String,
    pub vorher: Vec<String>,
    pub e: Einstellungen,
    pub vorplan: Option<Vorplan>,
    /// Vor dem ersten Blick warten (die Ziel-App kommt gerade erst nach vorn).
    pub verzug: Duration,
}

/// Die Verbindung eines Laufs zum Fenster.
#[derive(Clone)]
pub struct Draht {
    pub nummer: u64,
    pub stoppen: Arc<AtomicBool>,
    /// Steht, solange Ghost selbst Maus und Tastatur bedient: Dann ist eine
    /// Bewegung nicht der Mensch.
    pub handelt: Arc<AtomicBool>,
    pub tx: Sender<(u64, Meldung)>,
    pub ctx: egui::Context,
}

impl Draht {
    fn melden(&self, m: Meldung) {
        let _ = self.tx.send((self.nummer, m));
        self.ctx.request_repaint();
    }

    fn gestoppt(&self) -> bool {
        self.stoppen.load(Ordering::SeqCst)
    }

    fn schritt(&self, nummer: u32, titel: &'static str, text: impl Into<String>) {
        self.melden(Meldung::Schritt {
            nummer,
            titel,
            text: text.into(),
        });
    }

    /// Wartet, bricht aber sofort ab, wenn gestoppt wurde.
    fn warten(&self, dauer: Duration) {
        let ende = Instant::now() + dauer;
        while !self.gestoppt() {
            let rest = ende.saturating_duration_since(Instant::now());
            if rest.is_zero() {
                return;
            }
            std::thread::sleep(rest.min(Duration::from_millis(40)));
        }
    }

    /// Zeiger zum Punkt fahren und warten, bis er angekommen ist.
    fn fahren(&self, x: f64, y: f64) {
        let (fertig, warten) = channel();
        self.melden(Meldung::FahreZu { x, y, fertig });
        let _ = warten.recv_timeout(Duration::from_millis(1500));
    }

    /// Führt eine echte Eingabe aus und hält sie als eigene kenntlich.
    fn handeln<T>(&self, tat: impl FnOnce() -> T) -> T {
        self.handelt.store(true, Ordering::SeqCst);
        let aus = tat();
        std::thread::sleep(Duration::from_millis(80));
        self.handelt.store(false, Ordering::SeqCst);
        aus
    }
}

/// Ist die App im Vordergrund gesperrt? Groß/klein egal; ein Eintrag trifft
/// die Bundle-ID selbst, einen Anfang oder ein Stück davon.
pub fn gesperrt(bundle: &str, sperrliste: &[String]) -> bool {
    let b = bundle.to_lowercase();
    sperrliste.iter().any(|eintrag| {
        let e = eintrag.trim().to_lowercase();
        !e.is_empty() && b.contains(&e)
    })
}

fn sperre_pruefen(e: &Einstellungen) -> Result<(), String> {
    if system::gesperrt() {
        return Err("Der Bildschirm ist gesperrt. Ghost tut nichts.".into());
    }
    // Sonst gälte die Prüfung Ghosts eigenem Fenster statt dem Programm dahinter.
    system::platz_machen()?;
    if e.sperrliste.is_empty() {
        return Ok(());
    }
    // Weiß Ghost nicht, was vorn ist, kann er die Sperrliste nicht einhalten.
    match system::vordergrund_app()? {
        Some(b) if gesperrt(&b, &e.sperrliste) => Err(format!(
            "„{b}“ ist gesperrt. Dort sieht und tut Ghost nichts."
        )),
        _ => Ok(()),
    }
}

/// Derselbe Auftrag bis auf Groß/klein und Satzzeichen?
pub fn gleicher_auftrag(a: &str, b: &str) -> bool {
    let nur = |t: &str| -> String {
        t.chars()
            .filter(|c| c.is_alphanumeric())
            .flat_map(char::to_lowercase)
            .collect()
    };
    nur(a) == nur(b)
}

/// Einmal hinsehen: Bildschirmfoto ohne Bühne und die Bedienelemente.
fn hinsehen(d: &Draht, e: &Einstellungen) -> Result<Blick, String> {
    sperre_pruefen(e)?;
    let (ack, bereit) = channel();
    d.melden(Meldung::FotoBitte(ack));
    // Ohne Zeichen (Fenster hängt oder Lauf ist veraltet) gibt es kein Foto:
    // Die Bühne darf nie im Bild sein.
    let frei = bereit.recv_timeout(Duration::from_millis(1500)).is_ok();
    let bild = if frei {
        std::thread::sleep(Duration::from_millis(60));
        bildschirm::aufnehmen()
    } else {
        Err("Die Bühne ließ sich nicht ausblenden.".into())
    };
    d.melden(Meldung::FotoFertig);
    let blick = Blick {
        bild: bild?,
        elemente: system::elemente(MAX_ELEMENTE),
    };
    // Inzwischen kann ein gesperrtes Programm nach vorn gekommen sein. Dann
    // verlässt das Bild diese Funktion nicht.
    sperre_pruefen(e)?;
    Ok(blick)
}

fn planen(
    a: &Auftrag,
    blick: &Blick,
    verlauf: &[String],
    unfertig: bool,
) -> Result<Vec<Aktion>, String> {
    let lage = Lage {
        aufgabe: &a.aufgabe,
        vorher: &a.vorher,
        verlauf,
        elemente: &blick.elemente,
        unfertig,
    };
    let plan = llm::plan_lesen(&llm::fragen(&a.e, &lage, &blick.bild)?)?;
    Ok(plan
        .into_iter()
        .map(|x| x.in_pixel(a.e.koordinaten, blick.bild.breite, blick.bild.hoehe))
        .collect())
}

/// Steht der Name des Elements als ganze Wörter in der Beschreibung?
fn name_in(name: &str, ziel: &str) -> bool {
    let woerter = |t: &str| -> Vec<String> {
        t.to_lowercase()
            .split(|c: char| !c.is_alphanumeric())
            .filter(|w| !w.is_empty())
            .map(str::to_owned)
            .collect()
    };
    let (name, ziel) = (woerter(name), woerter(ziel));
    !name.is_empty() && ziel.windows(name.len()).any(|w| w == name)
}

/// Die exakte Lage eines Bedienelements in Bildpixeln, so wie macOS sie kennt.
/// Mit Nummer, wenn Name oder Lage dazu passen; ohne Nummer nur, wenn genau
/// ein Element in der Gegend so heißt.
fn element_ort(
    blick: &Blick,
    nr: Option<usize>,
    ziel: &str,
    punkt: (f64, f64),
) -> Option<(f64, f64)> {
    let ort = |e: &Element| blick.bild.pixel(e.mitte.0, e.mitte.1);
    let nahe = |e: &Element, anteil: f64| {
        let (x, y) = ort(e);
        (x - punkt.0).hypot(y - punkt.1) <= anteil * blick.bild.breite as f64
    };
    if let Some(e) = nr.and_then(|nr| blick.elemente.get(nr)) {
        if name_in(&e.name, ziel) || nahe(e, ELEMENT_ABSTAND) {
            return Some(ort(e));
        }
    }
    let mut passend = blick
        .elemente
        .iter()
        .filter(|e| name_in(&e.name, ziel) && nahe(e, NAMENS_ABSTAND));
    match (passend.next(), passend.next()) {
        (Some(e), None) => Some(ort(e)),
        _ => None,
    }
}

/// Macht aus einem Klick einen genauen Klick: zuerst macOS fragen, dann im
/// scharfen Ausschnitt nachsehen. `None`: Das Ziel ist dort nicht.
fn verorten(
    d: &Draht,
    nummer: u32,
    mut aktion: Aktion,
    blick: &Blick,
    e: &Einstellungen,
) -> Option<Aktion> {
    let Aktion::Klicken {
        x,
        y,
        ziel,
        element,
        ..
    } = &mut aktion
    else {
        return Some(aktion);
    };
    let beschreibung = ziel.as_deref().unwrap_or_default();
    if let Some(ort) = element_ort(blick, *element, beschreibung, (*x, *y)) {
        (*x, *y) = ort;
        d.schritt(
            nummer,
            "Trifft",
            format!("exakt, {} kennt die Stelle", system::TEXTE.system),
        );
    } else if e.nachsehen && !beschreibung.is_empty() {
        let start = Instant::now();
        match llm::nachsehen(e, beschreibung, &blick.bild, (*x, *y)) {
            Ok(Fund::Da(nx, ny)) => {
                let weit = (nx - *x).hypot(ny - *y);
                (*x, *y) = (nx, ny);
                d.schritt(
                    nummer,
                    "Trifft",
                    format!("um {weit:.0} Pixel verbessert in {:.1?}", start.elapsed()),
                );
            }
            Ok(Fund::Fehlt) => {
                d.schritt(nummer, "Trifft", "nicht zu sehen, schaut neu hin");
                return None;
            }
            Err(f) => d.schritt(nummer, "Trifft", format!("nach Augenmaß ({f})")),
        }
    }
    Some(aktion)
}

/// Der Lauf: bis fertig, gestoppt oder zu lang.
pub fn laufen(d: Draht, mut a: Auftrag) {
    let ende = match schleife(&d, &mut a) {
        Ok(z) => z,
        Err(_) if d.gestoppt() => Zustand::Gestoppt,
        Err(f) => Zustand::Fehler(f),
    };
    d.melden(Meldung::Zustand(ende));
}

fn schleife(d: &Draht, a: &mut Auftrag) -> Result<Zustand, String> {
    let mut verlauf: Vec<String> = Vec::new();
    let hoechstens = a.e.max_schritte.max(1);
    // Das Bild vor den letzten Aktionen: Sieht das nächste genauso aus, hat
    // die App noch nicht reagiert.
    let mut zuletzt: Option<Bild> = None;
    d.warten(a.verzug);
    for nummer in 1..=hoechstens {
        if d.gestoppt() {
            return Ok(Zustand::Gestoppt);
        }
        d.melden(Meldung::Zustand(Zustand::Laeuft {
            schritt: nummer,
            von: hoechstens,
        }));
        let (plan, blick) = match a.vorplan.take() {
            Some(v) => {
                d.schritt(nummer, "Plan", "schon beim Zuhören gemacht");
                (v.plan, v.blick)
            }
            None => {
                let start = Instant::now();
                let mut blick = hinsehen(d, &a.e)?;
                if zuletzt.take().is_some_and(|alt| alt.wie(&blick.bild)) {
                    d.warten(REAKTION);
                    blick = hinsehen(d, &a.e)?;
                }
                d.schritt(
                    nummer,
                    "Sieht",
                    format!(
                        "{}×{}, {} Bedienelemente, {:.1?}",
                        blick.bild.breite,
                        blick.bild.hoehe,
                        blick.elemente.len(),
                        start.elapsed()
                    ),
                );
                let start = Instant::now();
                let plan = planen(a, &blick, &verlauf, false)?;
                d.schritt(
                    nummer,
                    "Plan",
                    format!("{} Schritte in {:.1?}", plan.len(), start.elapsed()),
                );
                (plan, blick)
            }
        };
        for aktion in plan {
            if d.gestoppt() {
                return Ok(Zustand::Gestoppt);
            }
            if let Aktion::Fertig { antwort } = aktion {
                return Ok(Zustand::Fertig(antwort));
            }
            if aktion.schreibt() {
                if !a.e.schreiben {
                    return Err("Ghost darf Maus und Tastatur noch nicht bedienen. Schalte es im Menü oben ein.".into());
                }
                sperre_pruefen(&a.e)?;
            }
            let Some(aktion) = verorten(d, nummer, aktion, &blick, &a.e) else {
                // Lieber neu hinsehen als danebenklicken.
                verlauf.push(
                    "Das Ziel war an der genannten Stelle nicht zu sehen, kein Klick.".into(),
                );
                break;
            };
            if d.gestoppt() {
                return Ok(Zustand::Gestoppt);
            }
            if aktion.heikel() {
                d.schritt(
                    nummer,
                    "Gleich",
                    format!("{} — Maus bewegen oder 2× Esc zum Abbrechen", aktion.kurz()),
                );
                d.warten(BEDENKZEIT);
                // In drei Sekunden kann eine andere App nach vorn kommen.
                sperre_pruefen(&a.e)?;
            }
            d.schritt(nummer, "Tut", aktion.kurz());
            ausfuehren(d, &aktion, &blick.bild)?;
            if d.gestoppt() {
                return Ok(Zustand::Gestoppt);
            }
            verlauf.push(aktion.kurz());
            d.warten(ZWISCHEN_AKTIONEN);
        }
        zuletzt = Some(blick.bild);
    }
    Err("Zu viele Schritte, abgebrochen.".into())
}

fn ausfuehren(d: &Draht, aktion: &Aktion, bild: &Bild) -> Result<(), String> {
    match aktion {
        Aktion::Klicken {
            x,
            y,
            taste,
            doppelt,
            ..
        } => {
            let (px, py) = bild.punkt(*x, *y);
            d.fahren(px, py);
            if d.gestoppt() {
                return Ok(());
            }
            let rechts = taste.as_deref() == Some("rechts");
            d.melden(Meldung::Geklickt { x: px, y: py });
            d.handeln(|| system::klick(px, py, rechts, *doppelt))?;
        }
        Aktion::Tippen { text } => d.handeln(|| system::tippen(text, &|| !d.gestoppt()))?,
        Aktion::Taste { kombi, .. } => d.handeln(|| system::taste(kombi))?,
        Aktion::Scrollen { x, y, dy } => {
            let (px, py) = bild.punkt(*x, *y);
            d.fahren(px, py);
            if !d.gestoppt() {
                d.handeln(|| system::scrollen(px, py, *dy))?;
            }
        }
        Aktion::Ziehen { von, nach } => {
            let von = bild.punkt(von[0], von[1]);
            let nach = bild.punkt(nach[0], nach[1]);
            d.fahren(von.0, von.1);
            if !d.gestoppt() {
                d.handeln(|| system::ziehen(von, nach))?;
                d.melden(Meldung::Geklickt {
                    x: nach.0,
                    y: nach.1,
                });
            }
        }
        Aktion::Warten { ms } => d.warten(Duration::from_millis(ms.unwrap_or(400).min(5000))),
        Aktion::Zeichnen { formen } => {
            d.melden(Meldung::Zeichnen(figuren(formen, bild)));
            d.warten(Duration::from_millis(900));
        }
        Aktion::Fertig { .. } => {}
    }
    Ok(())
}

fn figuren(formen: &[llm::Form], bild: &Bild) -> Vec<Figur> {
    let punkt_pro_bildpixel = bild.punkte.0 / bild.breite as f64;
    formen
        .iter()
        .map(|f| match f {
            llm::Form::Kreis { x, y, r } => Figur::Kreis {
                mitte: bild.punkt(*x, *y),
                r: r * punkt_pro_bildpixel,
            },
            llm::Form::Rechteck { x, y, w, h } => {
                let (x1, y1) = bild.punkt(*x, *y);
                let (x2, y2) = bild.punkt(*x + *w, *y + *h);
                Figur::Rechteck {
                    links: x1.min(x2),
                    oben: y1.min(y2),
                    breite: (x2 - x1).abs(),
                    hoehe: (y2 - y1).abs(),
                }
            }
            llm::Form::Pfeil { von, nach } => Figur::Pfeil {
                von: bild.punkt(von[0], von[1]),
                nach: bild.punkt(nach[0], nach[1]),
            },
            llm::Form::Linie { von, nach } => Figur::Linie {
                von: bild.punkt(von[0], von[1]),
                nach: bild.punkt(nach[0], nach[1]),
            },
            llm::Form::Text { x, y, text } => Figur::Text {
                ort: bild.punkt(*x, *y),
                text: text.clone(),
            },
        })
        .collect()
}

/// Der Vorlauf: plant, während noch gesprochen wird, und fährt den Zeiger
/// schon hin. Er klickt, tippt und scrollt nie — der Satz kann noch kippen
/// („klick auf Löschen … nein, doch nicht“).
pub fn vorlaufen(d: Draht, a: Auftrag) {
    let plan = (|| {
        let blick = hinsehen(&d, &a.e).ok()?;
        let plan = planen(&a, &blick, &[], true).ok()?;
        if let Some(Aktion::Klicken { x, y, .. }) = plan.first() {
            let (px, py) = blick.bild.punkt(*x, *y);
            d.fahren(px, py);
        }
        Some(Vorplan {
            text: a.aufgabe.clone(),
            wann: Instant::now(),
            plan,
            blick,
        })
    })();
    d.melden(Meldung::VorlaufFertig(plan));
}

/// Zeigt die Bühne ohne Modell, Foto und Eingaben (`--vorfuehrung`).
pub fn vorfuehren(d: Draht) {
    d.warten(Duration::from_millis(800));
    d.melden(Meldung::Zustand(Zustand::Laeuft { schritt: 1, von: 1 }));
    for (x, y, text) in [
        (420.0, 300.0, "klicken: Ordner Downloads"),
        (900.0, 520.0, "klicken: Knopf Öffnen"),
    ] {
        d.schritt(1, "Tut", text);
        d.fahren(x, y);
        d.melden(Meldung::Geklickt { x, y });
        d.warten(Duration::from_millis(1500));
    }
    d.melden(Meldung::Zeichnen(vec![Figur::Kreis {
        mitte: (900.0, 520.0),
        r: 40.0,
    }]));
    d.warten(Duration::from_secs(3));
    d.melden(Meldung::Zustand(Zustand::Fertig(
        "So sieht das aus.".into(),
    )));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sperrliste_trifft_app_und_ignoriert_gross_klein() {
        let liste = vec!["com.1password.1password".to_string()];
        assert!(gesperrt("COM.1PASSWORD.1PASSWORD", &liste));
        assert!(gesperrt("com.1password.1password.helper", &liste));
        assert!(!gesperrt("com.apple.Safari", &liste));
        assert!(!gesperrt("com.apple.Safari", &["".to_string()]));
    }

    #[test]
    fn satzzeichen_aendern_den_auftrag_nicht() {
        assert!(gleicher_auftrag("öffne den Finder", "Öffne den Finder."));
        assert!(!gleicher_auftrag(
            "Klick auf Löschen",
            "Klick auf Löschen, nein"
        ));
    }

    fn blick() -> Blick {
        Blick {
            bild: Bild {
                jpeg: Vec::new(),
                breite: 1000,
                hoehe: 500,
                punkte: (2000.0, 1000.0),
                voll: Default::default(),
            },
            elemente: vec![Element {
                art: "Knopf",
                name: "OK".into(),
                mitte: (400.0, 200.0),
            }],
        }
    }

    #[test]
    fn ein_element_verbessert_den_punkt_aber_nicht_um_jeden_preis() {
        let b = blick();
        let ort = |nr, p| element_ort(&b, Some(nr), "", p);
        assert_eq!(ort(0, (230.0, 90.0)), Some((200.0, 100.0)));
        assert_eq!(ort(0, (900.0, 400.0)), None);
        assert_eq!(ort(7, (200.0, 100.0)), None);
    }

    #[test]
    fn der_name_zaehlt_mehr_als_der_geschaetzte_punkt() {
        let mut b = blick();
        let fern = (900.0, 400.0);
        // Nummer und Name stimmen: Dann ist nur der Punkt falsch.
        assert_eq!(
            element_ort(&b, Some(0), "Knopf OK unten", fern),
            Some((200.0, 100.0))
        );
        // Ohne Nummer genügt ein eindeutiger Name in der Nähe …
        let nah = (400.0, 200.0);
        assert_eq!(element_ort(&b, None, "Knopf OK", nah), Some((200.0, 100.0)));
        assert_eq!(element_ort(&b, None, "Knopf OKAY", nah), None);
        assert_eq!(element_ort(&b, None, "Knopf OK", fern), None);
        // … aber nicht, wenn er zweimal vorkommt.
        b.elemente.push(b.elemente[0].clone());
        assert_eq!(element_ort(&b, None, "Knopf OK", nah), None);
    }

    #[test]
    fn ein_vorplan_gilt_nur_frisch_und_fuer_denselben_satz() {
        let mut v = Vorplan {
            text: "Klick auf OK".into(),
            wann: Instant::now(),
            plan: vec![Aktion::Taste {
                kombi: "return".into(),
                heikel: false,
            }],
            blick: blick(),
        };
        assert!(v.gilt_fuer("klick auf ok."));
        assert!(!v.gilt_fuer("klick auf ok und dann schließen"));
        v.plan = vec![Aktion::Warten { ms: None }];
        assert!(!v.gilt_fuer("klick auf ok"));
    }
}
