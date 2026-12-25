//! Zeichnet die Bühne ohne egui in einen Pixelpuffer, für Systeme, auf denen
//! ein egui-Fenster nicht durchsichtig und mausdurchlässig zugleich sein kann.
//! Aussehen wie `overlay::buehne`.

use ab_glyph::{Font, FontRef, PxScale, ScaleFont};
use ghost_oberflaeche::egui::Color32;
use ghost_oberflaeche::thema::Thema;
use tiny_skia::{
    FillRule, LineCap, LineJoin, Paint, Path, PathBuilder, Pixmap, Rect, Stroke, Transform,
};

use crate::overlay::{Figur, Overlay, ANMERKUNG_MS, ANMERKUNG_VOLL_MS};

const SCHRIFT: &[u8] = include_bytes!("../../../oberflaeche/schriften/InterTight-SemiBold.ttf");
/// Tintenfarbe des Zeigers, wie in `zeiger.svg`.
const TINTE: Color32 = Color32::from_rgb(5, 7, 10);

pub struct Leinwand {
    bild: Pixmap,
    schrift: FontRef<'static>,
    /// Pixel je logischem Punkt.
    massstab: f32,
}

fn farbe(c: Color32, deckung: f32) -> Paint<'static> {
    let mut p = Paint::default();
    let a = f32::from(c.a()) * deckung.clamp(0.0, 1.0);
    p.set_color_rgba8(c.r(), c.g(), c.b(), a as u8);
    p.anti_alias = true;
    p
}

fn linienzug(punkte: &[(f32, f32)]) -> Option<Path> {
    let mut b = PathBuilder::new();
    let (erster, rest) = punkte.split_first()?;
    b.move_to(erster.0, erster.1);
    for p in rest {
        b.line_to(p.0, p.1);
    }
    b.finish()
}

/// Der Pfeil aus `zeiger.svg`, Spitze bei 4, 3.
fn zeigerpfad() -> Option<Path> {
    let mut b = PathBuilder::new();
    b.move_to(4.0, 3.0);
    b.line_to(4.0, 18.5);
    b.line_to(7.3, 16.9);
    b.line_to(9.4, 19.9);
    b.quad_to(10.5, 21.2, 11.75, 19.0);
    b.line_to(11.5, 15.0);
    b.line_to(15.0, 13.95);
    b.close();
    b.finish()
}

impl Leinwand {
    pub fn neu(breite: u32, hoehe: u32, massstab: f32) -> Option<Self> {
        Some(Self {
            bild: Pixmap::new(breite, hoehe)?,
            schrift: FontRef::try_from_slice(SCHRIFT).ok()?,
            massstab,
        })
    }

    /// RGBA, mit der Deckung vormultipliziert.
    pub fn pixel(&self) -> &[u8] {
        self.bild.data()
    }

    fn t(&self) -> Transform {
        Transform::from_scale(self.massstab, self.massstab)
    }

    fn fuellen(&mut self, p: &Path, f: &Paint) {
        let t = self.t();
        self.bild.fill_path(p, f, FillRule::Winding, t, None);
    }

    fn strich(&mut self, p: &Path, f: &Paint, breite: f32) {
        let s = Stroke {
            width: breite,
            line_cap: LineCap::Round,
            line_join: LineJoin::Round,
            ..Default::default()
        };
        let t = self.t();
        self.bild.stroke_path(p, f, &s, t, None);
    }

    /// Ein Rahmen innen am Rand, `breite` Punkte stark.
    fn rahmen(&mut self, f: &Paint, breite: f32) {
        let (b, h) = self.groesse();
        for (x, y, w, h) in [
            (0.0, 0.0, b, breite),
            (0.0, h - breite, b, breite),
            (0.0, breite, breite, h - 2.0 * breite),
            (b - breite, breite, breite, h - 2.0 * breite),
        ] {
            if let Some(r) = Rect::from_xywh(x, y, w, h) {
                let t = self.t();
                self.bild.fill_rect(r, f, t, None);
            }
        }
    }

    fn groesse(&self) -> (f32, f32) {
        (
            self.bild.width() as f32 / self.massstab,
            self.bild.height() as f32 / self.massstab,
        )
    }

    fn textbreite(&self, text: &str, groesse: f32) -> f32 {
        let s = self.schrift.as_scaled(PxScale::from(groesse));
        text.chars().map(|c| s.h_advance(s.glyph_id(c))).sum()
    }

    /// Schreibt ab der linken oberen Ecke `x`, `y` (Punkte).
    fn text(&mut self, text: &str, (x, y): (f32, f32), groesse: f32, c: Color32, deckung: f32) {
        let m = self.massstab;
        let skala = PxScale::from(groesse * m);
        let s = self.schrift.as_scaled(skala);
        let grundlinie = y * m + s.ascent();
        let mut stift = x * m;
        let (b, h) = (self.bild.width() as i32, self.bild.height() as i32);
        let mut punkte = Vec::new();
        for z in text.chars() {
            let id = s.glyph_id(z);
            let g = id.with_scale_and_position(skala, ab_glyph::point(stift, grundlinie));
            stift += s.h_advance(id);
            if let Some(umriss) = self.schrift.outline_glyph(g) {
                let ecke = umriss.px_bounds().min;
                umriss.draw(|gx, gy, voll| {
                    let (px, py) = (ecke.x as i32 + gx as i32, ecke.y as i32 + gy as i32);
                    if (0..b).contains(&px) && (0..h).contains(&py) {
                        punkte.push(((py * b + px) as usize * 4, voll.min(1.0) * deckung));
                    }
                });
            }
        }
        let daten = self.bild.data_mut();
        for (i, a) in punkte {
            for (k, wert) in [c.r(), c.g(), c.b(), 255].into_iter().enumerate() {
                let alt = f32::from(daten[i + k]);
                daten[i + k] = (f32::from(wert) * a + alt * (1.0 - a)).round() as u8;
            }
        }
    }

    pub fn zeichnen(&mut self, o: &Overlay) {
        self.bild.fill(tiny_skia::Color::TRANSPARENT);
        let f = Thema::Dunkel.farben();
        let akzent = f.akzent_normal;
        if o.an {
            let t = o.beginn.elapsed().as_secs_f32();
            let puls = (t * std::f32::consts::PI / 2.4).sin() * 0.5 + 0.5;
            // Atmender Schein nach innen, davor die feste Kante.
            for i in 0..6 {
                let a = (0.10 + 0.08 * puls) * (1.0 - i as f32 / 6.0) * 0.5;
                self.rahmen(&farbe(akzent, a), 6.0 + 6.0 * i as f32);
            }
            self.rahmen(&farbe(akzent, 0.95), 3.0);

            let schild = "Ghost steuert diesen Bildschirm";
            let breite = self.textbreite(schild, 14.0) + 40.0;
            let links = (self.groesse().0 - breite) / 2.0;
            if let Some(r) = Rect::from_xywh(links, 0.0, breite, 24.0) {
                self.fuellen(&PathBuilder::from_rect(r), &farbe(akzent, 1.0));
            }
            if let Some(p) = PathBuilder::from_circle(links + 15.0, 12.0, 3.5) {
                self.fuellen(&p, &farbe(f.text_on_accent, 0.45 + 0.55 * (1.0 - puls)));
            }
            self.text(schild, (links + 26.0, 3.5), 14.0, f.text_on_accent, 1.0);
        }
        for r in &o.ringe {
            let anteil = (r.start.elapsed().as_secs_f64() * 1000.0 / 520.0).min(1.0);
            let radius = 18.0 * (0.35 + 1.55 * crate::bewegung::ring_weich(anteil) as f32);
            if let Some(p) = PathBuilder::from_circle(r.ort.0 as f32, r.ort.1 as f32, radius) {
                self.strich(&p, &farbe(akzent, 1.0 - anteil as f32), 2.0);
            }
        }
        for a in &o.anmerkungen {
            let ms = a.start.elapsed().as_secs_f64() * 1000.0;
            let rest = (ANMERKUNG_MS - ms) / (ANMERKUNG_MS - ANMERKUNG_VOLL_MS);
            self.figur(&a.figur, rest.clamp(0.0, 1.0) as f32, akzent);
        }
        if o.an {
            self.zeiger(o);
        }
    }

    fn zeiger(&mut self, o: &Overlay) {
        let druck = o.druck.map_or(0.0, |d| {
            (1.0 - d.elapsed().as_secs_f32() / 0.14).clamp(0.0, 1.0)
        });
        let mass = 26.0 / 24.0 * (1.0 - 0.14 * druck);
        let (x, y) = (o.stand.0 as f32, o.stand.1 as f32);
        if let Some(p) = zeigerpfad() {
            let an = |dx: f32, dy: f32| {
                Transform::from_translate(-4.0, -3.0)
                    .post_scale(mass, mass)
                    .post_translate(x + dx, y + dy)
            };
            if let Some(s) = p.clone().transform(an(1.0, 2.0)) {
                self.strich(&s, &farbe(Color32::BLACK, 0.22), 3.4);
            }
            if let Some(p) = p.transform(an(0.0, 0.0)) {
                self.fuellen(&p, &farbe(Color32::WHITE, 1.0));
                self.strich(&p, &farbe(Color32::WHITE, 1.0), 1.9 * mass);
                self.fuellen(&p, &farbe(TINTE, 1.0));
            }
        }
        let ort = (x + 15.7, y + 18.7);
        self.umrandet("Ghost", ort, 14.0, TINTE, 1.0);
    }

    /// Text mit weißem Rand, auf jedem Grund lesbar.
    fn umrandet(&mut self, text: &str, (x, y): (f32, f32), groesse: f32, c: Color32, a: f32) {
        for i in 0..12 {
            let (dy, dx) = (i as f32 * std::f32::consts::TAU / 12.0).sin_cos();
            self.text(
                text,
                (x + dx * 1.5, y + dy * 1.5),
                groesse,
                Color32::WHITE,
                a,
            );
        }
        self.text(text, (x, y), groesse, c, a);
    }

    fn figur(&mut self, figur: &Figur, deckung: f32, akzent: Color32) {
        let strich = farbe(akzent, deckung);
        let fuellung = farbe(akzent, deckung * 0.12);
        let p = |(x, y): (f64, f64)| (x as f32, y as f32);
        match figur {
            Figur::Kreis { mitte, r } => {
                let (x, y) = p(*mitte);
                if let Some(k) = PathBuilder::from_circle(x, y, *r as f32) {
                    self.fuellen(&k, &fuellung);
                    self.strich(&k, &strich, 2.5);
                }
            }
            Figur::Rechteck {
                links,
                oben,
                breite,
                hoehe,
            } => {
                let r = Rect::from_xywh(*links as f32, *oben as f32, *breite as f32, *hoehe as f32);
                if let Some(r) = r.map(PathBuilder::from_rect) {
                    self.fuellen(&r, &fuellung);
                    self.strich(&r, &strich, 2.5);
                }
            }
            Figur::Linie { von, nach } => {
                if let Some(l) = linienzug(&[p(*von), p(*nach)]) {
                    self.strich(&l, &strich, 2.5);
                }
            }
            Figur::Pfeil { von, nach } => {
                let (a, b) = (p(*von), p(*nach));
                let (dx, dy) = (b.0 - a.0, b.1 - a.1);
                let laenge = dx.hypot(dy);
                if laenge <= 1.0 {
                    return;
                }
                let kopf = 16.0_f32.min(laenge * 0.45);
                let (ux, uy) = (dx / laenge * kopf, dy / laenge * kopf);
                let (s, c) = 0.5_f32.sin_cos();
                let spitzen = [
                    (b.0 - (ux * c - uy * s), b.1 - (ux * s + uy * c)),
                    b,
                    (b.0 - (ux * c + uy * s), b.1 - (uy * c - ux * s)),
                ];
                for zug in [&[a, b][..], &spitzen] {
                    if let Some(l) = linienzug(zug) {
                        self.strich(&l, &strich, 2.5);
                    }
                }
            }
            Figur::Text { ort, text } => self.umrandet(text, p(*ort), 18.0, akzent, deckung),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn deckung(l: &Leinwand, x: usize, y: usize) -> u8 {
        l.pixel()[(y * l.bild.width() as usize + x) * 4 + 3]
    }

    // `fahrt` ist privat, deshalb Feld für Feld.
    #[allow(clippy::field_reassign_with_default)]
    #[test]
    fn die_mitte_bleibt_durchsichtig_und_der_rand_leuchtet() {
        let mut l = Leinwand::neu(1200, 800, 2.0).unwrap();
        let mut o = Overlay::default();
        o.an = true;
        o.stand = (100.0, 100.0);
        o.zeichne(vec![
            Figur::Kreis {
                mitte: (300.0, 200.0),
                r: 40.0,
            },
            Figur::Pfeil {
                von: (480.0, 90.0),
                nach: (345.0, 175.0),
            },
            Figur::Text {
                ort: (400.0, 60.0),
                text: "Hier klicken".into(),
            },
        ]);
        o.klick(100.0, 100.0);
        l.zeichnen(&o);
        assert_eq!(deckung(&l, 300, 600), 0);
        assert!(deckung(&l, 1, 400) > 200);
        // Gleich unter der Spitze liegt der Zeiger, doppelt so groß wie in Punkten.
        assert!(deckung(&l, 206, 216) > 200);
        if let Some(ziel) = std::env::var_os("GHOST_BILD") {
            l.bild.save_png(ziel).unwrap();
        }
        // Ausgeschaltet bleibt nichts stehen.
        l.zeichnen(&Overlay::default());
        assert!(l.pixel().iter().all(|b| *b == 0));
    }
}
