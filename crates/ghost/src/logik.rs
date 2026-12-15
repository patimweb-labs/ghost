//! Führt Aktionen aus. Der Lauf einer Aufgabe hat einen eigenen Faden; was er
//! meldet, kommt als `Meldung` zurück ins Fenster. Der Stopp-Schalter ist ein
//! gemeinsames Flag, das jede Aktion vor dem Senden prüft.
//!
//! Die Bühne (Zeiger, Ring, Leiste) läuft im Fensterfaden: Der Arbeitsfaden
//! bittet um eine Fahrt, wartet, bis der Zeiger angekommen ist, und klickt
//! erst dann — wie im quiver-browser.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

use ghost_oberflaeche::egui;
use ghost_oberflaeche::thema::{self, Thema};

use crate::ansicht;
use crate::bildschirm::{self, Bild};
use crate::llm::{self, Aktion as SchrittAktion};
use crate::modell::{Aktion, Einstellungen, Freigaben, Modell, Zustand};
use crate::overlay::{self, Figur, Overlay};
use crate::system;

/// Was der Arbeitsfaden ans Fenster meldet.
pub enum Meldung {
    Zustand(Zustand),
    Schritt {
        nummer: u32,
        titel: String,
        text: String,
    },
    /// Bühne fürs Bildschirmfoto ausblenden; der Empfänger bekommt ein
    /// Zeichen, sobald ein Bild ohne Bühne gezeichnet ist.
    FotoBitte(Sender<()>),
    /// Bild ist gemacht, Bühne darf wieder.
    FotoFertig,
    /// Zeiger zum Punkt fahren und melden, wenn er da ist.
    FahreZu {
        x: f64,
        y: f64,
        fertig: Sender<()>,
    },
    /// Klick am Punkt zeigen.
    Geklickt {
        x: f64,
        y: f64,
    },
    /// Formen auf den Bildschirm zeichnen.
    Zeichnen(Vec<Figur>),
    /// Vorlauf: Bühne zeigen (ohne dass eine Aufgabe läuft).
    Vorlauf,
    /// Vorlauf vorbei.
    VorlaufFertig,
}

pub struct App {
    pub m: Modell,
    tx: Sender<Meldung>,
    empf: Receiver<Meldung>,
    stoppen: Arc<AtomicBool>,
    thema_jetzt: Thema,
    letzte_pruefung: Instant,
    overlay: Overlay,
    foto_ack: Option<Sender<()>>,
    ohne_buehne_gezeichnet: bool,
    fahrt_fertig: Option<Sender<()>>,
    ctx: egui::Context,
    /// Was zuletzt im Auftragsfeld stand (für den Vorlauf).
    letzte_aufgabe: String,
    /// Wann sich der Auftrag zuletzt geändert hat.
    aufgabe_geaendert: Option<Instant>,
    /// Läuft gerade ein Vorlauf?
    vorlauf_laeuft: bool,
    /// Wofür der letzte Vorlauf gestartet wurde.
    vorlauf_text: String,
}

impl App {
    pub fn neu(ctx: &egui::Context) -> Self {
        ghost_oberflaeche::einrichten(ctx);
        let einstellungen = Einstellungen::laden();
        let thema_jetzt = einstellungen.thema();
        thema::anwenden(ctx, thema_jetzt);
        let freigaben = freigaben_lesen();
        let m = Modell::neu(einstellungen, freigaben);
        let (tx, empf) = channel();
        App {
            m,
            tx,
            empf,
            stoppen: Arc::new(AtomicBool::new(false)),
            thema_jetzt,
            letzte_pruefung: Instant::now(),
            overlay: Overlay::default(),
            foto_ack: None,
            ohne_buehne_gezeichnet: false,
            fahrt_fertig: None,
            ctx: ctx.clone(),
            letzte_aufgabe: String::new(),
            aufgabe_geaendert: None,
            vorlauf_laeuft: false,
            vorlauf_text: String::new(),
        }
    }

    /// Läuft einmal je Bild: Meldungen einsammeln, Zeiger fortschreiben,
    /// Freigaben nachprüfen.
    pub fn takt(&mut self, ctx: &egui::Context) {
        while let Ok(meldung) = self.empf.try_recv() {
            match meldung {
                Meldung::Zustand(z) => {
                    if z.laeuft() {
                        self.overlay.an = true;
                    } else {
                        self.overlay.beenden();
                    }
                    self.m.zustand = z;
                }
                Meldung::Vorlauf => {
                    self.overlay.an = true;
                    ctx.request_repaint();
                }
                Meldung::VorlaufFertig => {
                    self.vorlauf_laeuft = false;
                    ctx.request_repaint();
                }
                Meldung::Schritt {
                    nummer,
                    titel,
                    text,
                } => {
                    self.overlay.schritt = format!("{titel}: {text}");
                    self.m.logs(nummer, titel, text);
                }
                Meldung::FotoBitte(sender) => {
                    self.overlay.versteckt = true;
                    self.ohne_buehne_gezeichnet = false;
                    self.foto_ack = Some(sender);
                    ctx.request_repaint();
                }
                Meldung::FotoFertig => {
                    self.overlay.versteckt = false;
                    ctx.request_repaint();
                }
                Meldung::FahreZu { x, y, fertig } => {
                    self.overlay.fahren(x, y);
                    if self.overlay.fahrt_aktiv() {
                        self.fahrt_fertig = Some(fertig);
                        ctx.request_repaint();
                    } else {
                        let _ = fertig.send(());
                    }
                }
                Meldung::Geklickt { x, y } => {
                    self.overlay.klick(x, y);
                    ctx.request_repaint();
                }
                Meldung::Zeichnen(figuren) => {
                    self.overlay.zeichne(figuren);
                    ctx.request_repaint();
                }
            }
        }

        // Ein Bild ohne Bühne ist gezeichnet: jetzt darf der Arbeitsfaden
        // das Bildschirmfoto machen.
        if self.ohne_buehne_gezeichnet {
            if let Some(ack) = self.foto_ack.take() {
                let _ = ack.send(());
            }
        }

        self.overlay.takt();
        if self.overlay.fahrt_aktiv() {
            ctx.request_repaint();
        } else if let Some(fertig) = self.fahrt_fertig.take() {
            let _ = fertig.send(());
        }

        if self.letzte_pruefung.elapsed() >= Duration::from_millis(500) {
            self.letzte_pruefung = Instant::now();
            let jetzt = freigaben_lesen();
            if jetzt != self.m.freigaben {
                self.m.freigaben = jetzt;
            }
        }
        // Zeichnungen ausblenden lassen, dann die Bühne zumachen.
        if !self.m.zustand.laeuft()
            && !self.vorlauf_laeuft
            && self.overlay.an
            && !self.overlay.in_bewegung()
        {
            self.overlay.beenden();
        }

        // Vorlauf: Der Auftrag steht noch halb im Feld — schon mal fragen, ob
        // eine Aktion sicher ist. Kurz warten, damit nicht jeder Tastendruck
        // eine Anfrage kostet.
        if self.m.einstellungen.vorlauf
            && !self.m.zustand.laeuft()
            && !self.vorlauf_laeuft
            && self.m.freigaben.vollstaendig()
            && !self.m.einstellungen.schluessel.trim().is_empty()
            && self.m.aufgabe.trim().chars().count() >= 4
        {
            let faellig = self
                .aufgabe_geaendert
                .is_some_and(|t| t.elapsed() >= Duration::from_millis(700));
            if faellig && self.vorlauf_text != self.m.aufgabe.trim() {
                self.vorlauf_text = self.m.aufgabe.trim().to_owned();
                self.aufgabe_geaendert = None;
                self.vorlauf_laeuft = true;
                let aufgabe = self.vorlauf_text.clone();
                let e = self.m.einstellungen.clone();
                let stoppen = self.stoppen.clone();
                let tx = self.tx.clone();
                let ctx = self.ctx.clone();
                std::thread::spawn(move || vorlauf_lauf(aufgabe, e, stoppen, tx, ctx));
            }
        }

        if self.m.zustand.laeuft() || self.vorlauf_laeuft || self.overlay.in_bewegung() {
            ctx.request_repaint_after(Duration::from_millis(80));
        } else {
            ctx.request_repaint_after(Duration::from_millis(500));
        }
    }

    pub fn zeichnen(&mut self, ui: &mut egui::Ui) {
        let ctx = ui.ctx().clone();
        let farben = self.thema_jetzt.farben();
        let aktionen = ansicht::zeichnen(ui, &mut self.m, farben);
        if self.m.aufgabe != self.letzte_aufgabe {
            self.letzte_aufgabe = self.m.aufgabe.clone();
            self.aufgabe_geaendert = Some(Instant::now());
        }
        for a in aktionen {
            self.aktion(a, &ctx);
        }
        // Bühne und Leiste zuletzt, damit sie über allem liegen. Die
        // Funktionen zeichnen nichts, solange die Bühne versteckt ist.
        let gestoppt = overlay::leiste(&ctx, &self.overlay, self.thema_jetzt);
        overlay::buehne(&ctx, &self.overlay);
        if self.overlay.an && self.overlay.versteckt {
            self.ohne_buehne_gezeichnet = true;
            ctx.request_repaint();
        }
        if gestoppt || self.overlay.gestoppt {
            self.overlay.gestoppt = false;
            self.stoppen.store(true, Ordering::Relaxed);
            if self.m.zustand.laeuft() {
                self.m.zustand = Zustand::Gestoppt;
            }
        }
    }

    fn aktion(&mut self, a: Aktion, ctx: &egui::Context) {
        match a {
            Aktion::Start => self.start(),
            Aktion::Stopp => {
                self.stoppen.store(true, Ordering::Relaxed);
                if self.m.zustand.laeuft() {
                    self.m.zustand = Zustand::Gestoppt;
                }
            }
            Aktion::BedienungshilfenAnfragen => {
                system::bedienungshilfen_anfragen();
                self.m.freigaben = freigaben_lesen();
            }
            Aktion::BildschirmAnfragen => {
                system::bildschirm_anfragen();
                self.m.freigaben = freigaben_lesen();
            }
            Aktion::ThemaWaehlen(t) => {
                self.thema_jetzt = t;
                thema::anwenden(ctx, t);
                self.m.einstellungen.thema = t.name().into();
                self.m.einstellungen.speichern();
            }
            Aktion::BereichWaehlen(b) => self.m.bereich = b,
            Aktion::Speichern => self.speichern(),
            Aktion::SchluesselAusPi => {
                if let Some(k) = Einstellungen::schluessel_aus_pi() {
                    self.m.einstellungen.schluessel = k;
                    self.m.einstellungen.speichern();
                }
            }
        }
    }

    fn speichern(&mut self) {
        let liste: Vec<String> = self
            .m
            .sperrliste_text
            .split(',')
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
            .collect();
        self.m.einstellungen.sperrliste = liste;
        self.m.einstellungen.speichern();
    }

    fn start(&mut self) {
        if !self.m.start_erlaubt() {
            return;
        }
        self.m.schritte.clear();
        self.overlay.zuruecksetzen();
        self.vorlauf_text.clear();
        self.aufgabe_geaendert = None;
        self.stoppen.store(false, Ordering::Relaxed);
        self.m.zustand = Zustand::Laeuft {
            schritt: 0,
            von: self.m.einstellungen.max_schritte,
        };
        let aufgabe = self.m.aufgabe.trim().to_owned();
        let e = self.m.einstellungen.clone();
        let stoppen = self.stoppen.clone();
        let tx = self.tx.clone();
        let ctx = self.ctx.clone();
        std::thread::spawn(move || lauf(aufgabe, e, stoppen, tx, ctx));
    }
}

fn freigaben_lesen() -> Freigaben {
    Freigaben {
        bedienungshilfen: system::bedienungshilfen(),
        bildschirm: system::bildschirm_erlaubt(),
    }
}

/// Ist die App im Vordergrund gesperrt? Reihenfolge egal, Groß/klein egal;
/// ein Eintrag trifft die Bundle-ID selbst oder einen Anfang davon.
pub fn gesperrt(bundle: &str, sperrliste: &[String]) -> bool {
    let b = bundle.to_lowercase();
    sperrliste.iter().any(|eintrag| {
        let e = eintrag.trim().to_lowercase();
        !e.is_empty() && (b == e || b.starts_with(&format!("{e}.")) || b.contains(&e))
    })
}

/// Bühne für das Bildschirmfoto ausblenden, warten, bis ein Bild ohne sie
/// gezeichnet ist, und dann das Foto machen.
fn foto_ohne_buehne(tx: &Sender<Meldung>) -> Result<Bild, String> {
    let (ack_tx, ack_rx) = channel();
    let _ = tx.send(Meldung::FotoBitte(ack_tx));
    let _ = ack_rx.recv_timeout(Duration::from_millis(900));
    std::thread::sleep(Duration::from_millis(90));
    let ergebnis = bildschirm::aufnehmen();
    let _ = tx.send(Meldung::FotoFertig);
    ergebnis
}

/// Zeiger zum Punkt fahren und warten, bis er angekommen ist.
fn fahre_zu(tx: &Sender<Meldung>, x: f64, y: f64) {
    let (fertig_tx, fertig_rx) = channel();
    let _ = tx.send(Meldung::FahreZu {
        x,
        y,
        fertig: fertig_tx,
    });
    let _ = fertig_rx.recv_timeout(Duration::from_millis(1500));
}

/// Der Arbeitsfaden: sehen, fragen, handeln — bis fertig oder gestoppt.
fn lauf(
    aufgabe: String,
    e: Einstellungen,
    stoppen: Arc<AtomicBool>,
    tx: Sender<Meldung>,
    ctx: egui::Context,
) {
    let mut verlauf: Vec<String> = Vec::new();
    for nummer in 1..=e.max_schritte.max(1) {
        if stoppen.load(Ordering::Relaxed) {
            let _ = tx.send(Meldung::Zustand(Zustand::Gestoppt));
            return;
        }
        let _ = tx.send(Meldung::Zustand(Zustand::Laeuft {
            schritt: nummer,
            von: e.max_schritte,
        }));
        ctx.request_repaint();

        let bild = match foto_ohne_buehne(&tx) {
            Ok(b) => b,
            Err(fehler) => return melde_fehler(&tx, &ctx, nummer, fehler),
        };
        let _ = tx.send(Meldung::Schritt {
            nummer,
            titel: "Sehen".into(),
            text: format!("{}×{}", bild.breite, bild.hoehe),
        });
        ctx.request_repaint();

        let antwort = match llm::fragen(&e, &aufgabe, &verlauf, &bild, false) {
            Ok(a) => a,
            Err(fehler) => return melde_fehler(&tx, &ctx, nummer, fehler),
        };
        let aktion = match llm::aktion_lesen(&antwort) {
            Ok(a) => a,
            Err(fehler) => return melde_fehler(&tx, &ctx, nummer, fehler),
        };
        let _ = tx.send(Meldung::Schritt {
            nummer,
            titel: "Plan".into(),
            text: aktion.kurz(),
        });
        ctx.request_repaint();

        if stoppen.load(Ordering::Relaxed) {
            let _ = tx.send(Meldung::Zustand(Zustand::Gestoppt));
            return;
        }

        if aktion.schreibt() {
            if !e.schreiben {
                return melde_fehler(
                    &tx,
                    &ctx,
                    nummer,
                    "Maus und Tastatur sind aus. Schalter „Schreiben“ in den Einstellungen einschalten.".into(),
                );
            }
            if let Some(bundle) = system::vordergrund_bundle() {
                if gesperrt(&bundle, &e.sperrliste) {
                    return melde_fehler(
                        &tx,
                        &ctx,
                        nummer,
                        format!("„{bundle}“ steht auf der Sperrliste — dort tut Ghost nichts."),
                    );
                }
            }
        }

        if let Err(fehler) = ausfuehren(&aktion, &bild, &tx, &ctx) {
            return melde_fehler(&tx, &ctx, nummer, fehler);
        }
        verlauf.push(format!("{nummer}: {}", aktion.kurz()));

        if let SchrittAktion::Fertig { antwort } = aktion {
            let _ = tx.send(Meldung::Zustand(Zustand::Fertig(antwort)));
            ctx.request_repaint();
            return;
        }
        std::thread::sleep(Duration::from_millis(350));
    }
    let _ = tx.send(Meldung::Zustand(Zustand::Fehler(
        "Zu viele Schritte — abgebrochen.".into(),
    )));
    ctx.request_repaint();
}

fn melde_fehler(tx: &Sender<Meldung>, ctx: &egui::Context, nummer: u32, fehler: String) {
    let _ = tx.send(Meldung::Schritt {
        nummer,
        titel: "Fehler".into(),
        text: fehler.clone(),
    });
    let _ = tx.send(Meldung::Zustand(Zustand::Fehler(fehler)));
    ctx.request_repaint();
}

fn ausfuehren(
    aktion: &SchrittAktion,
    bild: &Bild,
    tx: &Sender<Meldung>,
    ctx: &egui::Context,
) -> Result<(), String> {
    match aktion {
        SchrittAktion::Klicken {
            x,
            y,
            taste,
            doppelt,
        } => {
            let (px, py) = bild.punkt(*x, *y);
            fahre_zu(tx, px, py);
            let rechts = taste.as_deref() == Some("rechts");
            system::klick(px, py, rechts, *doppelt);
            let _ = tx.send(Meldung::Geklickt { x: px, y: py });
            ctx.request_repaint();
        }
        SchrittAktion::Tippen { text } => system::tippen(text),
        SchrittAktion::Taste { kombi } => system::taste(kombi)?,
        SchrittAktion::Scrollen { x, y, dy } => {
            let (px, py) = bild.punkt(*x, *y);
            fahre_zu(tx, px, py);
            system::scrollen(px, py, *dy);
        }
        SchrittAktion::Ziehen { von, nach } => {
            let (vx, vy) = bild.punkt(von[0], von[1]);
            let (nx, ny) = bild.punkt(nach[0], nach[1]);
            fahre_zu(tx, vx, vy);
            system::ziehen((vx, vy), (nx, ny));
            let _ = tx.send(Meldung::Geklickt { x: nx, y: ny });
            ctx.request_repaint();
        }
        SchrittAktion::Warten { ms } => {
            std::thread::sleep(Duration::from_millis(ms.unwrap_or(400).min(5000)));
        }
        SchrittAktion::Zeichnen { formen } => {
            let punkt_pro_bildpixel = bild.punkte.0 / bild.breite as f64;
            let figuren: Vec<Figur> = formen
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
                .collect();
            let _ = tx.send(Meldung::Zeichnen(figuren));
            ctx.request_repaint();
            std::thread::sleep(Duration::from_millis(900));
        }
        SchrittAktion::Fertig { .. } => {}
    }
    Ok(())
}

/// Der Vorlauf: ein einziger Blick, ob im halben Satz schon eine sichere
/// Aktion steckt. Erlaubt sind nur Klicken, Scrollen und Zeichnen; alles
/// andere heißt „warten“.
fn vorlauf_lauf(
    aufgabe: String,
    e: Einstellungen,
    stoppen: Arc<AtomicBool>,
    tx: Sender<Meldung>,
    ctx: egui::Context,
) {
    let _ = tx.send(Meldung::Vorlauf);
    ctx.request_repaint();
    let ergebnis = (|| -> Result<(SchrittAktion, Bild), String> {
        let bild = foto_ohne_buehne(&tx)?;
        let antwort = llm::fragen(&e, &aufgabe, &[], &bild, true)?;
        let aktion = llm::aktion_lesen(&antwort)?;
        Ok((aktion, bild))
    })();
    if let Ok((aktion, bild)) = ergebnis {
        let sicher = matches!(
            aktion,
            SchrittAktion::Klicken { .. }
                | SchrittAktion::Scrollen { .. }
                | SchrittAktion::Zeichnen { .. }
        );
        if sicher && !stoppen.load(Ordering::Relaxed) {
            let darf = if aktion.schreibt() {
                e.schreiben
                    && system::vordergrund_bundle().is_none_or(|b| !gesperrt(&b, &e.sperrliste))
            } else {
                true
            };
            if darf {
                let _ = tx.send(Meldung::Schritt {
                    nummer: 0,
                    titel: "Vorlauf".into(),
                    text: aktion.kurz(),
                });
                let _ = ausfuehren(&aktion, &bild, &tx, &ctx);
            }
        }
    }
    let _ = tx.send(Meldung::VorlaufFertig);
    ctx.request_repaint();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sperrliste_trifft_app_und_unterbereich() {
        let liste = vec!["com.apple.keychainaccess".to_string()];
        assert!(gesperrt("com.apple.keychainaccess", &liste));
        assert!(!gesperrt("com.apple.Safari", &liste));
        let leer = vec!["".to_string()];
        assert!(!gesperrt("com.apple.Safari", &leer));
    }

    #[test]
    fn sperrliste_ignoriert_gross_klein() {
        let liste = vec!["com.1password.1password".to_string()];
        assert!(gesperrt("COM.1PASSWORD.1PASSWORD", &liste));
    }
}
