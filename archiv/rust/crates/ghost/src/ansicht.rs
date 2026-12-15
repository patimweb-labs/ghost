//! Das Einrichtungsfenster: `zeichnen(modell) → Aktionen`. Keine Logik, kein
//! Zustand außerhalb des Modells; was der User ändert, steht danach im Modell
//! oder kommt als Aktion. Im Alltag bleibt es zu — Ghost wohnt in der
//! Menüleiste.

use ghost_oberflaeche::bausteine::{self, Knopfart};
use ghost_oberflaeche::egui::{self, Margin, RichText, Ui};
use ghost_oberflaeche::icons::Icon;
use ghost_oberflaeche::thema::{self, schrift, schrift_mittel, Farben, Thema};

use crate::modell::{Aktion, Bereich, Ladestand, Modell, Probe, Sprechtaste, Zustand};

pub fn zeichnen(ui: &mut Ui, m: &mut Modell, f: &Farben) -> Vec<Aktion> {
    let mut a = Vec::new();
    let rand = ui.max_rect();
    ui.painter().rect_filled(rand, 0, f.bg_canvas);
    egui::Frame::new()
        .inner_margin(Margin::same(24))
        .show(ui, |ui| {
            kopf(ui, m, f, &mut a);
            egui::ScrollArea::vertical()
                .auto_shrink([false, false])
                .show(ui, |ui| {
                    ui.add_space(10.0);
                    match m.bereich {
                        Bereich::Rechte => rechte(ui, m, f, &mut a),
                        Bereich::Modelle => modelle(ui, m, f, &mut a),
                        Bereich::Stimme => stimme(ui, m, f, &mut a),
                        Bereich::Sicherheit => sicherheit(ui, m, f, &mut a),
                        Bereich::Ablauf => ablauf(ui, m, f),
                    }
                });
        });
    a
}

fn kopf(ui: &mut Ui, m: &Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ui.label(
        RichText::new("Ghost einrichten")
            .font(thema::schrift_halbfett(22.0))
            .color(f.text_default),
    );
    let (text, farbe) = match m.fehlt() {
        Some(fehlt) => (fehlt.to_string(), f.warnung_normal),
        None => (
            format!(
                "Bereit. {} halten und sprechen, loslassen zum Ausführen.",
                m.einstellungen.sprechtaste.titel()
            ),
            f.text_muted,
        ),
    };
    ui.label(RichText::new(text).font(schrift(13.0)).color(farbe));
    if let Some(h) = &m.hinweis {
        ui.label(RichText::new(h).font(schrift(13.0)).color(f.warnung_normal));
    }
    ui.add_space(12.0);
    ui.horizontal(|ui| {
        for b in Bereich::ALLE {
            let art = if m.bereich == b {
                Knopfart::Haupt
            } else {
                Knopfart::Geist
            };
            if bausteine::knopf(ui, f, art, None, b.titel(), true).clicked() {
                a.push(Aktion::BereichWaehlen(b));
            }
        }
    });
    bausteine::linie(ui, f, 8.0);
}

// MARK: Bausteine dieses Fensters

fn ueberschrift(ui: &mut Ui, f: &Farben, text: &str) {
    ui.label(
        RichText::new(text)
            .font(schrift_mittel(13.0))
            .color(f.text_muted),
    );
    ui.add_space(6.0);
}

fn zeile(ui: &mut Ui, f: &Farben, text: &str) {
    ui.label(
        RichText::new(text)
            .font(schrift(14.0))
            .color(f.text_default),
    );
}

fn klein(ui: &mut Ui, f: &Farben, text: &str) {
    ui.label(RichText::new(text).font(schrift(12.0)).color(f.text_faint));
}

fn knopf(ui: &mut Ui, f: &Farben, text: &str, aktion: Aktion, a: &mut Vec<Aktion>) {
    if bausteine::knopf(ui, f, Knopfart::GeistKlein, None, text, true).clicked() {
        a.push(aktion);
    }
}

/// Ein Schalter mit Beschriftung; eine Änderung wird gleich gespeichert.
fn schalter(ui: &mut Ui, f: &Farben, text: &str, an: &mut bool, a: &mut Vec<Aktion>) {
    ui.horizontal(|ui| {
        if bausteine::schalter(ui, f, an, true, text).changed() {
            a.push(Aktion::Speichern);
        }
        ui.add_space(4.0);
        zeile(ui, f, text);
    });
}

fn feld(ui: &mut Ui, f: &Farben, name: &str, wert: &mut String, geheim: bool) -> bool {
    ui.horizontal(|ui| {
        ui.add_sized(
            [110.0, 22.0],
            egui::Label::new(RichText::new(name).font(schrift(13.0)).color(f.text_muted)),
        );
        ui.add(
            egui::TextEdit::singleline(wert)
                .password(geheim)
                .font(schrift(13.0))
                .align(egui::Align2::LEFT_CENTER)
                .desired_width(360.0),
        )
        .lost_focus()
    })
    .inner
}

/// Fortschritt, Fehler oder Ruhe eines Downloads. `laden` startet ihn.
fn ladezeile(
    ui: &mut Ui,
    f: &Farben,
    stand: &Ladestand,
    text: &str,
    laden: Aktion,
    a: &mut Vec<Aktion>,
) {
    match stand {
        Ladestand::Fehlt => {
            if bausteine::knopf(ui, f, Knopfart::Haupt, Some(Icon::Laden), text, true).clicked() {
                a.push(laden);
            }
        }
        Ladestand::Laedt { anteil, was } => {
            ui.horizontal(|ui| {
                bausteine::fortschritt(ui, f, *anteil, 260.0, 8.0);
                klein(ui, f, &format!("{:.0} % · {was}", anteil * 100.0));
                knopf(ui, f, "Abbrechen", Aktion::LadenAbbrechen, a);
            });
        }
        Ladestand::Startet(was) => klein(ui, f, was),
        Ladestand::Bereit => {
            bausteine::abzeichen(ui, "Bereit", f.ok_normal, f.ok_sanft);
        }
        Ladestand::Fehler(fehler) => {
            ui.label(
                RichText::new(fehler)
                    .font(schrift(13.0))
                    .color(f.warnung_normal),
            );
            knopf(ui, f, "Nochmal versuchen", laden, a);
        }
    }
}

// MARK: Rechte

fn rechte(ui: &mut Ui, m: &Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ueberschrift(ui, f, "FREIGABEN VON MACOS");
    let r = m.freigaben;
    freigabe(
        ui,
        f,
        "Bedienungshilfen",
        "Maus, Tastatur und die Sprechtaste",
        r.bedienungshilfen,
        Aktion::BedienungshilfenAnfragen,
        a,
    );
    freigabe(
        ui,
        f,
        "Bildschirmaufnahme",
        "Sehen, was zu tun ist. Gilt erst nach einem Neustart von Ghost.",
        r.bildschirm,
        Aktion::BildschirmAnfragen,
        a,
    );
    freigabe(
        ui,
        f,
        "Mikrofon",
        "Zuhören, solange du die Taste hältst",
        r.mikrofon,
        Aktion::MikrofonAnfragen,
        a,
    );
    if !r.bildschirm {
        knopf(ui, f, "Ghost neu starten", Aktion::NeuStarten, a);
    }
    ui.add_space(18.0);
    ueberschrift(ui, f, "AUSSEHEN");
    ui.horizontal(|ui| {
        for t in Thema::ALLE {
            let gewaehlt = m.einstellungen.thema() == t;
            if bausteine::knopf(ui, f, Knopfart::GeistKlein, None, t.titel(), !gewaehlt).clicked() {
                a.push(Aktion::ThemaWaehlen(t));
            }
        }
    });
}

fn freigabe(
    ui: &mut Ui,
    f: &Farben,
    titel: &str,
    wofuer: &str,
    ok: bool,
    aktion: Aktion,
    a: &mut Vec<Aktion>,
) {
    ui.horizontal(|ui| {
        zeile(ui, f, titel);
        if ok {
            bausteine::abzeichen(ui, "Erteilt", f.ok_normal, f.ok_sanft);
        } else {
            bausteine::abzeichen(ui, "Fehlt", f.warnung_normal, f.akzent_sanft);
            knopf(ui, f, "Erlauben …", aktion, a);
        }
    });
    klein(ui, f, wofuer);
    ui.add_space(8.0);
}

// MARK: Modelle

fn modelle(ui: &mut Ui, m: &mut Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ueberschrift(ui, f, "PLANEN: WAS IST ZU TUN?");
    klein(
        ui,
        f,
        "Bekommt deinen Auftrag, das Bildschirmfoto und die Namen der Knöpfe im vorderen Fenster.",
    );
    ui.add_space(6.0);
    let mut geaendert = feld(ui, f, "Adresse", &mut m.einstellungen.basis_url, false);
    geaendert |= feld(ui, f, "Modell", &mut m.einstellungen.modell, false);
    if geaendert {
        a.push(Aktion::Speichern);
    }
    modellwahl(ui, m, f, a);
    if m.einstellungen.lokal() {
        klein(ui, f, "Läuft auf diesem Mac, braucht keinen Schlüssel.");
    } else {
        if feld(ui, f, "Schlüssel", &mut m.einstellungen.schluessel, true) {
            a.push(Aktion::SchluesselSichern);
        }
        ui.horizontal(|ui| {
            knopf(
                ui,
                f,
                "Schlüssel aus pi übernehmen",
                Aktion::SchluesselAusPi,
                a,
            );
            klein(ui, f, "Liegt im Schlüsselbund.");
        });
    }
    ui.add_space(6.0);
    ui.horizontal(|ui| {
        let bereit = m.einstellungen.zugang() && m.probe != Probe::Laeuft;
        if bausteine::knopf(ui, f, Knopfart::Geist, None, "Verbindung prüfen", bereit).clicked() {
            a.push(Aktion::ModellProben);
        }
        let (text, farbe) = match &m.probe {
            Probe::Offen => (
                "Fragt mit einem gemalten Testbild, nie mit deinem Bildschirm.",
                f.text_faint,
            ),
            Probe::Laeuft => ("Fragt …", f.text_muted),
            Probe::Gut(t) => (t.as_str(), f.ok_normal),
            Probe::Schlecht(t) => (t.as_str(), f.warnung_normal),
        };
        ui.add(egui::Label::new(RichText::new(text).font(schrift(12.0)).color(farbe)).wrap());
    });
    ui.add_space(20.0);

    ueberschrift(ui, f, "TREFFEN: WO GENAU?");
    klein(
        ui,
        f,
        "Kennt macOS den Knopf, ist die Stelle exakt. Sonst sieht das Modell einen scharfen Ausschnitt und zielt noch einmal.",
    );
    ui.add_space(6.0);
    schalter(
        ui,
        f,
        "Vor dem Klick genauer hinsehen",
        &mut m.einstellungen.nachsehen,
        a,
    );
}

/// Die Modelle des Anbieters zum Anklicken.
fn modellwahl(ui: &mut Ui, m: &Modell, f: &Farben, a: &mut Vec<Aktion>) {
    if m.modelle.is_empty() {
        return;
    }
    ui.horizontal_wrapped(|ui| {
        for name in m.modelle.iter().take(12) {
            let art = if *name == m.einstellungen.modell {
                Knopfart::Haupt
            } else {
                Knopfart::GeistKlein
            };
            if bausteine::knopf(ui, f, art, None, name, true).clicked() {
                a.push(Aktion::ModellWaehlen(name.clone()));
            }
        }
    });
    klein(ui, f, "Ghost braucht ein Modell, das Bilder versteht.");
}

// MARK: Stimme

fn stimme(ui: &mut Ui, m: &Modell, f: &Farben, a: &mut Vec<Aktion>) {
    let p = ghost_stimme::katalog::PHONON_25;
    ueberschrift(ui, f, "SPRACHMODELL");
    zeile(ui, f, p.titel);
    klein(ui, f, p.beschreibung);
    ui.add_space(6.0);
    let text = format!("Laden ({} MB)", p.bytes() / 1_000_000);
    ladezeile(ui, f, &m.stimme, &text, Aktion::StimmeLaden, a);
    ui.add_space(18.0);
    ueberschrift(ui, f, "SPRECHTASTE");
    klein(
        ui,
        f,
        "Halten, sprechen, loslassen. Tonfeder nimmt ab Werk die rechte Befehlstaste.",
    );
    ui.add_space(6.0);
    ui.horizontal_wrapped(|ui| {
        for t in Sprechtaste::ALLE {
            let art = if m.einstellungen.sprechtaste == t {
                Knopfart::Haupt
            } else {
                Knopfart::Geist
            };
            if bausteine::knopf(ui, f, art, None, t.titel(), true).clicked() {
                a.push(Aktion::TasteWaehlen(t));
            }
        }
    });
}

// MARK: Sicherheit

fn sicherheit(ui: &mut Ui, m: &mut Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ueberschrift(ui, f, "WAS GHOST DARF");
    schalter(
        ui,
        f,
        "Maus und Tastatur bedienen",
        &mut m.einstellungen.schreiben,
        a,
    );
    klein(
        ui,
        f,
        "Aus heißt: Ghost sieht, antwortet und zeichnet, klickt und tippt aber nicht.",
    );
    ui.add_space(8.0);
    schalter(
        ui,
        f,
        "Schon mitdenken, während du sprichst",
        &mut m.einstellungen.vorlauf,
        a,
    );
    klein(
        ui,
        f,
        "In Sprechpausen geht ein Bildschirmfoto ans Modell. Geklickt wird erst nach dem Loslassen.",
    );
    ui.add_space(16.0);
    ueberschrift(ui, f, "ANHALTEN");
    klein(
        ui,
        f,
        "Maus bewegen, zweimal Esc, „Stopp“ oder einfach neu sprechen. Vor Löschen und Kaufen wartet Ghost drei Sekunden.",
    );
    ui.add_space(16.0);
    ueberschrift(ui, f, "GESPERRTE APPS");
    klein(
        ui,
        f,
        "Bundle-IDs, mit Komma getrennt. Liegt eine davon vorn, macht Ghost kein Foto und keine Eingabe.",
    );
    if ui
        .add(
            egui::TextEdit::multiline(&mut m.sperrliste_text)
                .font(schrift(13.0))
                .desired_rows(3)
                .desired_width(f32::INFINITY),
        )
        .lost_focus()
    {
        a.push(Aktion::Speichern);
    }
    ui.add_space(12.0);
    ui.horizontal(|ui| {
        zeile(ui, f, "Höchstens");
        if ui
            .add(egui::DragValue::new(&mut m.einstellungen.max_schritte).range(1..=40))
            .changed()
        {
            a.push(Aktion::Speichern);
        }
        zeile(ui, f, "Blicke auf den Bildschirm je Auftrag");
    });
}

// MARK: Ablauf

fn ablauf(ui: &mut Ui, m: &Modell, f: &Farben) {
    ueberschrift(ui, f, "LETZTER AUFTRAG");
    if m.schritte.is_empty() {
        klein(ui, f, "Noch nichts getan.");
        return;
    }
    zeile(ui, f, &m.aufgabe);
    let (text, farbe) = match &m.zustand {
        Zustand::Ruhe => ("Bereit.".to_string(), f.text_muted),
        Zustand::Laeuft { schritt, von } => (format!("Blick {schritt} von {von}"), f.akzent_normal),
        Zustand::Fertig(antwort) => (antwort.clone(), f.ok_normal),
        Zustand::Fehler(fehler) => (fehler.clone(), f.warnung_normal),
        Zustand::Gestoppt => ("Angehalten.".to_string(), f.warnung_normal),
    };
    ui.label(RichText::new(text).font(schrift(13.0)).color(farbe));
    ui.add_space(8.0);
    for s in &m.schritte {
        ui.horizontal_wrapped(|ui| {
            for (text, farbe) in [
                (format!("{:02}", s.nummer), f.text_faint),
                (s.titel.clone(), f.akzent_normal),
                (s.text.clone(), f.text_default),
            ] {
                ui.label(RichText::new(text).font(schrift(13.0)).color(farbe));
            }
        });
    }
}
