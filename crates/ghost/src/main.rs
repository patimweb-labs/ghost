//! Ghost — der Computer auf Zuruf. Fenster für macOS.

use ghost::logik::App;
use ghost_oberflaeche::egui;

struct Fenster(App);

impl eframe::App for Fenster {
    fn logic(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.0.takt(ctx);
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        self.0.zeichnen(ui);
    }
}

fn main() -> eframe::Result {
    if std::env::args().any(|a| a == "--selbsttest") {
        println!(
            "Ghost {} – Selbsttest in Ordnung",
            env!("CARGO_PKG_VERSION")
        );
        return Ok(());
    }
    let viewport = egui::ViewportBuilder::default()
        .with_title("Ghost")
        .with_app_id("de.weppelmann.ghost")
        .with_inner_size([880.0, 620.0])
        .with_min_inner_size([720.0, 520.0]);
    let optionen = eframe::NativeOptions {
        viewport,
        multisampling: 4,
        ..Default::default()
    };
    eframe::run_native(
        "Ghost",
        optionen,
        Box::new(move |cc| Ok(Box::new(Fenster(App::neu(&cc.egui_ctx))))),
    )
}
