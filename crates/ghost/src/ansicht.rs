//! `zeichnen(modell) → Aktionen`. Keine Logik, kein Zustand außerhalb des
//! Modells; was der User ändert, steht danach im Modell oder kommt als Aktion.

use ghost_oberflaeche::bausteine::{self, Knopfart};
use ghost_oberflaeche::egui::{self, vec2, Margin, RichText, Ui};
use ghost_oberflaeche::icons::Icon;
use ghost_oberflaeche::thema::{self, schrift, schrift_mittel, Farben, Thema};

use crate::modell::{Aktion, Bereich, Modell, Zustand};

pub fn zeichnen(ui: &mut Ui, m: &mut Modell, f: &Farben) -> Vec<Aktion> {
    let mut a = Vec::new();
    let rand = ui.max_rect();
    ui.painter().rect_filled(rand, 0, f.bg_canvas);
    egui::Frame::new()
        .fill(f.bg_canvas)
        .inner_margin(Margin::same(24))
        .show(ui, |ui| {
            kopf(ui, m, f, &mut a);
            ui.add_space(18.0);
            match m.bereich {
                Bereich::Steuern => steuern(ui, m, f, &mut a),
                Bereich::Einstellungen => einstellungen(ui, m, f, &mut a),
            }
        });
    a
}

fn kopf(ui: &mut Ui, m: &mut Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ui.horizontal(|ui| {
        ui.vertical(|ui| {
            ui.label(
                RichText::new("Ghost")
                    .font(thema::schrift_halbfett(22.0))
                    .color(f.text_default),
            );
            ui.label(
                RichText::new("Der Computer auf Zuruf")
                    .font(schrift(12.0))
                    .color(f.text_muted),
            );
        });
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if bausteine::knopf(
                ui,
                f,
                Knopfart::GeistKlein,
                None,
                "Einstellungen",
                m.bereich == Bereich::Einstellungen,
            )
            .clicked()
            {
                a.push(Aktion::BereichWaehlen(Bereich::Einstellungen));
            }
            if bausteine::knopf(
                ui,
                f,
                Knopfart::GeistKlein,
                None,
                "Steuern",
                m.bereich == Bereich::Steuern,
            )
            .clicked()
            {
                a.push(Aktion::BereichWaehlen(Bereich::Steuern));
            }
        });
    });
    bausteine::linie(ui, f, 8.0);
}

fn ueberschrift(ui: &mut Ui, f: &Farben, text: &str) {
    ui.label(
        RichText::new(text)
            .font(schrift_mittel(13.0))
            .color(f.text_muted),
    );
    ui.add_space(6.0);
}

// MARK: Steuern

fn steuern(ui: &mut Ui, m: &mut Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ueberschrift(ui, f, "FREIGABEN");
    freigabe_zeile(
        ui,
        f,
        "Bedienungshilfen (Maus und Tastatur)",
        m.freigaben.bedienungshilfen,
        Aktion::BedienungshilfenAnfragen,
        a,
    );
    freigabe_zeile(
        ui,
        f,
        "Bildschirmaufnahme (sehen)",
        m.freigaben.bildschirm,
        Aktion::BildschirmAnfragen,
        a,
    );
    ui.add_space(16.0);

    ueberschrift(ui, f, "AUFTRAG");
    ui.add(
        egui::TextEdit::multiline(&mut m.aufgabe)
            .hint_text("Was soll Ghost tun? Zum Beispiel: Öffne den Finder und …")
            .font(schrift(14.0))
            .desired_rows(3)
            .desired_width(f32::INFINITY),
    );
    ui.add_space(10.0);
    ui.horizontal(|ui| {
        if bausteine::knopf(
            ui,
            f,
            Knopfart::Haupt,
            Some(Icon::Erledigt),
            "Los",
            m.start_erlaubt(),
        )
        .clicked()
        {
            a.push(Aktion::Start);
        }
        if bausteine::knopf(
            ui,
            f,
            Knopfart::Geist,
            Some(Icon::Stopp),
            "Stopp",
            m.zustand.laeuft(),
        )
        .clicked()
        {
            a.push(Aktion::Stopp);
        }
        ui.add_space(8.0);
        zustand_text(ui, m, f);
    });
    ui.add_space(14.0);

    ueberschrift(ui, f, "ABLAUF");
    egui::ScrollArea::vertical()
        .auto_shrink([false, false])
        .show(ui, |ui| {
            if m.schritte.is_empty() {
                ui.label(
                    RichText::new("Noch nichts getan.")
                        .font(schrift(13.0))
                        .color(f.text_faint),
                );
            }
            for s in &m.schritte {
                ui.horizontal_wrapped(|ui| {
                    ui.label(
                        RichText::new(format!("{:02}", s.nummer))
                            .font(schrift_mittel(12.0))
                            .color(f.text_faint),
                    );
                    ui.label(
                        RichText::new(&s.titel)
                            .font(schrift_mittel(12.0))
                            .color(f.akzent_normal),
                    );
                    ui.label(
                        RichText::new(&s.text)
                            .font(schrift(13.0))
                            .color(f.text_default),
                    );
                });
            }
        });

    if !m.freigaben.vollstaendig() || m.einstellungen.schluessel.trim().is_empty() {
        ui.add_space(10.0);
        bausteine::knopf(
            ui,
            f,
            Knopfart::GeistKlein,
            Some(Icon::Hinweis),
            "Erst Freigaben erteilen und Zugang einrichten",
            false,
        );
    }
}

fn freigabe_zeile(
    ui: &mut Ui,
    f: &Farben,
    titel: &str,
    ok: bool,
    aktion: Aktion,
    a: &mut Vec<Aktion>,
) {
    ui.horizontal(|ui| {
        ui.label(
            RichText::new(titel)
                .font(schrift(14.0))
                .color(f.text_default),
        );
        if ok {
            bausteine::abzeichen(ui, "Erteilt", f.ok_normal, f.ok_sanft);
        } else {
            bausteine::abzeichen(ui, "Fehlt", f.warnung_normal, f.akzent_sanft);
            if bausteine::knopf(ui, f, Knopfart::GeistKlein, None, "Erlauben …", true).clicked() {
                a.push(aktion);
            }
        }
    });
    ui.add_space(4.0);
}

fn zustand_text(ui: &mut Ui, m: &Modell, f: &Farben) {
    let (text, farbe) = match &m.zustand {
        Zustand::Ruhe => ("Bereit.".to_string(), f.text_muted),
        Zustand::Laeuft { schritt, von } => {
            (format!("Schritt {schritt} von {von} …"), f.akzent_normal)
        }
        Zustand::Fertig(antwort) => (format!("Fertig: {antwort}"), f.ok_normal),
        Zustand::Fehler(fehler) => (format!("Fehler: {fehler}"), f.warnung_normal),
        Zustand::Gestoppt => ("Gestoppt.".to_string(), f.warnung_normal),
    };
    ui.label(RichText::new(text).font(schrift(13.0)).color(farbe));
}

// MARK: Einstellungen

fn einstellungen(ui: &mut Ui, m: &mut Modell, f: &Farben, a: &mut Vec<Aktion>) {
    ueberschrift(ui, f, "MODELL");
    egui::Grid::new("modell")
        .num_columns(2)
        .spacing(vec2(16.0, 10.0))
        .show(ui, |ui| {
            ui.label(
                RichText::new("Basis-Adresse")
                    .font(schrift(13.0))
                    .color(f.text_muted),
            );
            ui.add(
                egui::TextEdit::singleline(&mut m.einstellungen.basis_url)
                    .font(schrift(13.0))
                    .desired_width(380.0),
            );
            ui.end_row();
            ui.label(
                RichText::new("Modell")
                    .font(schrift(13.0))
                    .color(f.text_muted),
            );
            ui.add(
                egui::TextEdit::singleline(&mut m.einstellungen.modell)
                    .font(schrift(13.0))
                    .desired_width(380.0),
            );
            ui.end_row();
            ui.label(
                RichText::new("Schlüssel")
                    .font(schrift(13.0))
                    .color(f.text_muted),
            );
            ui.horizontal(|ui| {
                ui.add(
                    egui::TextEdit::singleline(&mut m.einstellungen.schluessel)
                        .password(true)
                        .font(schrift(13.0))
                        .desired_width(300.0),
                );
                if bausteine::knopf(ui, f, Knopfart::GeistKlein, None, "Aus pi", true).clicked() {
                    a.push(Aktion::SchluesselAusPi);
                }
            });
            ui.end_row();
        });
    ui.add_space(6.0);
    ui.label(
        RichText::new("OpenAI-kompatibel. DeepSeek ist voreingestellt; die Adresse darf auch auf ein lokales Modell zeigen.")
            .font(schrift(12.0))
            .color(f.text_faint),
    );
    ui.add_space(18.0);

    ueberschrift(ui, f, "SICHERHEIT");
    ui.horizontal(|ui| {
        ui.label(
            RichText::new("Schreiben (Maus und Tastatur erlauben)")
                .font(schrift(14.0))
                .color(f.text_default),
        );
        let changed =
            bausteine::schalter(ui, f, &mut m.einstellungen.schreiben, true, "Schreiben").changed();
        if changed {
            a.push(Aktion::Speichern);
        }
    });
    ui.label(
        RichText::new("Standardmäßig aus: Ghost sieht nur, bis du es einschaltest.")
            .font(schrift(12.0))
            .color(f.text_faint),
    );
    ui.add_space(8.0);
    ui.horizontal(|ui| {
        ui.label(
            RichText::new("Vorlauf (schon handeln, während der Auftrag noch wächst)")
                .font(schrift(14.0))
                .color(f.text_default),
        );
        let changed =
            bausteine::schalter(ui, f, &mut m.einstellungen.vorlauf, true, "Vorlauf").changed();
        if changed {
            a.push(Aktion::Speichern);
        }
    });
    ui.add_space(10.0);
    ui.label(
        RichText::new("Sperrliste (Bundle-IDs, mit Komma getrennt)")
            .font(schrift(13.0))
            .color(f.text_muted),
    );
    ui.add(
        egui::TextEdit::singleline(&mut m.sperrliste_text)
            .font(schrift(13.0))
            .desired_width(f32::INFINITY),
    );
    ui.add_space(10.0);
    ui.horizontal(|ui| {
        ui.label(
            RichText::new("Höchstens Schritte")
                .font(schrift(13.0))
                .color(f.text_muted),
        );
        ui.add(egui::DragValue::new(&mut m.einstellungen.max_schritte).range(1..=40));
    });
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
    ui.add_space(20.0);
    if bausteine::knopf(ui, f, Knopfart::Haupt, None, "Speichern", true).clicked() {
        a.push(Aktion::Speichern);
    }
}
