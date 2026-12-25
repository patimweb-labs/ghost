//! Ghost — der Computer auf Zuruf. Wohnt in der Menüleiste.

#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

use ghost::logik::{App, Beginn};
use ghost_oberflaeche::egui;

/// Das Ankerfenster: ein durchsichtiger Punkt, an dem Bühne, Karte und
/// Einrichtung hängen. Wäre es versteckt, zeichnete eframe nur zehn Bilder pro
/// Sekunde und der Zeiger ruckelte.
struct Anker(App);

impl eframe::App for Anker {
    fn logic(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.0.takt(ctx);
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        self.0.zeichnen(&ctx);
    }

    fn clear_color(&self, _visuals: &egui::Visuals) -> [f32; 4] {
        [0.0; 4]
    }
}

/// `--treffertest <bild> <ziele>`: Wie genau trifft das eingestellte Modell,
/// erst mit einem, dann mit dem zweiten Blick? Geht mit Ghosts Einstellungen
/// und Schlüssel an den Anbieter und braucht keinen Bildschirm.
/// Jede Zeile der Zieldatei: `x;y;halbe Breite;halbe Höhe;Beschreibung`.
fn treffertest(bild: &str, ziele: &str) -> Result<(), String> {
    use ghost::bildschirm;
    use ghost::llm::{self, Aktion, Fund, Lage};
    use ghost::modell::Einstellungen;
    use std::time::Instant;

    let lesen = |p: &str| std::fs::read(p).map_err(|e| format!("{p}: {e}"));
    let bild = bildschirm::verkleinern(bildschirm::lesen(&lesen(bild)?)?, None)?;
    let ziele = String::from_utf8_lossy(&lesen(ziele)?).into_owned();
    let mut e = Einstellungen::laden();
    if !e.zugang() {
        return Err("Das planende Modell ist noch nicht eingerichtet.".into());
    }
    let (mass, abstand) = llm::proben(&e)?;
    println!("{}: {mass:?}, Probe {abstand:.0} Pixel daneben", e.modell);
    e.koordinaten = mass;
    let (mut erst, mut dann, mut alle) = (0, 0, 0);
    for zeile in ziele.lines() {
        let teile: Vec<&str> = zeile.splitn(5, ';').collect();
        let [x, y, hb, hh, was] = teile[..] else {
            continue;
        };
        let zahl = |t: &str| t.parse::<f64>().map_err(|f| format!("{zeile}: {f}"));
        let (x, y, hb, hh) = (zahl(x)?, zahl(y)?, zahl(hb)?, zahl(hh)?);
        let daneben = |p: (f64, f64)| {
            let (px, py) = bild.punkt(p.0, p.1);
            (px - x, py - y)
        };
        let trifft = |(dx, dy): (f64, f64)| dx.abs() <= hb && dy.abs() <= hh;
        alle += 1;
        let start = Instant::now();
        let aufgabe = format!("Klicke auf: {was}");
        let lage = Lage {
            aufgabe: &aufgabe,
            ..Default::default()
        };
        let plan = llm::plan_lesen(&llm::fragen(&e, &lage, &bild)?)?;
        let t1 = start.elapsed();
        let Some(Aktion::Klicken { x: ax, y: ay, .. }) = plan
            .into_iter()
            .next()
            .map(|a| a.in_pixel(mass, bild.breite, bild.hoehe))
        else {
            println!("{was}: kein Klick geplant");
            continue;
        };
        let eins = daneben((ax, ay));
        erst += u32::from(trifft(eins));
        let start = Instant::now();
        let zwei = llm::nachsehen(&e, was, &bild, (ax, ay))?;
        let t2 = start.elapsed();
        let text = match zwei {
            Fund::Da(nx, ny) => {
                let d = daneben((nx, ny));
                dann += u32::from(trifft(d));
                let wie = if trifft(d) { "ok" } else { "NEIN" };
                format!("{wie} {:+.0},{:+.0}", d.0, d.1)
            }
            Fund::Fehlt => "nicht gefunden".into(),
        };
        println!(
            "{was}: erst {:+.0},{:+.0} in {t1:.1?}, dann {text} in {t2:.1?}",
            eins.0, eins.1
        );
    }
    println!("Getroffen von {alle}: {erst} mit einem Blick, {dann} mit dem zweiten");
    Ok(())
}

fn main() -> eframe::Result {
    ghost::system::konsole();
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--selbsttest") => {
            println!(
                "Ghost {} – Selbsttest in Ordnung",
                env!("CARGO_PKG_VERSION")
            );
            return Ok(());
        }
        Some("--treffertest") => {
            let [_, bild, ziele] = args.as_slice() else {
                eprintln!("--treffertest <bild> <ziele>");
                return Ok(());
            };
            if let Err(f) = treffertest(bild, ziele) {
                eprintln!("{f}");
            }
            return Ok(());
        }
        _ => {}
    }
    if !ghost::system::einzige_instanz() {
        eprintln!("Ghost läuft schon.");
        return Ok(());
    }
    let beginn = match args.as_slice() {
        [a, ..] if a == "--vorfuehrung" => Beginn::Vorfuehrung,
        [a, text, ..] if a == "--auftrag" => Beginn::Auftrag(text.clone()),
        _ => Beginn::Normal,
    };
    let viewport = egui::ViewportBuilder::default()
        .with_title("Ghost-Anker")
        .with_app_id("de.weppelmann.ghost")
        .with_inner_size([1.0, 1.0])
        .with_position([0.0, 0.0])
        .with_decorations(false)
        .with_transparent(true)
        .with_active(false)
        .with_resizable(false)
        .with_taskbar(false);
    let viewport = ghost::system::buehnenfenster(viewport, true);
    let mut optionen = eframe::NativeOptions {
        viewport,
        multisampling: 4,
        ..Default::default()
    };
    ghost::system::leise_starten(&mut optionen);
    eframe::run_native(
        "Ghost",
        optionen,
        Box::new(move |cc| Ok(Box::new(Anker(App::neu(&cc.egui_ctx, beginn))))),
    )
}
