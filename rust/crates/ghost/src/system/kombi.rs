//! Liest Tastenkombinationen, wie das Modell sie schreibt („ctrl+shift+s“).
//! Rein und für Windows und Linux gleich; der Mac hat eigene Tasten.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Haupt {
    Zeichen(char),
    F(u8),
    /// Die Windows- oder Meta-Taste allein.
    Meta,
    Enter,
    Tab,
    Esc,
    Leer,
    Rueck,
    Entf,
    Links,
    Rechts,
    Hoch,
    Runter,
    Pos1,
    Ende,
    BildHoch,
    BildRunter,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Kombi {
    pub strg: bool,
    pub umschalt: bool,
    pub alt: bool,
    pub meta: bool,
    pub haupt: Haupt,
}

fn haupt(name: &str) -> Option<Haupt> {
    Some(match name {
        "return" | "enter" | "eingabe" => Haupt::Enter,
        "tab" => Haupt::Tab,
        "esc" | "escape" => Haupt::Esc,
        "space" | "leer" | "leertaste" => Haupt::Leer,
        "backspace" => Haupt::Rueck,
        "delete" | "del" | "entf" | "loeschen" => Haupt::Entf,
        "left" | "links" => Haupt::Links,
        "right" | "rechts" => Haupt::Rechts,
        "up" | "oben" => Haupt::Hoch,
        "down" | "unten" => Haupt::Runter,
        "home" | "pos1" => Haupt::Pos1,
        "end" | "ende" => Haupt::Ende,
        "pageup" | "page_up" | "pgup" => Haupt::BildHoch,
        "pagedown" | "page_down" | "pgdn" => Haupt::BildRunter,
        "plus" => Haupt::Zeichen('+'),
        "minus" => Haupt::Zeichen('-'),
        "komma" => Haupt::Zeichen(','),
        "punkt" => Haupt::Zeichen('.'),
        "slash" => Haupt::Zeichen('/'),
        _ => {
            if let Some(n) = name.strip_prefix('f').and_then(|n| n.parse().ok()) {
                return (1..=12).contains(&n).then_some(Haupt::F(n));
            }
            let mut z = name.chars();
            match (z.next(), z.next()) {
                (Some(c), None) => Haupt::Zeichen(c),
                _ => return None,
            }
        }
    })
}

pub fn lesen(text: &str) -> Result<Kombi, String> {
    let mut k = Kombi {
        strg: false,
        umschalt: false,
        alt: false,
        meta: false,
        haupt: Haupt::Meta,
    };
    let mut gefunden = None;
    for teil in text.split('+').map(|t| t.trim().to_lowercase()) {
        match teil.as_str() {
            "" => {}
            // Manche Modelle denken trotzdem an den Mac.
            "ctrl" | "control" | "strg" | "cmd" | "command" => k.strg = true,
            "shift" | "umschalt" => k.umschalt = true,
            "alt" | "option" | "opt" => k.alt = true,
            "win" | "windows" | "super" | "meta" => k.meta = true,
            name => {
                if gefunden.is_some() {
                    return Err(format!("Zwei Haupttasten in „{text}“"));
                }
                gefunden = Some(
                    haupt(name).ok_or_else(|| format!("Unbekannte Taste in „{text}“: {name}"))?,
                );
            }
        }
    }
    match gefunden {
        Some(h) => k.haupt = h,
        None if k.meta => k.meta = false,
        None => return Err(format!("Keine Haupttaste in „{text}“")),
    }
    Ok(k)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn liest_kombinationen() {
        let k = lesen("Ctrl + Shift+S").unwrap();
        assert!(k.strg && k.umschalt && !k.alt && !k.meta);
        assert_eq!(k.haupt, Haupt::Zeichen('s'));
        assert_eq!(lesen("alt+f4").unwrap().haupt, Haupt::F(4));
        assert_eq!(lesen("ctrl+plus").unwrap().haupt, Haupt::Zeichen('+'));
    }

    #[test]
    fn die_meta_taste_geht_auch_allein() {
        let k = lesen("win").unwrap();
        assert_eq!((k.haupt, k.meta), (Haupt::Meta, false));
        assert!(lesen("win+e").unwrap().meta);
    }

    #[test]
    fn unsinn_ist_ein_fehler() {
        for t in ["", "ctrl", "f13", "quatsch", "a+b"] {
            assert!(lesen(t).is_err(), "{t}");
        }
    }
}
