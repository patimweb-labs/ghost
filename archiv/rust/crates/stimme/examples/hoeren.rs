//! Erkennt eine Rohdatei (16 kHz mono, f32 little endian):
//! `cargo run -p ghost-stimme --example hoeren -- <modellordner> <datei.raw>`

fn main() -> Result<(), String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [ordner, datei] = args.as_slice() else {
        return Err("Aufruf: hoeren <modellordner> <datei.raw>".into());
    };
    let roh = std::fs::read(datei).map_err(|e| e.to_string())?;
    let proben: Vec<f32> = roh
        .as_chunks::<4>()
        .0
        .iter()
        .map(|b| f32::from_le_bytes(*b))
        .collect();
    let start = std::time::Instant::now();
    let e = ghost_stimme::Erkenner::laden(std::path::Path::new(ordner), &mut |_, _| {})?;
    println!("geladen in {:.1?}", start.elapsed());
    let start = std::time::Instant::now();
    let text = e.erkennen(&proben)?;
    println!("{text}\nerkannt in {:.0?}", start.elapsed());
    Ok(())
}
