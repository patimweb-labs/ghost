//! Die Bühne: Zeiger, Klick-Ring, Rahmen und Leiste — übernommen vom
//! quiver-browser-Zeiger (`overlay.js`), in egui gezeichnet.
//!
//! Zwei Fenster: die Bühne (bildschirmgroß, mausdurchlässig, ohne Fokus) und
//! die Leiste unten (klein, klickbar für „Stopp“). Alles andere lässt Klicks
//! durch. Die Bühne verschwindet für das Bildschirmfoto, damit Ghost nicht
//! seinen eigenen Zeiger sieht.

use std::time::{Duration, Instant};

use ghost_oberflaeche::egui::{
    self, pos2, vec2, Align2, Color32, CornerRadius, Pos2, Rect, Stroke, StrokeKind,
};
use ghost_oberflaeche::thema::{self, Thema};

use crate::bewegung;

/// Der KDE-artige Pfeil auf einem 24er-Raster: Spitze bei 4/3, weißer Rand,
/// schwarzer Körper. Der Bogen am Stielende ist genähert.
const PFEIL: &[(f64, f64)] = &[
    (4.0, 3.0),
    (4.0, 18.5),
    (7.3, 16.9),
    (9.4, 19.9),
    (9.9, 20.4),
    (10.4, 20.7),
    (10.9, 20.8),
    (11.4, 20.7),
    (11.9, 20.4),
    (11.75, 19.0),
    (11.5, 15.0),
    (15.0, 13.95),
];

/// Größe des gezeichneten Pfeils (26 px für das 24er-Raster).
const PFEIL_PX: f64 = 26.0;
/// Spitze im gezeichneten Pfeil.
const SPITZE: (f64, f64) = (4.0 * PFEIL_PX / 24.0, 3.0 * PFEIL_PX / 24.0);

struct Fahrt {
    von: (f64, f64),
    nach: (f64, f64),
    start: Instant,
    dauer_ms: f64,
}

struct Ring {
    ort: (f64, f64),
    start: Instant,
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

struct Anmerkung {
    figur: Figur,
    start: Instant,
}

/// So lange bleibt eine Zeichnung stehen, dann blendet sie aus.
const ANMERKUNG_MS: f64 = 6000.0;
const ANMERKUNG_VOLL_MS: f64 = 4500.0;

/// Zustand der Bühne. Wird vom Fenster gehalten, vom Arbeitsfaden über
/// Meldungen gesteuert.
pub struct Overlay {
    /// Ist die Bühne zu sehen? (läuft eine Aufgabe)
    pub an: bool,
    /// Für das Bildschirmfoto ausgeblendet.
    pub versteckt: bool,
    /// Wo der Zeiger gerade steht (logische Punkte).
    pub stand: (f64, f64),
    /// Der Text in der Leiste.
    pub schritt: String,
    /// Wurde „Stopp“ in der Leiste gedrückt?
    pub gestoppt: bool,
    fahrt: Option<Fahrt>,
    ringe: Vec<Ring>,
    druck: Option<Instant>,
    anmerkungen: Vec<Anmerkung>,
    beginn: Instant,
}

impl Default for Overlay {
    fn default() -> Self {
        Overlay {
            an: false,
            versteckt: false,
            stand: (-80.0, -80.0),
            schritt: String::new(),
            gestoppt: false,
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
        self.gestoppt = false;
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
        self.gestoppt = false;
    }
}

fn zeit_seit(beginn: Instant) -> f64 {
    beginn.elapsed().as_secs_f64()
}

fn farbe_mit_alpha(c: Color32, a: f32) -> Color32 {
    Color32::from_rgba_unmultiplied(c.r(), c.g(), c.b(), (a.clamp(0.0, 1.0) * 255.0) as u8)
}

/// Die Bühne: Rahmen, Schild, Ringe, Zeiger. Bildschirmgroß, ohne Fokus.
pub fn buehne(ctx: &egui::Context, o: &Overlay) {
    if o.versteckt || (!o.an && o.anmerkungen.is_empty()) {
        return;
    }
    let schirm = ctx
        .input(|i| i.viewport().monitor_size)
        .unwrap_or(vec2(1440.0, 900.0));
    let builder = egui::ViewportBuilder::default()
        .with_title("Ghost-Zeiger")
        .with_inner_size(schirm)
        .with_position(pos2(0.0, 0.0))
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_mouse_passthrough(true)
        .with_active(false)
        .with_resizable(false)
        .with_taskbar(false);
    ctx.show_viewport_immediate(
        egui::ViewportId::from_hash_of("ghost-buehne"),
        builder,
        |ui, _| {
            let f = Thema::Dunkel.farben();
            let t = zeit_seit(o.beginn);
            let ganz = ui.max_rect();
            let p = ui.painter();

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
                    (0.45 + 0.55 * (1.0 - puls)) as u8 * 255 / 255,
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

            // Der Zeiger: schwarzer Körper, weißer Rand, Schild „Ghost“.
            let druck = o
                .druck
                .map(|d| (1.0 - d.elapsed().as_secs_f64() / 0.14).clamp(0.0, 1.0) as f32)
                .unwrap_or(0.0);
            let skal = (PFEIL_PX / 24.0) * (1.0 - 0.14 * druck) as f64;
            let basis = pos2(
                o.stand.0 as f32 - (SPITZE.0 * skal) as f32,
                o.stand.1 as f32 - (SPITZE.1 * skal) as f32,
            );
            let punkte: Vec<Pos2> = PFEIL
                .iter()
                .map(|(x, y)| pos2(basis.x + (*x * skal) as f32, basis.y + (*y * skal) as f32))
                .collect();
            let koerper = Color32::from_rgb(5, 7, 10);
            let form = egui::epaint::PathShape {
                points: punkte,
                closed: true,
                fill: koerper,
                stroke: egui::epaint::PathStroke::new((1.9 * skal) as f32, Color32::WHITE),
            };
            p.add(egui::Shape::Path(form));

            // Schild am Zeiger: schwarze Schrift mit weißem Rand (wie der Pfeil).
            let schrift_pos = pos2(
                o.stand.0 as f32 + 15.0 * skal as f32,
                o.stand.1 as f32 + 17.0 * skal as f32,
            );
            let font = thema::schrift_halbfett(12.0);
            for (dx, dy) in [(-1.4, 0.0), (1.4, 0.0), (0.0, -1.4), (0.0, 1.4)] {
                p.text(
                    pos2(schrift_pos.x + dx, schrift_pos.y + dy),
                    Align2::LEFT_TOP,
                    "Ghost",
                    font.clone(),
                    Color32::WHITE,
                );
            }
            p.text(schrift_pos, Align2::LEFT_TOP, "Ghost", font, koerper);
        },
    );
}

/// Die Leiste unten: Punkt, Marke, Schritt, „Stopp“. Klickbar, ohne Fokus.
pub fn leiste(ctx: &egui::Context, o: &Overlay, thema: Thema) -> bool {
    if !o.an || o.versteckt {
        return false;
    }
    let schirm = ctx
        .input(|i| i.viewport().monitor_size)
        .unwrap_or(vec2(1440.0, 900.0));
    let groesse = vec2(540.0, 40.0);
    let ort = pos2((schirm.x - groesse.x) / 2.0, schirm.y - 22.0 - groesse.y);
    let builder = egui::ViewportBuilder::default()
        .with_title("Ghost-Leiste")
        .with_inner_size(groesse)
        .with_position(ort)
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_active(false)
        .with_resizable(false)
        .with_taskbar(false);
    let mut gestoppt = false;
    ctx.show_viewport_immediate(
        egui::ViewportId::from_hash_of("ghost-leiste"),
        builder,
        |ui, _| {
            let f = thema.farben();
            let r = ui.max_rect();
            let p = ui.painter();
            let t = zeit_seit(o.beginn);
            let puls = ((t * std::f64::consts::PI / 1.2).sin() * 0.5 + 0.5) as f32;
            p.rect_filled(
                r.shrink(2.0),
                CornerRadius::same(10),
                farbe_mit_alpha(f.bg_panel, 0.97),
            );
            p.rect_stroke(
                r.shrink(2.0),
                CornerRadius::same(10),
                Stroke::new(thema::SIZE_RAND, f.border_strong),
                StrokeKind::Inside,
            );
            p.circle_filled(
                pos2(r.left() + 18.0, r.center().y),
                4.0,
                farbe_mit_alpha(f.akzent_normal, 0.45 + 0.55 * (1.0 - puls)),
            );
            p.text(
                pos2(r.left() + 30.0, r.center().y),
                Align2::LEFT_CENTER,
                "Ghost",
                thema::schrift_halbfett(12.0),
                f.akzent_normal,
            );
            let schritt_rect = Rect::from_min_max(
                pos2(r.left() + 74.0, r.top()),
                pos2(r.right() - 78.0, r.bottom()),
            );
            let mut k = ui.new_child(egui::UiBuilder::new().max_rect(schritt_rect));
            k.vertical_centered(|ui| {
                ui.add(
                    egui::Label::new(
                        egui::RichText::new(o.schritt.as_str())
                            .font(thema::schrift(13.0))
                            .color(f.text_default),
                    )
                    .truncate(),
                );
            });
            let stopp_rect = Rect::from_min_size(
                pos2(r.right() - 72.0, r.top() + 7.0),
                vec2(60.0, r.height() - 14.0),
            );
            let antwort = ui.put(
                stopp_rect,
                egui::Button::new(
                    egui::RichText::new("Stopp")
                        .font(thema::schrift_mittel(13.0))
                        .color(f.text_default),
                )
                .fill(f.bg_raised)
                .stroke(Stroke::new(thema::SIZE_RAND, f.border_strong))
                .corner_radius(CornerRadius::same(6)),
            );
            if antwort.clicked() {
                gestoppt = true;
            }
        },
    );
    gestoppt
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
