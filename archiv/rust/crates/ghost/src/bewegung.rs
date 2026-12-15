//! Wie der Zeiger fährt: Dauer, Bahn und Weichheit – reine Funktionen,
//! übernommen aus dem quiver-browser-Zeiger (`lib/bewegung.js`).
//!
//! Der Zeiger fährt **ursächlich**: Der echte Klick kommt erst, wenn die Fahrt
//! angekommen ist. Deshalb ist die Dauer kurz genug, dass Ghost nicht bummelt,
//! und lang genug, dass ein Mensch folgen kann.

/// Kürzeste und längste Fahrt in Millisekunden.
pub const DAUER_MIN: f64 = 160.0;
pub const DAUER_MAX: f64 = 420.0;
/// Ab dieser Strecke (logische Punkte) gilt die längste Fahrt.
pub const STRECKE_MAX: f64 = 1200.0;
/// Wie weit die Bahn seitlich ausholt, als Anteil der Strecke.
pub const BOGEN: f64 = 0.12;

/// Dauer einer Fahrt: wächst mit der Wurzel der Strecke.
pub fn dauer(von: (f64, f64), nach: (f64, f64)) -> f64 {
    let strecke = (nach.0 - von.0).hypot(nach.1 - von.1);
    if strecke < 1.0 {
        return 0.0;
    }
    let anteil = (strecke / STRECKE_MAX).sqrt().min(1.0);
    (DAUER_MIN + (DAUER_MAX - DAUER_MIN) * anteil).round()
}

/// Weich anfahren, weich ankommen (ease-in-out, kubisch). `t` ∈ [0, 1].
pub fn weich(t: f64) -> f64 {
    let x = t.clamp(0.0, 1.0);
    if x < 0.5 {
        4.0 * x * x * x
    } else {
        1.0 - (-2.0 * x + 2.0).powi(3) / 2.0
    }
}

/// Der Kontrollpunkt der Bahn: die Mitte, seitlich versetzt – eine Hand
/// fährt nie ganz gerade.
pub fn kontrollpunkt(von: (f64, f64), nach: (f64, f64)) -> (f64, f64) {
    let dx = nach.0 - von.0;
    let dy = nach.1 - von.1;
    let seite = if dx >= 0.0 { -1.0 } else { 1.0 };
    (
        (von.0 + nach.0) / 2.0 + seite * dy * BOGEN,
        (von.1 + nach.1) / 2.0 - seite * dx * BOGEN,
    )
}

/// Wo der Zeiger zum Zeitpunkt `t` (0…1, schon geglättet) steht:
/// quadratische Bézier-Kurve von `von` über den Kontrollpunkt nach `nach`.
pub fn punkt(von: (f64, f64), nach: (f64, f64), t: f64) -> (f64, f64) {
    let k = kontrollpunkt(von, nach);
    let u = 1.0 - t;
    (
        u * u * von.0 + 2.0 * u * t * k.0 + t * t * nach.0,
        u * u * von.1 + 2.0 * u * t * k.1 + t * t * nach.1,
    )
}

/// Weich ankommen für den Klick-Ring: `cubic-bezier(.2,.7,.3,1)`.
pub fn ring_weich(t: f64) -> f64 {
    let x = t.clamp(0.0, 1.0);
    // Bezier-Kurve über x annähern (Newton genügt hier).
    let mut u = x;
    for _ in 0..8 {
        let bez = 3.0 * (1.0 - u).powi(2) * u * 0.2 + 3.0 * (1.0 - u) * u * u * 0.3 + u.powi(3);
        let ableitung = 3.0 * (1.0 - u).powi(2) * 0.2
            + 6.0 * (1.0 - u) * u * (0.3 - 0.2)
            + 3.0 * u * u * (1.0 - 0.3);
        if ableitung.abs() < 1e-6 {
            break;
        }
        u = (u - (bez - x) / ableitung).clamp(0.0, 1.0);
    }
    let y = 3.0 * (1.0 - u).powi(2) * u * 0.7 + 3.0 * (1.0 - u) * u * u * 1.0 + u.powi(3);
    y.clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dauer_waechst_mit_der_strecke_aber_gebremst() {
        let kurz = dauer((0.0, 0.0), (10.0, 0.0));
        let mittel = dauer((0.0, 0.0), (600.0, 0.0));
        let lang = dauer((0.0, 0.0), (3000.0, 0.0));
        assert!(kurz >= DAUER_MIN && kurz < mittel);
        assert!(mittel < lang);
        assert_eq!(lang, DAUER_MAX);
        assert_eq!(dauer((5.0, 5.0), (5.0, 5.2)), 0.0);
    }

    #[test]
    fn weich_ist_am_anfang_und_ende_richtig() {
        assert_eq!(weich(0.0), 0.0);
        assert_eq!(weich(1.0), 1.0);
        assert!((weich(0.5) - 0.5).abs() < 1e-9);
        assert!(weich(0.25) < 0.25);
        assert!(weich(0.75) > 0.75);
    }

    #[test]
    fn punkt_beginnt_und_endet_am_ziel() {
        let von = (10.0, 20.0);
        let nach = (300.0, 200.0);
        assert_eq!(punkt(von, nach, 0.0), von);
        let ende = punkt(von, nach, 1.0);
        assert!((ende.0 - nach.0).abs() < 1e-9 && (ende.1 - nach.1).abs() < 1e-9);
        // Die Bahn ist leicht gebogen, nicht die Gerade.
        let mitte = punkt(von, nach, 0.5);
        let gerade = ((von.0 + nach.0) / 2.0, (von.1 + nach.1) / 2.0);
        assert!((mitte.0 - gerade.0).abs() + (mitte.1 - gerade.1).abs() > 1.0);
    }

    #[test]
    fn ring_weich_laeuft_von_null_nach_eins() {
        assert!((ring_weich(0.0)).abs() < 1e-6);
        assert!((ring_weich(1.0) - 1.0).abs() < 1e-6);
        let mut letzte = 0.0;
        for i in 1..=10 {
            let w = ring_weich(i as f64 / 10.0);
            assert!(w >= letzte - 1e-6, "muss steigen");
            letzte = w;
        }
    }
}
