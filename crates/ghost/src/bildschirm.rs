//! Bildschirmfoto: aufnehmen, verkleinern, Koordinaten umrechnen.

use base64::Engine;

/// Längste Kante, die das Modell zu sehen bekommt.
pub const MAX_KANTE: u32 = 1568;

/// Ein Bildschirmfoto, wie es an das Modell geht — mit dem Wissen, wie daraus
/// wieder Mauskoordinaten werden.
pub struct Bild {
    pub png: Vec<u8>,
    pub breite: u32,
    pub hoehe: u32,
    /// Größe des Hauptbildschirms in logischen Punkten (dort klickt die Maus).
    pub punkte: (f64, f64),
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

    pub fn daten_url(&self) -> String {
        format!(
            "data:image/png;base64,{}",
            base64::engine::general_purpose::STANDARD.encode(&self.png)
        )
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

/// Aus PNG-Bytes das Bild fürs Modell machen (eigene Funktion, damit sie ohne
/// Bildschirm testbar ist).
pub fn verkleinern(png: &[u8], punkte: Option<(f64, f64)>) -> Result<Bild, String> {
    let orig =
        image::load_from_memory(png).map_err(|e| format!("Bildschirmfoto nicht lesbar: {e}"))?;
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
    let rgba = if (bw, bh) == (w0, h0) {
        orig.to_rgba8()
    } else {
        image::imageops::resize(
            &orig.to_rgba8(),
            bw,
            bh,
            image::imageops::FilterType::Triangle,
        )
    };
    let mut klein = Vec::new();
    image::DynamicImage::ImageRgba8(rgba)
        .write_to(
            &mut std::io::Cursor::new(&mut klein),
            image::ImageFormat::Png,
        )
        .map_err(|e| format!("Bild nicht speicherbar: {e}"))?;
    Ok(Bild {
        png: klein,
        breite: bw,
        hoehe: bh,
        punkte,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn punkt_rechnet_retina_und_verkleinerung_zurueck() {
        // 3024×1964 Pixel auf 1512×982 Punkten, verkleinert auf 1568×1018.
        let b = Bild {
            png: Vec::new(),
            breite: 1568,
            hoehe: 1018,
            punkte: (1512.0, 982.0),
        };
        let (x, y) = b.punkt(784.0, 509.0);
        assert!((x - 756.0).abs() < 0.01);
        assert!((y - 491.0).abs() < 0.01);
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
