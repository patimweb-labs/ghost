//! Prüft die Systemschicht an einem echten Programm: Vorn muss ein leerer
//! Texteditor stehen. Tippt und klickt wirklich, also nur in einer
//! Testumgebung starten: `systemtest <programm> <bild.png>`.
//! Mit `NUR_BILD` als Programm entsteht nur das Bildschirmfoto, mit
//! `NUR_SCHLUESSEL` wird nur der Schlüsselbund geprüft.

use ghost::system;
use std::time::{Duration, Instant};

fn warten(ms: u64) {
    std::thread::sleep(Duration::from_millis(ms));
}

fn main() -> Result<(), String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [programm, bild] = args.as_slice() else {
        return Err("Aufruf: systemtest <programm> <bild.png>".into());
    };
    if programm == "NUR_SCHLUESSEL" {
        if system::schluessel_laden().is_some() {
            return Err("Hier liegt schon ein Schlüssel, der bleibt unberührt.".into());
        }
        system::schluessel_sichern("nur-ein-test")?;
        let gleich = system::schluessel_laden().as_deref() == Some("nur-ein-test");
        println!("schlüssel: {gleich}");
        return Ok(());
    }
    if !system::bildschirm_erlaubt() {
        system::bildschirm_anfragen();
    }
    let start = Instant::now();
    while !system::bildschirm_erlaubt() {
        if start.elapsed() > Duration::from_secs(15) {
            return Err("Keine Freigabe".into());
        }
        warten(100);
    }
    if programm == "NUR_BILD" {
        return system::bildschirmfoto()?
            .save(bild)
            .map_err(|e| e.to_string());
    }
    println!("gesperrt: {}", system::gesperrt());
    println!("schirm: {:?}", system::schirm());
    let vorn = system::vordergrund_app()?;
    println!("vorn: {vorn:?}");
    if !vorn.is_some_and(|v| v.to_lowercase().contains(programm.as_str())) {
        return Err(format!("{programm} ist nicht vorn"));
    }
    let elemente = system::elemente(200);
    println!("elemente: {}", elemente.len());
    for e in elemente.iter().take(12) {
        println!("  {} „{}“ {:?}", e.art, e.name, e.mitte);
    }
    let vorher = system::bildschirmfoto()?;
    let (b, h) = system::bildschirm_punkte().ok_or("Kein Bildschirm")?;
    system::klick(b / 2.0, h / 2.0, false, false)?;
    println!("maus: {:?}", system::maus_ort());
    system::tippen("Ghost tippt: @/{}[]\\ ~ z y Z Y\nZeile zwei", &|| true)?;
    warten(500);
    let start = Instant::now();
    let nachher = system::bildschirmfoto()?;
    println!("foto: {:?} in {:?}", nachher.dimensions(), start.elapsed());
    nachher.save(bild).map_err(|e| e.to_string())?;
    if vorher == nachher {
        return Err("Auf dem Bildschirm hat sich nichts getan".into());
    }
    system::taste("ctrl+a")?;
    system::taste("delete")?;
    warten(300);
    system::scrollen(b / 2.0, h / 2.0, -2)?;
    system::ziehen((b / 2.0, h / 2.0), (b / 2.0 + 80.0, h / 2.0))?;
    println!("fertig");
    Ok(())
}
