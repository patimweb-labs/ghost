//! Welche Tasten ergeben auf der eingestellten Belegung welches Zeichen? Das
//! Portal nimmt nur Tastencodes; die Belegung verrät XWayland.

use x11rb::connection::Connection;
use x11rb::protocol::xproto::ConnectionExt;

use crate::system::kombi::{Haupt, Kombi};

const STRG: i32 = 29;
const UMSCHALT: i32 = 42;
const ALT: i32 = 56;
const ALTGR: i32 = 100;
const META: i32 = 125;
const LEER: i32 = 57;

/// Tasten, die gleichzeitig unten sind, Zusatztasten zuerst.
pub type Griff = Vec<i32>;

pub struct Belegung {
    /// evdev-Code der ersten Zeile.
    erster: i32,
    spalten: usize,
    zeichen: Vec<u32>,
}

/// Das X11-Tastensymbol eines Zeichens; manche haben noch ein altes.
fn symbole(c: char) -> [u32; 2] {
    let u = c as u32;
    let alt = match c {
        '€' => 0x20ac,
        '–' => 0xaaa,
        '—' => 0xaa9,
        '…' => 0xaae,
        '„' => 0xafe,
        '“' => 0xad2,
        '”' => 0xad3,
        '‚' => 0xafd,
        '‘' => 0xad0,
        '’' => 0xad1,
        ' '..='~' | '\u{a0}'..='ÿ' => u,
        _ => 0,
    };
    [alt, 0x0100_0000 | u]
}

/// Tote Taste, die mit Leertaste dieses Zeichen ergibt.
fn tot(c: char) -> Option<u32> {
    Some(match c {
        '`' => 0xfe50,
        '´' => 0xfe51,
        '^' => 0xfe52,
        '~' => 0xfe53,
        _ => return None,
    })
}

/// Womit sich ein Zeichen ersetzen lässt, das die Tastatur nicht hat.
fn ersatz(c: char) -> Option<&'static str> {
    Some(match c {
        '…' => "...",
        '–' | '—' => "-",
        '„' | '“' | '”' | '«' | '»' => "\"",
        '‚' | '‘' | '’' => "'",
        '\u{a0}' => " ",
        '\r' => "",
        _ => return None,
    })
}

impl Belegung {
    pub fn laden() -> Result<Self, String> {
        let fehler = |e: &dyn std::fmt::Display| format!("Die Tastaturbelegung fehlt: {e}");
        let (x, _) = x11rb::connect(None).map_err(|e| fehler(&e))?;
        let (von, bis) = (x.setup().min_keycode, x.setup().max_keycode);
        let r = x
            .get_keyboard_mapping(von, bis - von + 1)
            .map_err(|e| fehler(&e))?
            .reply()
            .map_err(|e| fehler(&e))?;
        Ok(Self {
            erster: i32::from(von) - 8,
            spalten: usize::from(r.keysyms_per_keycode).max(1),
            zeichen: r.keysyms,
        })
    }

    fn symbol(&self, symbol: u32) -> Option<Griff> {
        if symbol == 0 {
            return None;
        }
        // Spalten: ohne, Umschalt, (zweite Belegung), AltGr, AltGr+Umschalt.
        for (spalte, dazu) in [
            (0, &[][..]),
            (1, &[UMSCHALT]),
            (4, &[ALTGR]),
            (5, &[ALTGR, UMSCHALT]),
        ] {
            if spalte >= self.spalten {
                break;
            }
            let zeile = self
                .zeichen
                .chunks(self.spalten)
                .position(|z| z.get(spalte) == Some(&symbol));
            if let Some(z) = zeile {
                let mut griff = dazu.to_vec();
                griff.push(self.erster + z as i32);
                return Some(griff);
            }
        }
        None
    }

    fn zeichen(&self, c: char) -> Option<Vec<Griff>> {
        match c {
            '\n' => return Some(vec![vec![28]]),
            '\t' => return Some(vec![vec![15]]),
            ' ' => return Some(vec![vec![LEER]]),
            _ => {}
        }
        if let Some(g) = symbole(c).into_iter().find_map(|s| self.symbol(s)) {
            return Some(vec![g]);
        }
        tot(c)
            .and_then(|s| self.symbol(s))
            .map(|g| vec![g, vec![LEER]])
    }

    pub fn text(&self, text: &str) -> Result<Vec<Griff>, String> {
        let mut aus = Vec::new();
        let mut fehlt = String::new();
        for c in text.chars() {
            let griffe = self.zeichen(c).or_else(|| {
                ersatz(c)?
                    .chars()
                    .map(|e| self.zeichen(e))
                    .collect::<Option<Vec<_>>>()
                    .map(|v| v.concat())
            });
            match griffe {
                Some(g) => aus.extend(g),
                None if !fehlt.contains(c) => fehlt.push(c),
                None => {}
            }
        }
        if fehlt.is_empty() {
            Ok(aus)
        } else {
            Err(format!(
                "Diese Zeichen gibt es auf deiner Tastatur nicht, nichts getippt: {fehlt}"
            ))
        }
    }

    pub fn kombi(&self, k: Kombi) -> Result<Griff, String> {
        let mut griff = Vec::new();
        for (an, code) in [
            (k.strg, STRG),
            (k.umschalt, UMSCHALT),
            (k.alt, ALT),
            (k.meta, META),
        ] {
            if an {
                griff.push(code);
            }
        }
        let haupt = match k.haupt {
            Haupt::Zeichen(c) => self
                .zeichen(c)
                .filter(|g| g.len() == 1)
                .map(|g| g.concat())
                .ok_or_else(|| format!("Die Taste „{c}“ gibt es auf deiner Tastatur nicht."))?,
            Haupt::F(n @ 1..=10) => vec![58 + i32::from(n)],
            Haupt::F(n) => vec![76 + i32::from(n)],
            Haupt::Meta => vec![META],
            Haupt::Enter => vec![28],
            Haupt::Tab => vec![15],
            Haupt::Esc => vec![1],
            Haupt::Leer => vec![LEER],
            Haupt::Rueck => vec![14],
            Haupt::Entf => vec![111],
            Haupt::Links => vec![105],
            Haupt::Rechts => vec![106],
            Haupt::Hoch => vec![103],
            Haupt::Runter => vec![108],
            Haupt::Pos1 => vec![102],
            Haupt::Ende => vec![107],
            Haupt::BildHoch => vec![104],
            Haupt::BildRunter => vec![109],
        };
        for c in haupt {
            if !griff.contains(&c) {
                griff.push(c);
            }
        }
        Ok(griff)
    }
}

/// Mit Feststelltaste käme alles in falscher Schreibung an.
pub fn feststelltaste_an() -> bool {
    let Ok(lampen) = std::fs::read_dir("/sys/class/leds") else {
        return false;
    };
    lampen
        .flatten()
        .filter(|l| l.file_name().to_string_lossy().ends_with("capslock"))
        .any(|l| {
            std::fs::read_to_string(l.path().join("brightness"))
                .is_ok_and(|t| !matches!(t.trim(), "" | "0"))
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::system::kombi::lesen;

    /// Ein Stück deutsche Belegung: q @, 7 /, e €, ^ (tot), leere Zeile.
    fn deutsch() -> Belegung {
        Belegung {
            erster: 16,
            spalten: 6,
            zeichen: [
                [0x71, 0x51, 0, 0, 0x40, 0],
                [0x37, 0x2f, 0, 0, 0x7b, 0],
                [0x65, 0x45, 0, 0, 0x20ac, 0],
                [0xfe52, 0xb0, 0, 0, 0, 0],
                [0; 6],
            ]
            .concat(),
        }
    }

    #[test]
    fn zeichen_brauchen_die_richtigen_zusatztasten() {
        let b = deutsch();
        assert_eq!(
            b.text("qQ@/€\n").unwrap(),
            vec![
                vec![16],
                vec![UMSCHALT, 16],
                vec![ALTGR, 16],
                vec![UMSCHALT, 17],
                vec![ALTGR, 18],
                vec![28]
            ]
        );
        // Tote Taste plus Leertaste.
        assert_eq!(b.text("^").unwrap(), vec![vec![19], vec![LEER]]);
    }

    #[test]
    fn fehlende_zeichen_verhindern_halben_text() {
        let f = deutsch().text("q語q語").unwrap_err();
        assert_eq!(f.matches('語').count(), 1);
    }

    #[test]
    fn kombinationen_folgen_der_belegung() {
        let b = deutsch();
        assert_eq!(b.kombi(lesen("ctrl+q").unwrap()).unwrap(), vec![STRG, 16]);
        assert_eq!(b.kombi(lesen("alt+f4").unwrap()).unwrap(), vec![ALT, 62]);
        assert_eq!(b.kombi(lesen("f12").unwrap()).unwrap(), vec![88]);
        assert_eq!(b.kombi(lesen("win").unwrap()).unwrap(), vec![META]);
    }
}
