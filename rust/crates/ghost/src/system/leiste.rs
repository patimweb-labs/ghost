//! Das Symbol in der Menüleiste, im Infobereich oder in der Kontrollleiste:
//! Ghosts eigentliches Zuhause.

use std::sync::mpsc::{channel, Receiver};
use std::sync::Arc;

use tray_icon::menu::{CheckMenuItem, Menu, MenuEvent, MenuId, MenuItem, PredefinedMenuItem};
use tray_icon::{Icon, TrayIcon, TrayIconBuilder};

use super::{LeistenBefehl, LeistenStand};

pub struct Leiste {
    _symbol: TrayIcon,
    stand: MenuItem,
    stopp: MenuItem,
    schreiben: CheckMenuItem,
    gezeigt: Option<LeistenStand>,
    ids: Vec<(MenuId, LeistenBefehl)>,
    ereignisse: Receiver<MenuId>,
}

impl Leiste {
    /// Muss auf dem Haupt-Thread laufen, während die Ereignisschleife läuft.
    pub fn neu(wecken: Arc<dyn Fn() + Send + Sync>) -> Option<Self> {
        // Der Mac färbt eine Schablone selbst ein, die anderen zeigen das Bild.
        let bild: &[u8] = if cfg!(target_os = "macos") {
            include_bytes!("../../icons/leiste.png")
        } else {
            include_bytes!("../../icons/symbol.png")
        };
        let bild = image::load_from_memory(bild).ok()?.into_rgba8();
        let (b, h) = bild.dimensions();
        let icon = Icon::from_rgba(bild.into_raw(), b, h).ok()?;
        let stand = MenuItem::new("Ghost", false, None);
        let auftrag = MenuItem::new("Auftrag schreiben …", true, None);
        let stopp = MenuItem::new("Stopp", false, None);
        let schreiben = CheckMenuItem::new("Maus und Tastatur erlauben", true, false, None);
        let einrichtung = MenuItem::new("Einrichtung …", true, None);
        let beenden = MenuItem::new("Ghost beenden", true, None);
        let menue = Menu::new();
        menue
            .append_items(&[
                &stand,
                &PredefinedMenuItem::separator(),
                &auftrag,
                &stopp,
                &PredefinedMenuItem::separator(),
                &schreiben,
                &einrichtung,
                &PredefinedMenuItem::separator(),
                &beenden,
            ])
            .ok()?;
        let (tx, ereignisse) = channel();
        MenuEvent::set_event_handler(Some(move |e: MenuEvent| {
            let _ = tx.send(e.id);
            wecken();
        }));
        let symbol = TrayIconBuilder::new()
            .with_icon(icon)
            .with_tooltip("Ghost")
            .with_menu(Box::new(menue))
            .build()
            .ok()?;
        #[cfg(target_os = "macos")]
        symbol.set_icon_as_template(true);
        let ids = vec![
            (auftrag.id().clone(), LeistenBefehl::Auftrag),
            (stopp.id().clone(), LeistenBefehl::Stopp),
            (schreiben.id().clone(), LeistenBefehl::Schreiben),
            (einrichtung.id().clone(), LeistenBefehl::Einrichtung),
            (beenden.id().clone(), LeistenBefehl::Beenden),
        ];
        Some(Self {
            _symbol: symbol,
            stand,
            stopp,
            schreiben,
            gezeigt: None,
            ids,
            ereignisse,
        })
    }

    pub fn befehle(&self) -> Vec<LeistenBefehl> {
        self.ereignisse
            .try_iter()
            .filter_map(|id| self.ids.iter().find(|(i, _)| *i == id).map(|(_, b)| *b))
            .collect()
    }

    pub fn zeigen(&mut self, stand: LeistenStand) {
        if self.gezeigt.as_ref() != Some(&stand) {
            self.stand.set_text(&stand.text);
            self.stopp.set_enabled(stand.laeuft);
            self.schreiben.set_checked(stand.schreiben);
            self.gezeigt = Some(stand);
        }
    }
}
