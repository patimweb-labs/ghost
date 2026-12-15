//! Führt Aktionen aus und hält alles zusammen: Menüleiste, Sprechtaste,
//! Zuhören, Läufe, Downloads. Was lange dauert, hat einen eigenen Faden und
//! meldet sich hier zurück; die Darstellung wartet nie.
//!
//! Die Bühne (Zeiger, Ring, Karte) läuft im Fensterfaden: Der Arbeitsfaden
//! bittet um eine Fahrt und klickt erst, wenn der Zeiger da ist.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

use ghost_oberflaeche::egui;
use ghost_oberflaeche::thema::{self, Thema};
use ghost_stimme::aufnahme::{Aufnahme, TARGET_RATE};
use ghost_stimme::katalog::PHONON_25;
use ghost_stimme::ptt::{self, Ereignis, Ptt};
use ghost_stimme::{laden, Erkenner};

use crate::ansicht;
use crate::lauf::{self, Auftrag, Draht, Meldung, Vorplan};
use crate::llm;
use crate::modell::{
    Aktion, Einstellungen, Freigaben, Hoeren, Koordinaten, Ladestand, Modell, Probe, Zustand,
};
use crate::overlay::{self, Eingabe, Karte, Kartenart, Overlay};
use crate::system::{self, Leiste, LeistenBefehl, LeistenStand, Tasten};

/// Fenstertitel der Einrichtung.
const EINRICHTUNG: &str = "Ghost einrichten";
/// So viele Pegel zeigt die Karte.
const PEGEL: usize = 18;
/// So lange bleibt ein Ergebnis stehen.
const ERGEBNIS_ZEIGEN: Duration = Duration::from_secs(7);
/// Sprechpause, nach der der Vorlauf mitdenkt.
const SPRECHPAUSE: Duration = Duration::from_millis(600);
/// So weit muss der Mensch die Maus bewegen, um zu übernehmen (Punkte).
const UEBERNAHME: f64 = 60.0;
/// So lange gilt ein früherer Auftrag als Zusammenhang.
const GEDAECHTNIS: Duration = Duration::from_secs(180);

/// Was Hintergrundfäden außerhalb eines Laufs melden.
enum Nachricht {
    /// Verstandener Text; `fertig` heißt: Taste ist los, das ist alles.
    Gehoert {
        nummer: u64,
        text: Result<String, String>,
        fertig: bool,
    },
    Stimme(Ladestand),
    StimmeDa(Erkenner),
    /// Ergebnis der Probe, mit der Kennung des geprüften Modells.
    Probe(String, Result<(Koordinaten, f64), String>),
    /// Die Modelle des Anbieters unter dieser Adresse.
    Modelle(String, Vec<String>),
}

/// Womit Ghost startet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Beginn {
    Normal,
    /// Zeigt nur die Bühne, ohne Modell, Foto und Eingaben.
    Vorfuehrung,
    /// Führt gleich diesen Auftrag aus (`--auftrag`).
    Auftrag(String),
}

pub struct App {
    pub m: Modell,
    ctx: egui::Context,
    start: Instant,
    thema_jetzt: Thema,
    letzte_pruefung: Instant,
    overlay: Overlay,

    // Der laufende Auftrag.
    lauf_tx: Sender<(u64, Meldung)>,
    lauf_rx: Receiver<(u64, Meldung)>,
    nummer: u64,
    stoppen: Arc<AtomicBool>,
    handelt: Arc<AtomicBool>,
    lauf_seit: Instant,
    maus: Option<(f64, f64)>,
    letztes_esc: Option<Instant>,
    foto_ack: Option<Sender<()>>,
    ohne_buehne_gezeichnet: bool,
    fahrt_fertig: Option<Sender<()>>,
    karte: Option<(Karte, Instant)>,
    /// Früherer Auftrag mit Ergebnis.
    vorher: Option<(Vec<String>, Instant)>,

    // Mitdenken beim Zuhören.
    vorlauf_laeuft: bool,
    vorlauf_text: String,
    vorplan: Option<Vorplan>,
    /// Losgelassen, während der Vorlauf genau diesen Satz noch plant.
    wartet_auf_vorlauf: bool,

    // Zuhören.
    tx: Sender<Nachricht>,
    rx: Receiver<Nachricht>,
    tasten: Option<Tasten>,
    tasten_tx: Sender<Ereignis>,
    tasten_rx: Receiver<Ereignis>,
    ptt: Ptt,
    gehalten_seit: Instant,
    aufnahme: Option<Aufnahme>,
    hoer_nummer: u64,
    erkennt: bool,
    letzte_erkennung: Instant,
    text_geaendert: Instant,
    erkenner: Option<Erkenner>,

    // Drumherum.
    leiste: Option<Leiste>,
    leiste_versucht: bool,
    abbruch: laden::Abbruch,
    /// Für dieses Modell lief die Probe in dieser Sitzung schon von selbst.
    selbst_geprobt: String,
    /// Beim letzten Zeichnen war außer dem Anker noch ein Fenster da.
    fenster_da: bool,
    /// Adresse, deren Modelliste schon geholt ist.
    modelle_von: String,
    /// Thema, in dem die Titelleiste der Einrichtung gefärbt ist.
    titel_thema: Option<Thema>,
    /// Wem der Fokus nach dem Tippen eines Auftrags zusteht.
    fokus_zurueck: Option<i32>,
}

impl App {
    pub fn neu(ctx: &egui::Context, beginn: Beginn) -> Self {
        ghost_oberflaeche::einrichten(ctx);
        let einstellungen = Einstellungen::laden();
        let thema_jetzt = einstellungen.thema();
        thema::anwenden(ctx, thema_jetzt);
        let (lauf_tx, lauf_rx) = channel();
        let (tx, rx) = channel();
        let (tasten_tx, tasten_rx) = channel();
        let jetzt = Instant::now();
        let mut app = App {
            m: Modell::neu(einstellungen, freigaben_lesen()),
            ctx: ctx.clone(),
            start: jetzt,
            thema_jetzt,
            letzte_pruefung: jetzt,
            overlay: Overlay::default(),
            lauf_tx,
            lauf_rx,
            nummer: 0,
            stoppen: Arc::default(),
            handelt: Arc::default(),
            lauf_seit: jetzt,
            maus: None,
            letztes_esc: None,
            foto_ack: None,
            ohne_buehne_gezeichnet: false,
            fahrt_fertig: None,
            karte: None,
            vorher: None,
            vorlauf_laeuft: false,
            vorlauf_text: String::new(),
            vorplan: None,
            wartet_auf_vorlauf: false,
            tx,
            rx,
            tasten: None,
            tasten_tx,
            tasten_rx,
            ptt: Ptt::default(),
            gehalten_seit: jetzt,
            aufnahme: None,
            hoer_nummer: 0,
            erkennt: false,
            letzte_erkennung: jetzt,
            text_geaendert: jetzt,
            erkenner: None,
            leiste: None,
            leiste_versucht: false,
            abbruch: laden::Abbruch::default(),
            selbst_geprobt: String::new(),
            fenster_da: false,
            modelle_von: String::new(),
            titel_thema: None,
            fokus_zurueck: None,
        };
        if beginn == Beginn::Vorfuehrung {
            let d = app.neuer_draht();
            std::thread::spawn(move || lauf::vorfuehren(d));
            return app;
        }
        if let Some(ordner) = stimme_pfad() {
            app.stimme_starten(ordner);
        }
        app.tasten_starten();
        if let Beginn::Auftrag(aufgabe) = beginn {
            app.m.aufgabe = aufgabe;
            app.starten(Duration::from_millis(500));
        }
        app
    }

    /// Läuft einmal je Bild, auch wenn gerade nichts zu sehen ist.
    pub fn takt(&mut self, ctx: &egui::Context) {
        if !self.leiste_versucht {
            // Erst hier läuft die Ereignisschleife von macOS.
            self.leiste_versucht = true;
            let c = ctx.clone();
            self.leiste = Leiste::neu(Arc::new(move || c.request_repaint()));
            system::im_dock(false);
            let schon_beschaeftigt = self.nummer > 0;
            if !schon_beschaeftigt && (self.leiste.is_none() || !self.m.eingerichtet()) {
                self.einrichtung(true);
            }
        }
        self.leiste_takt(ctx);
        self.nachrichten();
        self.lauf_meldungen();
        self.buehne_takt();
        self.tasten_takt();
        self.hoeren_takt();
        self.mensch_takt();
        self.pruefungen();

        let lebendig = self.m.zustand.laeuft()
            || self.vorlauf_laeuft
            || self.overlay.in_bewegung()
            || self.karte_jetzt().is_some();
        if lebendig || self.fenster_da {
            // Ein verdecktes Ankerfenster zeichnet sonst nicht — und räumt
            // auch abgelaufene Karten und geschlossene Fenster nicht weg.
            ctx.send_viewport_cmd(egui::ViewportCommand::RequestPaintWhileHidden);
        }
        if self.overlay.fahrt_aktiv() || self.foto_ack.is_some() {
            ctx.request_repaint();
        } else if lebendig || self.ptt.gehalten() {
            ctx.request_repaint_after(Duration::from_millis(33));
        } else {
            ctx.request_repaint_after(Duration::from_millis(500));
        }
    }

    /// Zeichnet alle Fenster; das Ankerfenster selbst bleibt leer.
    pub fn zeichnen(&mut self, ctx: &egui::Context) {
        let karte = self.karte_jetzt();
        self.fenster_da = self.m.einrichtung_offen
            || self.m.eingabe_offen
            || karte.is_some()
            || self.overlay.in_bewegung();
        if self.m.einrichtung_offen {
            self.einrichtung_zeichnen(ctx);
        }
        if self.m.eingabe_offen {
            match overlay::eingabe(ctx, &mut self.m.aufgabe, self.thema_jetzt) {
                Eingabe::Offen => {}
                Eingabe::Los => self.aktion(Aktion::Start),
                Eingabe::Zu => self.aktion(Aktion::EingabeSchliessen),
            }
        }
        if self.overlay.versteckt {
            self.ohne_buehne_gezeichnet = true;
            ctx.request_repaint();
            return;
        }
        overlay::buehne(ctx, &self.overlay);
        if let Some(k) = karte {
            if overlay::karte(ctx, &k, self.start.elapsed().as_secs_f64()) {
                self.aktion(Aktion::Stopp);
            }
        }
        system::buehne_einrichten();
    }

    fn einrichtung_zeichnen(&mut self, ctx: &egui::Context) {
        let farben = self.thema_jetzt.farben();
        let builder = egui::ViewportBuilder::default()
            .with_title(EINRICHTUNG)
            .with_inner_size([720.0, 600.0])
            .with_min_inner_size([620.0, 460.0]);
        let mut aktionen = Vec::new();
        ctx.show_viewport_immediate(
            egui::ViewportId::from_hash_of("einrichtung"),
            builder,
            |ui, _| {
                aktionen = ansicht::zeichnen(ui, &mut self.m, farben);
                if ui.input(|i| i.viewport().close_requested()) {
                    aktionen.push(Aktion::EinrichtungSchliessen);
                }
            },
        );
        if self.titel_thema != Some(self.thema_jetzt) {
            self.titel_thema = Some(self.thema_jetzt);
            let [r, g, b, _] = farben.bg_canvas.to_array();
            system::titelleiste_faerben(EINRICHTUNG, self.thema_jetzt.dunkel(), [r, g, b]);
        }
        for a in aktionen {
            self.aktion(a);
        }
    }

    fn aktion(&mut self, a: Aktion) {
        match a {
            Aktion::Start => {
                self.m.eingabe_offen = false;
                let verzug = if self.fokus_zurueckgeben() { 300 } else { 0 };
                self.starten(Duration::from_millis(verzug));
            }
            Aktion::Stopp => self.anhalten("Angehalten."),
            Aktion::EingabeSchliessen => {
                self.m.eingabe_offen = false;
                self.fokus_zurueckgeben();
            }
            Aktion::EinrichtungSchliessen => {
                self.speichern();
                self.einrichtung(false);
            }
            Aktion::BedienungshilfenAnfragen => system::bedienungshilfen_anfragen(),
            Aktion::BildschirmAnfragen => system::bildschirm_anfragen(),
            Aktion::MikrofonAnfragen => system::mikrofon_anfragen(),
            Aktion::NeuStarten => {
                self.speichern();
                if system::neu_starten() {
                    self.ctx
                        .send_viewport_cmd_to(egui::ViewportId::ROOT, egui::ViewportCommand::Close);
                } else {
                    self.m.hinweis = Some("Bitte Ghost von Hand beenden und neu öffnen.".into());
                }
            }
            Aktion::ThemaWaehlen(t) => {
                self.thema_jetzt = t;
                thema::anwenden(&self.ctx, t);
                self.m.einstellungen.thema = t.name().into();
                self.speichern();
            }
            Aktion::BereichWaehlen(b) => self.m.bereich = b,
            Aktion::Speichern => self.speichern(),
            Aktion::SchluesselSichern => self.schluessel_sichern(),
            Aktion::SchluesselAusPi => match Einstellungen::schluessel_aus_pi() {
                Some(k) => {
                    self.m.einstellungen.schluessel = k;
                    self.schluessel_sichern();
                }
                None => self.m.hinweis = Some("pi hat keinen DeepSeek-Schlüssel.".into()),
            },
            Aktion::ModellProben => self.proben(),
            Aktion::ModellWaehlen(name) => {
                self.m.einstellungen.modell = name;
                self.speichern();
            }
            Aktion::TasteWaehlen(t) => {
                self.m.einstellungen.sprechtaste = t;
                self.speichern();
                self.tasten_starten();
            }
            Aktion::StimmeLaden => self.stimme_laden(),
            Aktion::LadenAbbrechen => self.abbruch.abbrechen(),
        }
    }

    // MARK: Einstellungen

    fn speichern(&mut self) {
        self.m.einstellungen.sperrliste = self
            .m
            .sperrliste_text
            .split(',')
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
            .collect();
        self.m.hinweis = self.m.einstellungen.speichern().err();
    }

    fn schluessel_sichern(&mut self) {
        let k = self.m.einstellungen.schluessel.trim().to_owned();
        if !k.is_empty() {
            self.modelle_von.clear();
            self.m.hinweis = system::schluessel_sichern(&k).err();
        }
    }

    fn einrichtung(&mut self, offen: bool) {
        self.m.einrichtung_offen = offen;
        system::im_dock(offen);
        self.modelle_von.clear();
        self.titel_thema = None;
        if offen {
            self.m.bereich = self.m.bereich_zum_einrichten();
        }
    }

    fn fokus_zurueckgeben(&mut self) -> bool {
        match self.fokus_zurueck.take() {
            Some(pid) => {
                system::nach_vorn(pid);
                true
            }
            None => false,
        }
    }

    fn pruefungen(&mut self) {
        if self.letzte_pruefung.elapsed() >= Duration::from_millis(500) {
            self.letzte_pruefung = Instant::now();
            let jetzt = freigaben_lesen();
            if jetzt != self.m.freigaben {
                let tasten_neu = jetzt.bedienungshilfen && !self.m.freigaben.bedienungshilfen;
                self.m.freigaben = jetzt;
                if tasten_neu {
                    self.tasten_starten();
                }
            }
        }
        if self.m.einrichtung_offen
            && self.m.einstellungen.erreichbar()
            && self.modelle_von != self.m.einstellungen.basis_url
            && !self.ctx.egui_wants_keyboard_input()
        {
            let e = self.m.einstellungen.clone();
            self.modelle_von = e.basis_url.clone();
            self.m.modelle.clear();
            self.im_hintergrund(move |melden| {
                if let Ok(liste) = llm::modelle(&e) {
                    melden(Nachricht::Modelle(e.basis_url, liste));
                }
            });
        }
        // Ein neues Modell misst Ghost einmal selbst: Rechnet es in Pixeln
        // oder in Tausendsteln? Falsch geraten geht jeder Klick daneben. Die
        // Probe zeigt nur ein gemaltes Bild, nie den Bildschirm.
        let kennung = self.m.einstellungen.kennung();
        if self.m.einstellungen.zugang()
            && self.m.einstellungen.gemessen_fuer != kennung
            && self.selbst_geprobt != kennung
            && self.m.probe != Probe::Laeuft
            && !self.ctx.egui_wants_keyboard_input()
        {
            self.selbst_geprobt = kennung;
            self.proben();
        }
    }

    fn proben(&mut self) {
        self.m.probe = Probe::Laeuft;
        let e = self.m.einstellungen.clone();
        self.im_hintergrund(move |melden| {
            melden(Nachricht::Probe(e.kennung(), llm::proben(&e)));
        });
    }

    /// Startet einen Faden, der Nachrichten schicken darf.
    fn im_hintergrund(&self, arbeit: impl FnOnce(&dyn Fn(Nachricht)) + Send + 'static) {
        let (tx, ctx) = (self.tx.clone(), self.ctx.clone());
        std::thread::spawn(move || {
            arbeit(&|n| {
                let _ = tx.send(n);
                ctx.request_repaint();
            })
        });
    }

    fn nachrichten(&mut self) {
        while let Ok(n) = self.rx.try_recv() {
            match n {
                Nachricht::Gehoert {
                    nummer,
                    text,
                    fertig,
                } => {
                    self.erkennt = false;
                    if nummer == self.hoer_nummer {
                        self.gehoert(text, fertig);
                    }
                }
                Nachricht::Stimme(s) => self.m.stimme = s,
                Nachricht::StimmeDa(e) => {
                    self.erkenner = Some(e);
                    self.m.stimme = Ladestand::Bereit;
                }
                Nachricht::Modelle(von, liste) => {
                    if von == self.m.einstellungen.basis_url {
                        self.m.modelle = liste;
                    }
                }
                Nachricht::Probe(fuer, _) if fuer != self.m.einstellungen.kennung() => {
                    self.m.probe = Probe::Offen;
                }
                Nachricht::Probe(fuer, Ok((k, abstand))) => {
                    self.m.einstellungen.koordinaten = k;
                    self.m.einstellungen.gemessen_fuer = fuer;
                    self.speichern();
                    self.m.probe = Probe::Gut(format!(
                        "Antwortet und trifft auf {abstand:.0} Pixel genau."
                    ));
                }
                Nachricht::Probe(_, Err(f)) => self.m.probe = Probe::Schlecht(f),
            }
        }
    }

    // MARK: Menüleiste

    fn leiste_takt(&mut self, ctx: &egui::Context) {
        let befehle = self
            .leiste
            .as_ref()
            .map(Leiste::befehle)
            .unwrap_or_default();
        for b in befehle {
            match b {
                LeistenBefehl::Auftrag => {
                    self.anhalten("Angehalten.");
                    self.fokus_zurueck = system::vordergrund_pid();
                    self.m.aufgabe.clear();
                    self.m.eingabe_offen = true;
                    system::nach_vorn_selbst();
                }
                LeistenBefehl::Stopp => self.anhalten("Angehalten."),
                LeistenBefehl::Schreiben => {
                    self.m.einstellungen.schreiben = !self.m.einstellungen.schreiben;
                    self.speichern();
                }
                LeistenBefehl::Einrichtung => self.einrichtung(true),
                LeistenBefehl::Beenden => {
                    self.anhalten("Angehalten.");
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                }
            }
        }
        let text = match (&self.m.zustand, self.m.fehlt()) {
            (Zustand::Laeuft { .. }, _) => "Ghost arbeitet …".to_owned(),
            (_, Some(fehlt)) => fehlt.to_owned(),
            _ => format!(
                "{} halten und sprechen",
                self.m.einstellungen.sprechtaste.titel()
            ),
        };
        if let Some(l) = &mut self.leiste {
            l.zeigen(LeistenStand {
                text,
                laeuft: self.m.zustand.laeuft(),
                schreiben: self.m.einstellungen.schreiben,
            });
        }
    }

    // MARK: Läufe

    /// Macht alles Bisherige ungültig und gibt die Verbindung für den
    /// nächsten Lauf heraus.
    fn neuer_draht(&mut self) -> Draht {
        self.stoppen.store(true, Ordering::SeqCst);
        self.nummer += 1;
        self.stoppen = Arc::default();
        self.handelt = Arc::default();
        self.vorlauf_laeuft = false;
        self.wartet_auf_vorlauf = false;
        self.foto_ack = None;
        self.fahrt_fertig = None;
        self.overlay.versteckt = false;
        Draht {
            nummer: self.nummer,
            stoppen: self.stoppen.clone(),
            handelt: self.handelt.clone(),
            tx: self.lauf_tx.clone(),
            ctx: self.ctx.clone(),
        }
    }

    fn auftrag(&self, aufgabe: String) -> Auftrag {
        Auftrag {
            aufgabe,
            vorher: self
                .vorher
                .as_ref()
                .filter(|(_, wann)| wann.elapsed() < GEDAECHTNIS)
                .map(|(zeilen, _)| zeilen.clone())
                .unwrap_or_default(),
            e: self.m.einstellungen.clone(),
            vorplan: None,
            verzug: Duration::ZERO,
        }
    }

    fn starten(&mut self, verzug: Duration) {
        if let Some(fehlt) = self.m.fehlt() {
            return self.karte_setzen("Geht noch nicht", fehlt, Kartenart::Schlecht);
        }
        if !self.m.start_erlaubt() {
            return;
        }
        let aufgabe = self.m.aufgabe.trim().to_owned();
        self.m.schritte.clear();
        self.karte = None;
        self.lauf_seit = Instant::now();
        self.maus = None;
        self.m.zustand = Zustand::Laeuft {
            schritt: 0,
            von: self.m.einstellungen.max_schritte,
        };
        self.overlay.an = true;
        self.overlay.schritt = "Schaut hin …".into();
        // Denkt der Vorlauf gerade über genau diesen Satz nach, ist sein Plan
        // schneller da als ein neuer.
        if self.vorlauf_laeuft && lauf::gleicher_auftrag(&self.vorlauf_text, &aufgabe) {
            self.wartet_auf_vorlauf = true;
            return;
        }
        self.losschicken(aufgabe, verzug);
    }

    fn losschicken(&mut self, aufgabe: String, verzug: Duration) {
        let mut a = self.auftrag(aufgabe);
        a.verzug = verzug;
        a.vorplan = self.vorplan.take().filter(|v| v.gilt_fuer(&a.aufgabe));
        let d = self.neuer_draht();
        std::thread::spawn(move || lauf::laufen(d, a));
    }

    fn anhalten(&mut self, warum: &str) {
        if self.m.zustand.laeuft() {
            self.neuer_draht();
            self.beendet(Zustand::Gestoppt);
            self.karte_setzen("Ghost", warum, Kartenart::Schlecht);
        }
    }

    /// Ein Lauf ist zu Ende: merken, zeigen, Bühne abbauen.
    fn beendet(&mut self, z: Zustand) {
        let ergebnis = match &z {
            Zustand::Fertig(t) => {
                let text = if t.trim().is_empty() { "Erledigt." } else { t };
                self.karte_setzen("Fertig", text, Kartenart::Gut);
                format!("Ergebnis: {t}")
            }
            Zustand::Fehler(t) => {
                self.karte_setzen("Das ging nicht", t, Kartenart::Schlecht);
                format!("Fehler: {t}")
            }
            _ => "Vom Nutzer angehalten.".into(),
        };
        let mut zeilen = vec![format!("Auftrag: {}", self.m.aufgabe.trim())];
        zeilen.extend(
            self.m
                .schritte
                .iter()
                .filter(|s| s.titel == "Tut")
                .map(|s| s.text.clone()),
        );
        zeilen.push(ergebnis);
        self.vorher = Some((zeilen, Instant::now()));
        self.overlay.beenden();
        self.m.zustand = z;
    }

    fn lauf_meldungen(&mut self) {
        while let Ok((nummer, meldung)) = self.lauf_rx.try_recv() {
            // Ein alter Lauf: Seine Sender fallen hier weg, er merkt es selbst.
            if nummer != self.nummer {
                continue;
            }
            match meldung {
                Meldung::Zustand(z) if z.laeuft() => {
                    self.overlay.an = true;
                    self.m.zustand = z;
                }
                Meldung::Zustand(z) => self.beendet(z),
                Meldung::Schritt {
                    nummer,
                    titel,
                    text,
                } => {
                    self.overlay.schritt = match titel {
                        "Tut" | "Gleich" => text.clone(),
                        "Sieht" => "Denkt nach …".into(),
                        _ => std::mem::take(&mut self.overlay.schritt),
                    };
                    self.m.logs(nummer, titel, text);
                }
                Meldung::FotoBitte(sender) => {
                    self.overlay.versteckt = true;
                    self.ohne_buehne_gezeichnet = false;
                    self.foto_ack = Some(sender);
                }
                Meldung::FotoFertig => self.overlay.versteckt = false,
                Meldung::FahreZu { x, y, fertig } => {
                    self.overlay.an = true;
                    self.overlay.fahren(x, y);
                    self.fahrt_fertig = Some(fertig);
                }
                Meldung::Geklickt { x, y } => self.overlay.klick(x, y),
                Meldung::Zeichnen(figuren) => self.overlay.zeichne(figuren),
                Meldung::VorlaufFertig(plan) => {
                    self.vorlauf_laeuft = false;
                    self.vorplan = plan;
                    if self.wartet_auf_vorlauf {
                        self.wartet_auf_vorlauf = false;
                        let aufgabe = self.m.aufgabe.trim().to_owned();
                        self.losschicken(aufgabe, Duration::ZERO);
                    }
                }
            }
        }
    }

    fn buehne_takt(&mut self) {
        if self.ohne_buehne_gezeichnet {
            if let Some(ack) = self.foto_ack.take() {
                let _ = ack.send(());
            }
        }
        self.overlay.takt();
        if !self.overlay.fahrt_aktiv() {
            if let Some(fertig) = self.fahrt_fertig.take() {
                let _ = fertig.send(());
            }
        }
        // Der Zeiger aus dem Vorlauf verschwindet mit dem Zuhören.
        if !self.m.zustand.laeuft() && !self.vorlauf_laeuft && self.m.hoeren == Hoeren::Aus {
            self.overlay.an = false;
        }
        if self
            .karte
            .as_ref()
            .is_some_and(|(_, bis)| Instant::now() >= *bis)
        {
            self.karte = None;
        }
    }

    /// Übernimmt der Mensch? Maus deutlich bewegen genügt.
    fn mensch_takt(&mut self) {
        if !self.m.zustand.laeuft() {
            return;
        }
        // Gleich nach dem Start liegt die Hand oft noch auf der Maus.
        let schonfrist = self.lauf_seit.elapsed() < Duration::from_secs(1);
        if schonfrist || self.handelt.load(Ordering::SeqCst) {
            self.maus = None;
            return;
        }
        let Some(ort) = system::maus_ort() else {
            return;
        };
        match self.maus {
            None => self.maus = Some(ort),
            Some(alt) if (ort.0 - alt.0).hypot(ort.1 - alt.1) > UEBERNAHME => {
                self.anhalten("Du hast die Maus übernommen.");
            }
            Some(_) => {}
        }
    }

    fn karte_setzen(&mut self, titel: &str, text: &str, art: Kartenart) {
        let karte = Karte {
            titel: titel.into(),
            text: text.into(),
            art,
            pegel: Vec::new(),
        };
        self.karte = Some((karte, Instant::now() + ERGEBNIS_ZEIGEN));
    }

    fn karte_jetzt(&self) -> Option<Karte> {
        // Ein kurzer Tipp auf die Sprechtaste soll nichts aufblitzen lassen.
        let gerade_erst = self.ptt.gehalten()
            && self.gehalten_seit.elapsed() < Duration::from_millis(ptt::ANZEIGE_AB_MS);
        karte_fuer(&self.m, &self.overlay.schritt, gerade_erst)
            .or_else(|| self.karte.as_ref().map(|(k, _)| k.clone()))
    }

    // MARK: Zuhören

    fn tasten_starten(&mut self) {
        self.tasten = None;
        self.ptt.zuruecksetzen();
        let ctx = self.ctx.clone();
        self.tasten = Tasten::starten(
            self.m.einstellungen.sprechtaste,
            self.tasten_tx.clone(),
            Arc::new(move || ctx.request_repaint()),
        );
    }

    fn tasten_takt(&mut self) {
        while let Ok(e) = self.tasten_rx.try_recv() {
            // Was Ghost selbst tippt, ist kein Befehl an Ghost.
            if self.handelt.load(Ordering::SeqCst) {
                continue;
            }
            if e == (Ereignis::Tastendruck { escape: true }) && self.m.zustand.laeuft() {
                let doppelt = self
                    .letztes_esc
                    .is_some_and(|t| t.elapsed() < Duration::from_millis(600));
                self.letztes_esc = Some(Instant::now());
                if doppelt {
                    self.anhalten("Angehalten.");
                }
            }
            let befehl = self.ptt.verarbeiten(e);
            self.ptt_befehl(befehl);
        }
        // Verlorenes Loslassen auffangen.
        if let ptt::Zustand::Gehalten { seit_ms, .. } = self.ptt.zustand {
            let unten = self.tasten.as_ref().is_some_and(Tasten::unten);
            let ms = seit_ms + self.gehalten_seit.elapsed().as_millis() as u64;
            let befehl = self.ptt.verarbeiten(Ereignis::Waechter { unten, ms });
            self.ptt_befehl(befehl);
        }
    }

    fn ptt_befehl(&mut self, befehl: Option<ptt::Befehl>) {
        match befehl {
            Some(ptt::Befehl::Starten) => self.hoeren_starten(),
            Some(ptt::Befehl::Beenden) => self.hoeren_beenden(),
            Some(ptt::Befehl::Verwerfen(_)) => self.hoeren_verwerfen(),
            None => {}
        }
    }

    fn hoeren_starten(&mut self) {
        self.gehalten_seit = Instant::now();
        self.hoer_nummer += 1;
        self.letzte_erkennung = Instant::now();
        self.text_geaendert = Instant::now();
        self.vorlauf_text.clear();
        self.vorplan = None;
        if self.erkenner.is_none() || !self.m.freigaben.mikrofon {
            return;
        }
        match Aufnahme::starten() {
            Ok(a) => {
                self.aufnahme = Some(a);
                self.m.hoeren = Hoeren::An {
                    pegel: vec![0.0; PEGEL],
                    text: String::new(),
                };
            }
            Err(f) => self.karte_setzen("Ghost hört nichts", &f.to_string(), Kartenart::Schlecht),
        }
    }

    fn hoeren_verwerfen(&mut self) {
        self.hoer_nummer += 1;
        if let Some(a) = self.aufnahme.take() {
            a.beenden();
        }
        self.m.hoeren = Hoeren::Aus;
        if self.vorlauf_laeuft {
            self.neuer_draht();
        }
    }

    fn hoeren_beenden(&mut self) {
        let Some(aufnahme) = self.aufnahme.take() else {
            let warum = if !self.m.freigaben.mikrofon {
                "Es fehlt die Freigabe für das Mikrofon."
            } else {
                match &self.m.stimme {
                    Ladestand::Startet(_) | Ladestand::Laedt { .. } => {
                        "Das Sprachmodell macht sich noch bereit."
                    }
                    _ => "Das Sprachmodell fehlt noch. Lade es in der Einrichtung.",
                }
            };
            return self.karte_setzen("Geht noch nicht", warum, Kartenart::Schlecht);
        };
        let bisher = match &self.m.hoeren {
            Hoeren::An { text, .. } => text.clone(),
            _ => String::new(),
        };
        self.m.hoeren = Hoeren::Versteht { text: bisher };
        self.erkennen(aufnahme.beenden(), true);
    }

    fn erkennen(&mut self, proben: Vec<f32>, fertig: bool) {
        let Some(erkenner) = self.erkenner.clone() else {
            return;
        };
        self.erkennt = true;
        self.letzte_erkennung = Instant::now();
        let nummer = self.hoer_nummer;
        self.im_hintergrund(move |melden| {
            melden(Nachricht::Gehoert {
                nummer,
                text: erkenner.erkennen(&proben),
                fertig,
            })
        });
    }

    fn gehoert(&mut self, neu: Result<String, String>, fertig: bool) {
        if !fertig {
            if let (Hoeren::An { text, .. }, Ok(neu)) = (&mut self.m.hoeren, neu) {
                if *text != neu {
                    *text = neu;
                    self.text_geaendert = Instant::now();
                }
            }
            return;
        }
        self.m.hoeren = Hoeren::Aus;
        match neu {
            Ok(t) if t.trim().is_empty() => {
                self.karte_setzen("Ghost", "Ich habe nichts verstanden.", Kartenart::Schlecht);
            }
            Ok(t) => {
                self.m.aufgabe = t;
                self.starten(Duration::ZERO);
            }
            Err(f) => self.karte_setzen("Das ging nicht", &f, Kartenart::Schlecht),
        }
    }

    fn hoeren_takt(&mut self) {
        // Wer die Taste wirklich hält, will etwas anderes als das Laufende.
        if self.ptt.gehalten()
            && self.m.zustand.laeuft()
            && self.gehalten_seit.elapsed() >= Duration::from_millis(ptt::MINDESTHALTEN_MS)
        {
            self.anhalten("Angehalten.");
        }
        let Some(aufnahme) = &self.aufnahme else {
            return;
        };
        if let Some(f) = aufnahme.fehler() {
            self.hoeren_verwerfen();
            self.ptt.zuruecksetzen();
            return self.karte_setzen("Ghost hört nichts", &f, Kartenart::Schlecht);
        }
        let jetzt = aufnahme.pegel();
        let faellig = !self.erkennt && self.letzte_erkennung.elapsed() >= SPRECHPAUSE;
        let proben = faellig
            .then(|| aufnahme.stand())
            .filter(|p| p.len() >= TARGET_RATE as usize * 7 / 10);
        let mut satz = None;
        if let Hoeren::An { pegel, text } = &mut self.m.hoeren {
            pegel.rotate_left(1);
            if let Some(letzter) = pegel.last_mut() {
                *letzter = jetzt;
            }
            satz = Some(text.trim().to_owned());
        }
        if let Some(p) = proben {
            self.erkennen(p, false);
        }
        if let Some(satz) = satz {
            self.vorlauf_pruefen(satz);
        }
    }

    /// In einer Sprechpause schon einmal planen.
    fn vorlauf_pruefen(&mut self, satz: String) {
        let lohnt = self.m.einstellungen.vorlauf
            && !self.vorlauf_laeuft
            && !self.m.zustand.laeuft()
            && self.m.fehlt().is_none()
            && satz.split_whitespace().count() >= 2
            && satz != self.vorlauf_text
            && self.text_geaendert.elapsed() >= SPRECHPAUSE;
        if !lohnt {
            return;
        }
        let a = self.auftrag(satz.clone());
        let d = self.neuer_draht();
        self.vorlauf_text = satz;
        self.vorlauf_laeuft = true;
        std::thread::spawn(move || lauf::vorlaufen(d, a));
    }

    // MARK: Modelle

    fn stimme_starten(&mut self, ordner: PathBuf) {
        self.m.stimme = Ladestand::Startet("Startet …".into());
        self.im_hintergrund(move |melden| stimme_oeffnen(&ordner, melden));
    }

    fn stimme_laden(&mut self) {
        if matches!(
            self.m.stimme,
            Ladestand::Laedt { .. } | Ladestand::Startet(_)
        ) {
            return;
        }
        self.abbruch = laden::Abbruch::default();
        let abbruch = self.abbruch.clone();
        self.m.stimme = Ladestand::Laedt {
            anteil: 0.0,
            was: "Verbindet …".into(),
        };
        self.im_hintergrund(move |melden| {
            let ordner = system::stimme_ordner();
            let ergebnis = laden::laden(&PHONON_25, &ordner, &abbruch, &mut |f| {
                melden(Nachricht::Stimme(Ladestand::Laedt {
                    anteil: f.anteil(),
                    was: format!("{} von {} MB", f.fertig / 1_000_000, f.gesamt / 1_000_000),
                }))
            });
            match ergebnis {
                Ok(()) => stimme_oeffnen(&ordner, melden),
                Err(_) if abbruch.abgebrochen() => melden(Nachricht::Stimme(Ladestand::Fehlt)),
                Err(f) => melden(Nachricht::Stimme(Ladestand::Fehler(format!("{f:#}")))),
            }
        });
    }
}

/// Das eigene Sprachmodell oder das von Tonfeder, wenn es geprüft ist.
fn stimme_pfad() -> Option<PathBuf> {
    [
        Some(system::stimme_ordner()),
        system::stimme_ordner_tonfeder(),
    ]
    .into_iter()
    .flatten()
    .find(|o| laden::geprueft(&PHONON_25, o))
}

fn stimme_oeffnen(ordner: &std::path::Path, melden: &dyn Fn(Nachricht)) {
    let ergebnis = Erkenner::laden(ordner, &mut |_, _| {
        melden(Nachricht::Stimme(Ladestand::Startet(
            "macOS bereitet das Modell vor. Beim ersten Mal dauert das ein bis zwei Minuten."
                .into(),
        )))
    });
    melden(match ergebnis {
        Ok(e) => Nachricht::StimmeDa(e),
        Err(f) => Nachricht::Stimme(Ladestand::Fehler(f)),
    });
}

fn freigaben_lesen() -> Freigaben {
    Freigaben {
        bedienungshilfen: system::bedienungshilfen(),
        bildschirm: system::bildschirm_erlaubt(),
        mikrofon: system::mikrofon_erlaubt(),
    }
}

/// Was die Karte zeigt, solange etwas läuft. Ergebnisse stehen woanders.
pub fn karte_fuer(m: &Modell, schritt: &str, gerade_erst: bool) -> Option<Karte> {
    let karte = |titel: &str, text: &str, art, pegel: &[f32]| {
        Some(Karte {
            titel: titel.into(),
            text: text.into(),
            art,
            pegel: pegel.to_vec(),
        })
    };
    match &m.hoeren {
        Hoeren::An { pegel, text } if !gerade_erst => {
            let text = if text.is_empty() {
                "Sag, was zu tun ist."
            } else {
                text
            };
            return karte(
                "Hört zu, loslassen zum Ausführen",
                text,
                Kartenart::Hoert,
                pegel,
            );
        }
        Hoeren::Versteht { text } => return karte("Versteht …", text, Kartenart::Hoert, &[]),
        _ => {}
    }
    if m.zustand.laeuft() {
        return karte("Ghost arbeitet", schritt, Kartenart::Arbeitet, &[]);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn modell() -> Modell {
        Modell::neu(Einstellungen::default(), Freigaben::default())
    }

    #[test]
    fn in_ruhe_gibt_es_keine_karte() {
        assert_eq!(karte_fuer(&modell(), "", false), None);
    }

    #[test]
    fn die_karte_zeigt_was_verstanden_wurde() {
        let mut m = modell();
        m.hoeren = Hoeren::An {
            pegel: vec![0.5],
            text: "öffne den Finder".into(),
        };
        let k = karte_fuer(&m, "", false).unwrap();
        assert_eq!(k.text, "öffne den Finder");
        assert_eq!(k.art, Kartenart::Hoert);
        // Ein Tastentipp blitzt nicht auf.
        assert_eq!(karte_fuer(&m, "", true), None);
    }

    #[test]
    fn beim_arbeiten_steht_der_schritt_auf_der_karte() {
        let mut m = modell();
        m.zustand = Zustand::Laeuft { schritt: 1, von: 3 };
        let k = karte_fuer(&m, "klicken: OK", false).unwrap();
        assert_eq!(
            (k.text.as_str(), k.art),
            ("klicken: OK", Kartenart::Arbeitet)
        );
    }
}
