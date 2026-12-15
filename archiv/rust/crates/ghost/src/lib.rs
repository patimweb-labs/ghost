//! Ghost — der Computer auf Zuruf.
//!
//! `modell` ist die Wahrheit, `ansicht` zeichnet sie und liefert Aktionen,
//! `logik` führt aus und spricht mit dem Modell und dem System. Was je nach
//! Betriebssystem anders geht, steht in `system` — und nirgends sonst.

pub mod ansicht;
pub mod bewegung;
pub mod bildschirm;
pub mod lauf;
pub mod llm;
pub mod logik;
pub mod modell;
pub mod overlay;
pub mod system;
