import CoreGraphics
import Foundation

/// Wie der Zeiger fährt — Werte und Formeln aus dem quiver-browser
/// (`lib/bewegung.js`). Geklickt wird erst, wenn er angekommen ist.
public enum Bewegung {
    static let kuerzeste = 0.160
    static let laengste = 0.420
    static let weiteste = 1200.0
    static let bogen = 0.12

    public static func dauer(von: CGPoint, nach: CGPoint) -> Double {
        let strecke = hypot(nach.x - von.x, nach.y - von.y)
        guard strecke >= 1 else { return 0 }
        return kuerzeste + (laengste - kuerzeste) * min((strecke / weiteste).squareRoot(), 1)
    }

    public static func weich(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Quadratische Bézier-Kurve mit seitlichem Versatz: eine Hand fährt nie ganz gerade.
    public static func punkt(von: CGPoint, nach: CGPoint, _ t: Double) -> CGPoint {
        let dx = nach.x - von.x, dy = nach.y - von.y
        let seite: Double = dx >= 0 ? -1 : 1
        let kx = (von.x + nach.x) / 2 + seite * dy * bogen
        let ky = (von.y + nach.y) / 2 - seite * dx * bogen
        let u = 1 - t
        return CGPoint(
            x: u * u * von.x + 2 * u * t * kx + t * t * nach.x,
            y: u * u * von.y + 2 * u * t * ky + t * t * nach.y)
    }
}
