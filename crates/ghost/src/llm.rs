//! Der Weg zum Modell: eine Frage mit Bild, eine Antwort mit genau einer
//! Aktion. OpenAI-kompatibel, damit derselbe Code gegen DeepSeek, Mistral,
//! einen anderen Anbieter oder später ein lokales Modell spricht.

use std::time::Duration;

use serde::Deserialize;

use crate::bildschirm::Bild;
use crate::modell::Einstellungen;

/// Ein Schritt, wie ihn das Modell vorschlägt.
/// Eine Form, die Ghost auf den Bildschirm zeichnet (Kreis, Pfeil, Text …).
/// Koordinaten in Pixeln des gezeigten Bildes, wie beim Klicken.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "form", rename_all = "lowercase")]
pub enum Form {
    Kreis { x: f64, y: f64, r: f64 },
    Rechteck { x: f64, y: f64, w: f64, h: f64 },
    Pfeil { von: [f64; 2], nach: [f64; 2] },
    Linie { von: [f64; 2], nach: [f64; 2] },
    Text { x: f64, y: f64, text: String },
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "aktion", rename_all = "lowercase")]
pub enum Aktion {
    Klicken {
        x: f64,
        y: f64,
        #[serde(default)]
        taste: Option<String>,
        #[serde(default)]
        doppelt: bool,
    },
    Tippen {
        text: String,
    },
    Taste {
        kombi: String,
    },
    Scrollen {
        x: f64,
        y: f64,
        dy: i32,
    },
    Ziehen {
        von: [f64; 2],
        nach: [f64; 2],
    },
    Warten {
        #[serde(default)]
        ms: Option<u64>,
    },
    Zeichnen {
        formen: Vec<Form>,
    },
    Fertig {
        antwort: String,
    },
}

impl Aktion {
    /// Braucht diese Aktion Maus oder Tastatur?
    pub fn schreibt(&self) -> bool {
        !matches!(
            self,
            Aktion::Warten { .. } | Aktion::Fertig { .. } | Aktion::Zeichnen { .. }
        )
    }

    pub fn kurz(&self) -> String {
        match self {
            Aktion::Klicken { x, y, doppelt, .. } => {
                format!(
                    "klicken ({x:.0}, {y:.0}){}",
                    if *doppelt { " doppelt" } else { "" }
                )
            }
            Aktion::Tippen { text } => {
                format!("tippen: {}", text.chars().take(40).collect::<String>())
            }
            Aktion::Taste { kombi } => format!("Taste {kombi}"),
            Aktion::Scrollen { dy, .. } => format!("scrollen {dy}"),
            Aktion::Ziehen { von, nach } => {
                format!(
                    "ziehen ({:.0},{:.0}) → ({:.0},{:.0})",
                    von[0], von[1], nach[0], nach[1]
                )
            }
            Aktion::Warten { ms } => format!("warten {} ms", ms.unwrap_or(400)),
            Aktion::Zeichnen { formen } => format!("zeichnen ({} Formen)", formen.len()),
            Aktion::Fertig { antwort } => format!("fertig: {antwort}"),
        }
    }
}

/// Der Auftrag an das Modell. Deutsch, knapp, mit genau einem Ausgabeformat.
pub fn system_text() -> String {
    "Du bist Ghost und bedienst einen Mac. Du bekommst einen Screenshot des Bildschirms und \
     einen Auftrag. Antworte ausschließlich mit genau einem JSON-Objekt, ohne Erklärung, ohne \
     Code-Zaun. Die Koordinaten sind Pixel im gezeigten Bild, Ursprung oben links. Mögliche \
     Aktionen:\n\
     {\"aktion\":\"klicken\",\"x\":640,\"y\":412,\"taste\":\"links\",\"doppelt\":false}\n\
     {\"aktion\":\"tippen\",\"text\":\"Hallo\"}\n\
     {\"aktion\":\"taste\",\"kombi\":\"cmd+space\"}\n\
     {\"aktion\":\"scrollen\",\"x\":640,\"y\":412,\"dy\":-5}\n\
     {\"aktion\":\"ziehen\",\"von\":[100,200],\"nach\":[300,200]}\n\
     {\"aktion\":\"warten\",\"ms\":500}\n\
     {\"aktion\":\"zeichnen\",\"formen\":[{\"form\":\"kreis\",\"x\":640,\"y\":412,\"r\":36},{\"form\":\"pfeil\",\"von\":[900,300],\"nach\":[680,400]},{\"form\":\"text\",\"x\":560,\"y\":330,\"text\":\"hier klicken\"}]}\n\
     {\"aktion\":\"fertig\",\"antwort\":\"kurze Antwort für den Nutzer\"}\n\
     Ein Schritt pro Antwort. Wenn die Aufgabe erledigt ist oder nicht geht: fertig. \
     Klicke nicht auf Dinge, die nicht im Bild zu sehen sind. Mit \"zeichnen\" kannst du \
     etwas auf dem Bildschirm markieren (Kreis, Rechteck, Pfeil, Linie, Text) — etwa \
     um zu zeigen, wo geklickt werden soll, oder etwas zu erklären."
        .into()
}

/// Baut den Anfragekörper (eigene Funktion, damit er testbar ist).
pub fn anfrage_koerper(
    modell: &str,
    aufgabe: &str,
    verlauf: &[String],
    bild: &Bild,
    unfertig: bool,
) -> serde_json::Value {
    let mut text = format!(
        "Auftrag: {aufgabe}\nBild: {}×{} Pixel.\n",
        bild.breite, bild.hoehe
    );
    if unfertig {
        text.push_str(
            "Hinweis: Der Auftrag wird gerade noch gesprochen oder geschrieben und ist \
             möglicherweise nicht vollständig. Wenn schon eine Aktion sicher ist \
             (klicken, scrollen oder zeichnen), führe sie aus. Wenn nicht, antworte mit \
             {\"aktion\":\"warten\"}. Tippe im Vorlauf nichts und ziehe nichts.\n",
        );
    }
    if !verlauf.is_empty() {
        text.push_str("Bisher:\n");
        for zeile in verlauf {
            text.push_str("- ");
            text.push_str(zeile);
            text.push('\n');
        }
    }
    serde_json::json!({
        "model": modell,
        "temperature": 0,
        "max_tokens": 1500,
        "messages": [
            {"role": "system", "content": system_text()},
            {"role": "user", "content": [
                {"type": "text", "text": text},
                {"type": "image_url", "image_url": {"url": bild.daten_url()}}
            ]}
        ]
    })
}

/// Fragt das Modell. Gibt den Antworttext zurück (darin steht die Aktion).
pub fn fragen(
    e: &Einstellungen,
    aufgabe: &str,
    verlauf: &[String],
    bild: &Bild,
    unfertig: bool,
) -> Result<String, String> {
    let basis = e.basis_url.trim_end_matches('/');
    if basis.is_empty() {
        return Err("Keine Basis-Adresse eingestellt.".into());
    }
    let koerper = anfrage_koerper(&e.modell, aufgabe, verlauf, bild, unfertig);
    let antwort = ureq::post(&format!("{basis}/chat/completions"))
        .set("Authorization", &format!("Bearer {}", e.schluessel.trim()))
        .set("Content-Type", "application/json")
        .timeout(Duration::from_secs(90))
        .send_json(koerper)
        .map_err(|err| match err {
            ureq::Error::Status(code, r) => {
                let text = r.into_string().unwrap_or_default();
                let kurz: String = text.chars().take(200).collect();
                format!("Der Anbieter antwortet mit {code}: {kurz}")
            }
            ureq::Error::Transport(t) => format!("Keine Verbindung zum Modell: {t}"),
        })?;
    let wert: serde_json::Value = antwort
        .into_json()
        .map_err(|e| format!("Antwort nicht lesbar: {e}"))?;
    let inhalt = wert
        .pointer("/choices/0/message/content")
        .and_then(|c| c.as_str())
        .ok_or_else(|| "Die Antwort enthält keinen Text.".to_string())?;
    Ok(inhalt.to_string())
}

/// Liest die Aktion aus der Antwort: den ersten JSON-Block, auch wenn das
/// Modell einen Code-Zaun oder Geschwafel drumherum schreibt.
pub fn aktion_lesen(antwort: &str) -> Result<Aktion, String> {
    let start = antwort
        .find('{')
        .ok_or_else(|| format!("Keine Aktion in der Antwort: {}", kurz(antwort)))?;
    let ende = antwort
        .rfind('}')
        .filter(|e| *e > start)
        .ok_or_else(|| format!("Keine Aktion in der Antwort: {}", kurz(antwort)))?;
    let block = &antwort[start..=ende];
    serde_json::from_str::<Aktion>(block)
        .map_err(|e| format!("Aktion nicht lesbar ({e}): {}", kurz(block)))
}

fn kurz(text: &str) -> String {
    text.chars().take(160).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn liest_einen_klick_aus_reinem_json() {
        let a = aktion_lesen(r#"{"aktion":"klicken","x":12,"y":34}"#).unwrap();
        assert_eq!(
            a,
            Aktion::Klicken {
                x: 12.0,
                y: 34.0,
                taste: None,
                doppelt: false
            }
        );
    }

    #[test]
    fn liest_die_aktion_auch_aus_einem_code_zaun() {
        let antwort = "Gerne:\n```json\n{\"aktion\":\"fertig\",\"antwort\":\"erledigt\"}\n```\n";
        let a = aktion_lesen(antwort).unwrap();
        assert_eq!(
            a,
            Aktion::Fertig {
                antwort: "erledigt".into()
            }
        );
    }

    #[test]
    fn schreibt_nur_was_handelt() {
        assert!(!Aktion::Fertig {
            antwort: "x".into()
        }
        .schreibt());
        assert!(!Aktion::Warten { ms: None }.schreibt());
        assert!(Aktion::Tippen { text: "a".into() }.schreibt());
        assert!(Aktion::Taste {
            kombi: "esc".into()
        }
        .schreibt());
    }

    #[test]
    fn liest_zeichnen_mit_formen() {
        let a = aktion_lesen(
            r#"{"aktion":"zeichnen","formen":[{"form":"kreis","x":10,"y":20,"r":5},{"form":"text","x":1,"y":2,"text":"hier"}]}"#,
        )
        .unwrap();
        match a {
            Aktion::Zeichnen { formen } => {
                assert_eq!(formen.len(), 2);
                assert_eq!(
                    formen[0],
                    Form::Kreis {
                        x: 10.0,
                        y: 20.0,
                        r: 5.0
                    }
                );
            }
            anderes => panic!("falsch gelesen: {anderes:?}"),
        }
    }

    #[test]
    fn zeichnen_braucht_keine_schreibfreigabe() {
        assert!(!Aktion::Zeichnen { formen: vec![] }.schreibt());
    }

    #[test]
    fn ohne_json_ist_es_ein_fehler() {
        assert!(aktion_lesen("Ich sehe keinen Button.").is_err());
    }
}
