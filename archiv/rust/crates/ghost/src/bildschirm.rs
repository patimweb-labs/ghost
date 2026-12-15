//! Bildschirmfoto: aufnehmen, verkleinern, Koordinaten umrechnen.

use base64::Engine;

/// Längste Kante, die das Modell zu sehen bekommt.
pub const MAX_KANTE: u32 = 1568;

/// Ein Bildschirmfoto, wie es an das Modell geht — mit dem Wissen, wie daraus
/// wieder Mauskoordinaten werden.
pub struct Bild {
    /// JPEG: ein Bruchteil von PNG, das spart bei jedem Schritt Zeit.
    pub jpeg: Vec<u8>,
    pub breite: u32,
    pub hoehe: u32,
    /// Größe des Hauptbildschirms in logischen Punkten (dort klickt die Maus).
    pub punkte: (f64, f64),
    /// Dasselbe in voller Auflösung, für den zweiten Blick.
    pub voll: image::RgbImage,
}

/// Ein scharfer Ausschnitt aus einem `Bild`.
pub struct Ausschnitt {
    pub jpeg: Vec<u8>,
    pub kante: u32,
    /// Linke obere Ecke im vollen Bild.
    links: u32,
    oben: u32,
}

fn daten_url(jpeg: &[u8]) -> String {
    let text = base64::engine::general_purpose::STANDARD.encode(jpeg);
    format!("data:image/jpeg;base64,{text}")
}

impl Ausschnitt {
    pub fn daten_url(&self) -> String {
        daten_url(&self.jpeg)
    }
}

impl Bild {
    /// Rechnet einen Punkt im gezeigten Bild in einen Mauspunkt um.
    /// Das Modell rechnet in Pixeln des Bildes, das es gesehen hat; geklickt
    /// wird in logischen Punkten des Bildschirms — eine Umrechnung, eine Stelle.
    pub fn punkt(&self, x: f64, y: f64) -> (f64, f64) {
        (
            x / self.breite as f64 * self.punkte.0,
            y / self.hoehe as f64 * self.punkte.1,
        )
    }

    /// Der umgekehrte Weg: vom Bildschirmpunkt zum Pixel im gezeigten Bild.
    pub fn pixel(&self, x: f64, y: f64) -> (f64, f64) {
        (
            x / self.punkte.0 * self.breite as f64,
            y / self.punkte.1 * self.hoehe as f64,
        )
    }

    pub fn daten_url(&self) -> String {
        daten_url(&self.jpeg)
    }

    /// Schneidet ein Quadrat um den Punkt (in Pixeln des gezeigten Bildes) aus
    /// dem vollen Bild, ganz innerhalb des Bildes. Ein Drittel der Breite:
    /// groß genug, um einen schlechten Schätzpunkt aufzufangen.
    pub fn ausschnitt(&self, x: f64, y: f64) -> Result<Ausschnitt, String> {
        let (b, h) = self.voll.dimensions();
        let kante = (b / 3).clamp(640, 1100).min(b).min(h);
        let anfang = |anteil: f64, gesamt: u32| {
            ((anteil * gesamt as f64) as u32)
                .saturating_sub(kante / 2)
                .min(gesamt - kante)
        };
        let links = anfang(x / self.breite as f64, b);
        let oben = anfang(y / self.hoehe as f64, h);
        let stueck = image::imageops::crop_imm(&self.voll, links, oben, kante, kante).to_image();
        Ok(Ausschnitt {
            jpeg: als_jpeg(&stueck)?,
            kante,
            links,
            oben,
        })
    }

    /// Rechnet einen Punkt im Ausschnitt in Pixel des gezeigten Bildes zurück.
    pub fn aus_ausschnitt(&self, a: &Ausschnitt, x: f64, y: f64) -> (f64, f64) {
        (
            (a.links as f64 + x) / self.voll.width() as f64 * self.breite as f64,
            (a.oben as f64 + y) / self.voll.height() as f64 * self.hoehe as f64,
        )
    }

    /// Zeigen beide praktisch dasselbe? Verglichen wird ein Raster von
    /// Pixeln; eine tickende Uhr zählt noch nicht als Veränderung.
    pub fn wie(&self, anderes: &Bild) -> bool {
        if self.voll.dimensions() != anderes.voll.dimensions() {
            return false;
        }
        let paare = || self.voll.pixels().zip(anderes.voll.pixels()).step_by(97);
        let anders = paare()
            .filter(|(a, b)| (0..3).any(|i| a.0[i].abs_diff(b.0[i]) > 24))
            .count();
        anders * 1000 <= paare().count()
    }
}

/// Nimmt den Hauptbildschirm auf und verkleinert ihn auf `MAX_KANTE`.
pub fn aufnehmen() -> Result<Bild, String> {
    if !crate::system::bildschirm_erlaubt() {
        return Err("Die Bildschirmaufnahme ist noch nicht freigegeben.".into());
    }
    let pfad = crate::system::bildschirmfoto_pfad();
    crate::system::bildschirmfoto(&pfad)?;
    let roh = std::fs::read(&pfad).map_err(|e| format!("Bildschirmfoto nicht lesbar: {e}"))?;
    let _ = std::fs::remove_file(&pfad);
    verkleinern(&roh, crate::system::bildschirm_punkte())
}

fn als_jpeg(bild: &image::RgbImage) -> Result<Vec<u8>, String> {
    let mut aus = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut aus, 82)
        .encode_image(bild)
        .map_err(|e| format!("Bild nicht speicherbar: {e}"))?;
    Ok(aus)
}

/// Ein gemaltes Bild mit einem roten Kreis rechts oben, samt dessen Mitte:
/// damit lassen sich Modelle prüfen, ohne den Bildschirm zu zeigen. Die Lage
/// ist so gewählt, dass sich Pixel und Tausendstel klar unterscheiden.
pub fn probebild() -> Result<(Bild, (f64, f64)), String> {
    let (b, h) = (MAX_KANTE, 1018);
    let ziel = (1176.0, 254.0);
    let bild = image::RgbImage::from_fn(b, h, |x, y| {
        let im = |cx: f64, cy: f64, r: f64| (x as f64 - cx).hypot(y as f64 - cy) <= r;
        if im(ziel.0, ziel.1, 28.0) {
            image::Rgb([220, 38, 38])
        } else if im(392.0, 700.0, 28.0) {
            image::Rgb([37, 99, 235])
        } else {
            image::Rgb([243, 244, 246])
        }
    });
    let bild = Bild {
        jpeg: als_jpeg(&bild)?,
        breite: b,
        hoehe: h,
        punkte: (b as f64, h as f64),
        voll: bild,
    };
    Ok((bild, ziel))
}

/// Aus Bilddaten das Bild fürs Modell machen (eigene Funktion, damit sie ohne
/// Bildschirm testbar ist).
pub fn verkleinern(roh: &[u8], punkte: Option<(f64, f64)>) -> Result<Bild, String> {
    let orig =
        image::load_from_memory(roh).map_err(|e| format!("Bildschirmfoto nicht lesbar: {e}"))?;
    let (w0, h0) = (orig.width(), orig.height());
    let punkte = punkte.unwrap_or((w0 as f64, h0 as f64));
    let faktor = MAX_KANTE as f64 / w0.max(h0) as f64;
    let (bw, bh) = if faktor < 1.0 {
        (
            ((w0 as f64 * faktor).round() as u32).max(1),
            ((h0 as f64 * faktor).round() as u32).max(1),
        )
    } else {
        (w0, h0)
    };
    let voll = orig.into_rgb8();
    let jpeg = if (bw, bh) == (w0, h0) {
        als_jpeg(&voll)?
    } else {
        als_jpeg(&image::imageops::resize(
            &voll,
            bw,
            bh,
            image::imageops::FilterType::Triangle,
        ))?
    };
    Ok(Bild {
        jpeg,
        breite: bw,
        hoehe: bh,
        punkte,
        voll,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn punkt_rechnet_retina_und_verkleinerung_zurueck() {
        // 3024×1964 Pixel auf 1512×982 Punkten, verkleinert auf 1568×1018.
        let b = Bild {
            jpeg: Vec::new(),
            breite: 1568,
            hoehe: 1018,
            punkte: (1512.0, 982.0),
            voll: image::RgbImage::new(3024, 1964),
        };
        let (x, y) = b.punkt(784.0, 509.0);
        assert!((x - 756.0).abs() < 0.01);
        assert!((y - 491.0).abs() < 0.01);
        let (px, py) = b.pixel(x, y);
        assert!((px - 784.0).abs() < 0.01 && (py - 509.0).abs() < 0.01);
    }

    #[test]
    fn der_ausschnitt_bleibt_im_bild_und_rechnet_zurueck() {
        let b = Bild {
            jpeg: Vec::new(),
            breite: 1500,
            hoehe: 1000,
            punkte: (1500.0, 1000.0),
            voll: image::RgbImage::new(3000, 2000),
        };
        let a = b.ausschnitt(750.0, 500.0).unwrap();
        assert_eq!((a.kante, a.links, a.oben), (1000, 1000, 500));
        assert_eq!(b.aus_ausschnitt(&a, 500.0, 500.0), (750.0, 500.0));
        let ecke = b.ausschnitt(1500.0, 1000.0).unwrap();
        assert_eq!((ecke.links, ecke.oben), (2000, 1000));
    }

    #[test]
    fn nur_echte_aenderungen_zaehlen() {
        let bild = |farbe: u8| Bild {
            jpeg: Vec::new(),
            breite: 100,
            hoehe: 100,
            punkte: (100.0, 100.0),
            voll: image::RgbImage::from_pixel(1000, 1000, image::Rgb([farbe; 3])),
        };
        assert!(bild(10).wie(&bild(20)));
        assert!(!bild(10).wie(&bild(200)));
    }

    #[test]
    fn verkleinern_haelt_die_kante_ein_und_behaelt_die_seiten() {
        let mut png = Vec::new();
        let gross = image::RgbaImage::new(3024, 1964);
        image::DynamicImage::ImageRgba8(gross)
            .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
            .unwrap();
        let b = verkleinern(&png, Some((1512.0, 982.0))).unwrap();
        assert_eq!(b.breite, 1568);
        assert!(b.hoehe <= 1018 && b.hoehe >= 1016);
        assert_eq!(b.punkte, (1512.0, 982.0));
    }
}
