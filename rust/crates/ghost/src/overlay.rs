//! Die Bühne: Zeiger, Klick-Ring, Rahmen und Leiste — übernommen vom
//! quiver-browser-Zeiger (`overlay.js`), in egui gezeichnet.
//!
//! Drei Fenster: die Bühne (bildschirmgroß, mausdurchlässig, ohne Fokus), die
//! Karte unten (wie die Anzeige von Tonfeder: hört zu, arbeitet, fertig) und das
//! Feld für einen getippten Auftrag. Bühne und Karte verschwinden für das
//! Bildschirmfoto, damit Ghost nicht seinen eigenen Zeiger sieht.

use std::time::{Duration, Instant};

use ghost_oberflaeche::bausteine::{self, Knopfart};
use ghost_oberflaeche::egui::{
    self, pos2, vec2, Align2, Color32, CornerRadius, Rect, Stroke, StrokeKind,
};
use ghost_oberflaeche::thema::{self, Thema};

use crate::{bewegung, system};

/// Der Zeiger aus quiver-browser (`zeiger.svg`): 26 px für das 24er-Raster,
/// im SVG mit 4 Einheiten Rand ringsum für den Schatten.
const ZEIGER_MASS: f32 = 26.0 / 24.0;
/// Spitze im SVG: 4/3 im Raster plus der Rand.
const SPITZE: egui::Vec2 = egui::Vec2::new(8.0, 7.0);
const ZEIGER_SEITE: f32 = 32.0;

/// Fenstertitel der Bühne; `system` hält sie daran genau bildschirmgroß.
pub const BUEHNE: &str = "Ghost-Zeiger";

struct Fahrt {
    von: (f64, f64),
    nach: (f64, f64),
    start: Instant,
    dauer_ms: f64,
}

pub(crate) struct Ring {
    pub(crate) ort: (f64, f64),
    pub(crate) start: Instant,
}

/// Eine Form, die Ghost über den Bildschirm zeichnet (in logischen Punkten).
#[derive(Debug, Clone, PartialEq)]
pub enum Figur {
    Kreis {
        mitte: (f64, f64),
        r: f64,
    },
    Rechteck {
        links: f64,
        oben: f64,
        breite: f64,
        hoehe: f64,
    },
    Pfeil {
        von: (f64, f64),
        nach: (f64, f64),
    },
    Linie {
        von: (f64, f64),
        nach: (f64, f64),
    },
    Text {
        ort: (f64, f64),
        text: String,
    },
}

pub(crate) struct Anmerkung {
    pub(crate) figur: Figur,
    pub(crate) start: Instant,
}

/// So lange bleibt eine Zeichnung stehen, dann blendet sie aus.
pub(crate) const ANMERKUNG_MS: f64 = 6000.0;
pub(crate) const ANMERKUNG_VOLL_MS: f64 = 4500.0;

/// Zustand der Bühne. Wird vom Fenster gehalten, vom Arbeitsfaden über
/// Meldungen gesteuert.
pub struct Overlay {
    /// Ist die Bühne zu sehen? (läuft eine Aufgabe)
    pub an: bool,
    /// Für das Bildschirmfoto ausgeblendet.
    pub versteckt: bool,
    /// Wo der Zeiger gerade steht (logische Punkte).
    pub stand: (f64, f64),
    /// Der laufende Schritt, für die Karte.
    pub schritt: String,
    fahrt: Option<Fahrt>,
    pub(crate) ringe: Vec<Ring>,
    pub(crate) druck: Option<Instant>,
    pub(crate) anmerkungen: Vec<Anmerkung>,
    pub(crate) beginn: Instant,
}

impl Default for Overlay {
    fn default() -> Self {
        Overlay {
            an: false,
            versteckt: false,
            stand: (-80.0, -80.0),
            schritt: String::new(),
            fahrt: None,
            ringe: Vec::new(),
            druck: None,
            anmerkungen: Vec::new(),
            beginn: Instant::now(),
        }
    }
}

impl Overlay {
    /// Zeiger losschicken. Die Fahrt endet nach 160–420 ms (siehe `bewegung`).
    pub fn fahren(&mut self, x: f64, y: f64) {
        let d = bewegung::dauer(self.stand, (x, y));
        if d <= 0.0 {
            self.stand = (x, y);
            self.fahrt = None;
            return;
        }
        self.fahrt = Some(Fahrt {
            von: self.stand,
            nach: (x, y),
            start: Instant::now(),
            dauer_ms: d,
        });
    }

    pub fn fahrt_aktiv(&self) -> bool {
        self.fahrt.is_some()
    }

    /// Klick zeigen: Zeiger drückt, Ring wächst aus dem Punkt.
    pub fn klick(&mut self, x: f64, y: f64) {
        self.druck = Some(Instant::now());
        self.ringe.push(Ring {
            ort: (x, y),
            start: Instant::now(),
        });
    }

    /// Formen auf den Bildschirm zeichnen (verschwinden nach ein paar Sekunden).
    pub fn zeichne(&mut self, figuren: Vec<Figur>) {
        let jetzt = Instant::now();
        for figur in figuren {
            self.anmerkungen.push(Anmerkung {
                figur,
                start: jetzt,
            });
        }
        if self.anmerkungen.len() > 40 {
            let ueberzaehlig = self.anmerkungen.len() - 40;
            self.anmerkungen.drain(0..ueberzaehlig);
        }
    }

    /// Muss gerade neu gezeichnet werden (Fahrt, Ring, Druck oder Zeichnung)?
    pub fn in_bewegung(&self) -> bool {
        self.fahrt.is_some()
            || !self.ringe.is_empty()
            || self.druck.is_some()
            || !self.anmerkungen.is_empty()
    }

    /// Fortschritt: Stand nachführen, alte Ringe und Drücke aufräumen.
    pub fn takt(&mut self) {
        if let Some(f) = &self.fahrt {
            let t = (f.start.elapsed().as_secs_f64() * 1000.0 / f.dauer_ms).min(1.0);
            if t >= 1.0 {
                self.stand = f.nach;
                self.fahrt = None;
            } else {
                self.stand = bewegung::punkt(f.von, f.nach, bewegung::weich(t));
            }
        }
        self.ringe
            .retain(|r| r.start.elapsed() < Duration::from_millis(520));
        self.anmerkungen
            .retain(|a| a.start.elapsed().as_secs_f64() * 1000.0 < ANMERKUNG_MS);
        if let Some(d) = self.druck {
            if d.elapsed() >= Duration::from_millis(140) {
                self.druck = None;
            }
        }
    }

    pub fn zuruecksetzen(&mut self) {
        self.an = false;
        self.versteckt = false;
        self.schritt.clear();
        self.fahrt = None;
        self.ringe.clear();
        self.druck = None;
        self.anmerkungen.clear();
    }

    /// Lauf vorbei: Zeiger und Schritt weg, Zeichnungen bleiben bis sie
    /// ausblenden.
    pub fn beenden(&mut self) {
        self.an = false;
        self.versteckt = false;
        self.schritt.clear();
        self.fahrt = None;
        self.ringe.clear();
        self.druck = None;
    }
}

fn zeit_seit(beginn: Instant) -> f64 {
    beginn.elapsed().as_secs_f64()
}

fn farbe_mit_alpha(c: Color32, a: f32) -> Color32 {
    Color32::from_rgba_unmultiplied(c.r(), c.g(), c.b(), (a.clamp(0.0, 1.0) * 255.0) as u8)
}

/// Ursprung und Größe des Bildschirms, auf dem Ghost arbeitet.
fn schirm(ctx: &egui::Context) -> (egui::Pos2, egui::Vec2) {
    match system::schirm() {
        Some((x, y, b, h)) => (pos2(x as f32, y as f32), vec2(b as f32, h as f32)),
        None => (
            egui::Pos2::ZERO,
            ctx.input(|i| i.viewport().monitor_size)
                .unwrap_or(vec2(1440.0, 900.0)),
        ),
    }
}

/// Die Bühne: Rahmen, Schild, Ringe, Zeiger. Bildschirmgroß, ohne Fokus.
pub fn buehne(ctx: &egui::Context, o: &Overlay) {
    let sichtbar = !o.versteckt && (o.an || !o.anmerkungen.is_empty());
    if system::buehne_nativ(sichtbar.then_some(o)) || !sichtbar {
        return;
    }
    let (ursprung, schirm) = schirm(ctx);
    let builder = egui::ViewportBuilder::default()
        .with_title(BUEHNE)
        .with_inner_size(schirm)
        .with_position(ursprung)
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_active(false)
        .with_resizable(false)
        .with_taskbar(false);
    let builder = system::buehnenfenster(builder, true);
    ctx.show_viewport_immediate(
        egui::ViewportId::from_hash_of("ghost-buehne"),
        builder,
        |ui, _| {
            let f = Thema::Dunkel.farben();
            let t = zeit_seit(o.beginn);
            let ganz = ui.max_rect();
            let p = ui.painter();

            // Rahmen und Schild nur, solange Ghost wirklich arbeitet; eine
            // Zeichnung darf danach allein ausblenden.
            if o.an {
                // Atmender Schein innen am Rand („hier arbeitet gerade etwas“).
                let puls = ((t * std::f64::consts::PI / 2.4).sin() * 0.5 + 0.5) as f32;
                let a = 0.12 + 0.10 * puls;
                p.rect_stroke(
                    ganz.shrink(2.0),
                    CornerRadius::ZERO,
                    Stroke::new(34.0, farbe_mit_alpha(f.akzent_normal, a * 0.30)),
                    StrokeKind::Inside,
                );
                p.rect_stroke(
                    ganz.shrink(2.0),
                    CornerRadius::ZERO,
                    Stroke::new(10.0, farbe_mit_alpha(f.akzent_normal, a * 0.7)),
                    StrokeKind::Inside,
                );
                // Die Kante: 3 px, in der Farbe wandernd.
                let phase = ((t * 0.45) % 1.0) as f32;
                let kante = farbe_mit_alpha(color_mix(f.akzent_normal, f.akzent_hell, phase), 0.95);
                p.rect_stroke(
                    ganz,
                    CornerRadius::ZERO,
                    Stroke::new(3.0, kante),
                    StrokeKind::Inside,
                );

                // Schild oben: wer steuert.
                let schild_text = "Ghost steuert diesen Bildschirm";
                let galley = p.layout_no_wrap(
                    schild_text.to_string(),
                    thema::schrift_halbfett(12.0),
                    f.text_on_accent,
                );
                let schild_groesse = vec2(galley.size().x + 40.0, 24.0);
                let schild = Rect::from_min_size(
                    pos2((ganz.width() - schild_groesse.x) / 2.0, 0.0),
                    schild_groesse,
                );
                p.rect_filled(schild, CornerRadius::ZERO, f.akzent_normal);
                p.circle_filled(
                    pos2(schild.left() + 15.0, schild.center().y),
                    3.5,
                    Color32::from_rgba_unmultiplied(
                        f.text_on_accent.r(),
                        f.text_on_accent.g(),
                        f.text_on_accent.b(),
                        ((0.45 + 0.55 * (1.0 - puls)) * 255.0) as u8,
                    ),
                );
                p.galley(
                    pos2(
                        schild.left() + 26.0,
                        schild.center().y - galley.size().y / 2.0,
                    ),
                    galley,
                    f.text_on_accent,
                );
            }

            // Klick-Ringe.
            for r in &o.ringe {
                let anteil = (r.start.elapsed().as_secs_f64() * 1000.0 / 520.0).min(1.0);
                let e = bewegung::ring_weich(anteil) as f32;
                let radius = 18.0 * (0.35 + 1.55 * e);
                let alpha = 1.0 - anteil as f32;
                p.circle_stroke(
                    pos2(r.ort.0 as f32, r.ort.1 as f32),
                    radius,
                    Stroke::new(2.0, farbe_mit_alpha(f.akzent_normal, alpha)),
                );
            }

            // Zeichnungen (Kreis, Pfeil, Text …), blenden am Ende aus.
            for a in &o.anmerkungen {
                let ms = a.start.elapsed().as_secs_f64() * 1000.0;
                let alpha = if ms <= ANMERKUNG_VOLL_MS {
                    1.0
                } else {
                    (1.0 - (ms - ANMERKUNG_VOLL_MS) / (ANMERKUNG_MS - ANMERKUNG_VOLL_MS))
                        .clamp(0.0, 1.0)
                } as f32;
                figur_malen(p, &a.figur, alpha, f);
            }

            // Der Zeiger von quiver-browser; beim Klick auf 86 % um die Spitze.
            if o.an {
                let druck = o
                    .druck
                    .map(|d| (1.0 - d.elapsed().as_secs_f64() / 0.14).clamp(0.0, 1.0) as f32)
                    .unwrap_or(0.0);
                let mass = ZEIGER_MASS * (1.0 - 0.14 * druck);
                let stand = pos2(o.stand.0 as f32, o.stand.1 as f32);
                egui::Image::new(egui::include_image!("../../oberflaeche/icons/zeiger.svg"))
                    .paint_at(
                        ui,
                        Rect::from_min_size(
                            stand - SPITZE * mass,
                            egui::Vec2::splat(ZEIGER_SEITE * mass),
                        ),
                    );
                // Das Schild: 20/22 vom Ursprung des Pfeils, schwarz mit weißem Rand.
                let ort = stand + vec2(20.0, 22.0) - vec2(4.0, 3.0) * ZEIGER_MASS;
                let font = thema::schrift_halbfett(12.0);
                for i in 0..12 {
                    let (dy, dx) = (i as f32 * std::f32::consts::TAU / 12.0).sin_cos();
                    p.text(
                        ort + vec2(dx, dy) * 1.5,
                        Align2::LEFT_TOP,
                        "Ghost",
                        font.clone(),
                        Color32::WHITE,
                    );
                }
                let koerper = Color32::from_rgb(5, 7, 10);
                p.text(ort, Align2::LEFT_TOP, "Ghost", font, koerper);
            }
        },
    );
}

/// Was die Karte unten zeigt. Entsteht in `karte_fuer` aus dem Modell.
#[derive(Debug, Clone, PartialEq)]
pub struct Karte {
    pub titel: String,
    pub text: String,
    pub art: Kartenart,
    /// Letzte Pegel beim Zuhören, sonst leer.
    pub pegel: Vec<f32>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kartenart {
    Hoert,
    Arbeitet,
    Gut,
    Schlecht,
}

const KARTE: egui::Vec2 = egui::Vec2::new(440.0, 104.0);

/// Die Karte unten mittig, gebaut wie die Anzeige von Tonfeder. Liefert, ob
/// „Stopp“ gedrückt wurde.
pub fn karte(ctx: &egui::Context, k: &Karte, zeit: f64) -> bool {
    let (ursprung, schirm) = schirm(ctx);
    let ort = ursprung + vec2((schirm.x - KARTE.x) / 2.0, schirm.y - 96.0 - KARTE.y);
    let stoppbar = k.art == Kartenart::Arbeitet;
    let builder = egui::ViewportBuilder::default()
        .with_title("Ghost-Karte")
        .with_inner_size(KARTE)
        .with_position(ort)
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_active(false)
        .with_resizable(false)
        .with_taskbar(false);
    let builder = system::buehnenfenster(builder, !stoppbar);
    let mut gestoppt = false;
    ctx.show_viewport_immediate(
        egui::ViewportId::from_hash_of("ghost-karte"),
        builder,
        |ui, _| {
            // Immer dunkel, wie ein Systemhinweis.
            let f = Thema::Dunkel.farben();
            let r = ui.max_rect().shrink(4.0);
            let p = ui.painter().clone();
            p.rect_filled(
                r,
                CornerRadius::same(18),
                farbe_mit_alpha(f.bg_canvas, 0.94),
            );
            p.rect_stroke(
                r,
                CornerRadius::same(18),
                Stroke::new(thema::SIZE_RAND, f.border_strong),
                StrokeKind::Inside,
            );
            let puls = ((zeit * std::f64::consts::PI / 0.7).sin() * 0.5 + 0.5) as f32;
            let farbe = match k.art {
                Kartenart::Hoert | Kartenart::Arbeitet => f.akzent_normal,
                Kartenart::Gut => f.ok_normal,
                Kartenart::Schlecht => f.warnung_normal,
            };
            let c = pos2(r.left() + 29.0, r.top() + 27.0);
            p.circle_filled(
                c,
                13.0 * (0.9 + 0.25 * puls),
                farbe_mit_alpha(farbe, 0.18 * (1.0 - 0.5 * puls)),
            );
            p.circle_filled(c, 5.0, farbe);
            let x = c.x + 25.0;
            p.text(
                pos2(x, r.top() + 16.0),
                Align2::LEFT_TOP,
                &k.titel,
                thema::schrift_halbfett(11.0),
                f.text_muted,
            );
            for (i, w) in k.pegel.iter().enumerate() {
                let h = 3.0 + w.clamp(0.0, 1.0) * 17.0;
                let mitte = pos2(
                    r.right() - 18.0 - (k.pegel.len() - 1 - i) as f32 * 5.0,
                    r.top() + 23.0,
                );
                p.rect_filled(
                    Rect::from_center_size(mitte, vec2(3.0, h)),
                    CornerRadius::same(2),
                    f.akzent_normal,
                );
            }
            let rechts = if stoppbar { 92.0 } else { 16.0 };
            let mut job = egui::text::LayoutJob::simple(
                k.text.clone(),
                thema::schrift(14.0),
                f.text_default,
                r.right() - x - rechts,
            );
            job.wrap.max_rows = 2;
            let g = ui.painter().layout_job(job);
            p.galley(pos2(x, r.top() + 38.0), g, f.text_default);
            if stoppbar {
                let mut k = ui.new_child(egui::UiBuilder::new().max_rect(Rect::from_min_size(
                    pos2(r.right() - 82.0, r.center().y - 15.0),
                    vec2(70.0, 30.0),
                )));
                gestoppt =
                    bausteine::knopf(&mut k, f, Knopfart::Geist, None, "Stopp", true).clicked();
            }
        },
    );
    gestoppt
}

/// Das Feld für einen getippten Auftrag.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Eingabe {
    Offen,
    Los,
    Zu,
}

pub fn eingabe(ctx: &egui::Context, text: &mut String, thema: Thema) -> Eingabe {
    let (ursprung, schirm) = schirm(ctx);
    let groesse = vec2(620.0, 64.0);
    let builder = egui::ViewportBuilder::default()
        .with_title("Ghost-Auftrag")
        .with_inner_size(groesse)
        .with_position(ursprung + vec2((schirm.x - groesse.x) / 2.0, schirm.y * 0.28))
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_resizable(false)
        .with_taskbar(false);
    let mut aus = Eingabe::Offen;
    ctx.show_viewport_immediate(
        egui::ViewportId::from_hash_of("ghost-auftrag"),
        builder,
        |ui, _| {
            let f = thema.farben();
            let r = ui.max_rect().shrink(4.0);
            ui.painter()
                .rect_filled(r, CornerRadius::same(16), f.bg_panel);
            ui.painter().rect_stroke(
                r,
                CornerRadius::same(16),
                Stroke::new(thema::SIZE_RAND, f.border_strong),
                StrokeKind::Inside,
            );
            let feld = ui.put(
                r.shrink2(vec2(18.0, 12.0)),
                egui::TextEdit::singleline(text)
                    .hint_text("Was soll Ghost tun?")
                    .font(thema::schrift(18.0))
                    .frame(egui::Frame::NONE),
            );
            let (enter, esc) = ui.input(|i| {
                (
                    i.key_pressed(egui::Key::Enter),
                    i.key_pressed(egui::Key::Escape),
                )
            });
            if enter && !text.trim().is_empty() {
                aus = Eingabe::Los;
            } else if esc {
                aus = Eingabe::Zu;
            } else {
                feld.request_focus();
            }
        },
    );
    aus
}

fn figur_malen(p: &egui::Painter, figur: &Figur, alpha: f32, f: &ghost_oberflaeche::thema::Farben) {
    let strich = farbe_mit_alpha(f.akzent_normal, alpha);
    let fuellung = farbe_mit_alpha(f.akzent_normal, alpha * 0.12);
    match figur {
        Figur::Kreis { mitte, r } => {
            let c = pos2(mitte.0 as f32, mitte.1 as f32);
            p.circle_filled(c, *r as f32, fuellung);
            p.circle_stroke(c, *r as f32, Stroke::new(2.5, strich));
        }
        Figur::Rechteck {
            links,
            oben,
            breite,
            hoehe,
        } => {
            let r = Rect::from_min_size(
                pos2(*links as f32, *oben as f32),
                vec2(*breite as f32, *hoehe as f32),
            );
            p.rect_filled(r, CornerRadius::same(4), fuellung);
            p.rect_stroke(
                r,
                CornerRadius::same(4),
                Stroke::new(2.5, strich),
                StrokeKind::Inside,
            );
        }
        Figur::Linie { von, nach } => {
            p.line_segment(
                [
                    pos2(von.0 as f32, von.1 as f32),
                    pos2(nach.0 as f32, nach.1 as f32),
                ],
                Stroke::new(2.5, strich),
            );
        }
        Figur::Pfeil { von, nach } => {
            let a = pos2(von.0 as f32, von.1 as f32);
            let b = pos2(nach.0 as f32, nach.1 as f32);
            p.line_segment([a, b], Stroke::new(2.5, strich));
            let d = b - a;
            let len = d.length();
            if len > 1.0 {
                let u = d / len;
                let kopf = 16.0_f32.min(len * 0.45);
                for winkel in [0.5_f32, -0.5] {
                    let (s, c) = winkel.sin_cos();
                    let seite = vec2(u.x * c - u.y * s, u.x * s + u.y * c);
                    p.line_segment([b, b - seite * kopf], Stroke::new(2.5, strich));
                }
            }
        }
        Figur::Text { ort, text } => {
            let font = thema::schrift_halbfett(16.0);
            let pos = pos2(ort.0 as f32, ort.1 as f32);
            for (dx, dy) in [(-1.6, 0.0), (1.6, 0.0), (0.0, -1.6), (0.0, 1.6)] {
                p.text(
                    pos2(pos.x + dx, pos.y + dy),
                    Align2::LEFT_TOP,
                    text,
                    font.clone(),
                    farbe_mit_alpha(Color32::WHITE, alpha),
                );
            }
            p.text(pos, Align2::LEFT_TOP, text, font, strich);
        }
    }
}

fn color_mix(a: Color32, b: Color32, t: f32) -> Color32 {
    let m = |x: u8, y: u8| (x as f32 + (y as f32 - x as f32) * t.clamp(0.0, 1.0)) as u8;
    Color32::from_rgb(m(a.r(), b.r()), m(a.g(), b.g()), m(a.b(), b.b()))
}
