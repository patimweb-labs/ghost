import CoreGraphics
import Foundation

/// Reine Geometrie für beides: Anmerkungen über dem Bildschirm und Striche,
/// die Ghost mit gedrückter Maustaste in einem Programm zieht.
public enum Linienzug {
    /// Punkte in gleichmäßigem Abstand; Anfang und Ende bleiben genau.
    static func gleichmaessig(_ p: [CGPoint], abstand: Double) -> [CGPoint] {
        guard var letzter = p.first, abstand > 0 else { return p }
        var aus = [letzter]
        for ziel in p.dropFirst() {
            let strecke = hypot(ziel.x - letzter.x, ziel.y - letzter.y)
            let teile = max(1, Int((strecke / abstand).rounded(.up)))
            for i in 1...teile where strecke > 0 {
                let t = Double(i) / Double(teile)
                aus.append(CGPoint(x: letzter.x + (ziel.x - letzter.x) * t, y: letzter.y + (ziel.y - letzter.y) * t))
            }
            letzter = ziel
        }
        return aus
    }

    /// Weiche Kurve durch alle Punkte (Catmull-Rom).
    static func kurve(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var aus = [p[0]]
        for i in 0..<(p.count - 1) {
            let a = p[max(i - 1, 0)], b = p[i], c = p[i + 1], d = p[min(i + 2, p.count - 1)]
            func wert(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
                let eins = (c - a) * t
                let zwei = (2 * a - 5 * b + 4 * c - d) * t * t
                let drei = (3 * b - a - 3 * c + d) * t * t * t
                return 0.5 * (2 * b + eins + zwei + drei)
            }
            for s in 1...12 {
                let t = Double(s) / 12
                aus.append(CGPoint(x: wert(a.x, b.x, c.x, d.x, t), y: wert(a.y, b.y, c.y, d.y, t)))
            }
        }
        return aus
    }

    static func ellipse(_ r: CGRect, umlauf: Double = 1, ab: Double = -.pi / 2) -> [CGPoint] {
        let teile = max(24, min(180, Int((r.width + r.height) / 6)))
        return (0...teile).map { i in
            let w = ab + Double(i) / Double(teile) * 2 * .pi * umlauf
            return CGPoint(x: r.midX + r.width / 2 * cos(w), y: r.midY + r.height / 2 * sin(w))
        }
    }

    static func rechteck(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)]
    }

    static func zwischen(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

/// Ein Strich mit gedrückter Maustaste, in Pixeln des Fensterbilds.
public struct Strich: Sendable, Equatable {
    public enum Form: String, Sendable, Equatable, CaseIterable { case linie, kurve, rechteck, ellipse }
    public static let hoechstensStriche = 80
    public static let hoechstensPunkte = 400

    public let form: Form
    public let punkte: [CGPoint]

    public init(_ form: Form, _ punkte: [CGPoint]) {
        self.form = form
        self.punkte = punkte
    }

    /// Der Weg des Zeigers. Dicht genug, dass Malprogramme keine Ecken daraus machen.
    public func bahn(abstand: Double) -> [CGPoint] {
        guard let a = punkte.first, let b = punkte.last else { return [] }
        let roh = switch form {
        case .linie: punkte
        case .kurve: Linienzug.kurve(punkte)
        case .rechteck: Linienzug.rechteck(Linienzug.zwischen(a, b))
        case .ellipse: Linienzug.ellipse(Linienzug.zwischen(a, b))
        }
        return Linienzug.gleichmaessig(roh, abstand: abstand)
    }
}

/// Was Ghost für den Nutzer über den Bildschirm zeichnet. Im Programm darunter ändert sich nichts.
public enum Zeichen: String, Sendable, Equatable, CaseIterable { case kreis, rahmen, pfeil, unterstrich, stift, notiz }

/// Eine fertige Anmerkung in Bildschirmpunkten.
public struct Anmerkung: Sendable, Equatable {
    public let linien: [[CGPoint]]
    public let text: String?
    /// Linke obere Ecke des Texts.
    public let textort: CGPoint

    /// So viel Platz rechnet Ghost für einen Text.
    static let textmass = CGSize(width: 240, height: 64)

    /// `um`: was gemeint ist. `flaeche`: der Bildschirm, auf dem alles bleiben muss.
    public init(_ art: Zeichen, um r: CGRect, punkte: [CGPoint] = [], text: String?, flaeche: CGRect) {
        self.text = text.flatMap { $0.isEmpty ? nil : $0 }
        var rest = r
        switch art {
        case .kreis:
            rest = r.insetBy(dx: -max(10, r.width * 0.12), dy: -max(8, r.height * 0.25))
            // Etwas mehr als einmal herum, wie von Hand.
            linien = [Linienzug.ellipse(rest, umlauf: 1.06, ab: -2.2)]
        case .rahmen:
            rest = r.insetBy(dx: -5, dy: -5)
            linien = [Linienzug.rechteck(rest)]
        case .unterstrich:
            linien = [[CGPoint(x: r.minX, y: r.maxY + 3), CGPoint(x: r.maxX, y: r.maxY + 3)]]
            rest = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + 6)
        case .stift:
            let weg = Linienzug.kurve(punkte)
            linien = [weg]
            if let a = weg.first { rest = weg.reduce(CGRect(origin: a, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } }
        case .notiz:
            linien = []
        case .pfeil:
            let (schaft, spitze) = Self.pfeil(auf: r, flaeche: flaeche)
            linien = [schaft, spitze]
            rest = CGRect(origin: schaft[0], size: .zero)
        }
        textort = Self.textort(neben: rest, flaeche: flaeche)
    }

    /// Der Pfeil kommt von dort, wo Platz ist: aus Richtung der Bildschirmmitte.
    private static func pfeil(auf r: CGRect, flaeche: CGRect) -> ([CGPoint], [CGPoint]) {
        var dx = flaeche.midX - r.midX, dy = flaeche.midY - r.midY
        if hypot(dx, dy) < 1 { (dx, dy) = (1, 1) }
        let l = hypot(dx, dy)
        (dx, dy) = (dx / l, dy / l)
        // Bis zum Rand des Ziels, nicht hinein.
        let rand = min(dx == 0 ? .infinity : r.width / 2 / abs(dx), dy == 0 ? .infinity : r.height / 2 / abs(dy)) + 6
        let kopf = CGPoint(x: r.midX + dx * rand, y: r.midY + dy * rand)
        let ende = CGPoint(x: kopf.x + dx * 110, y: kopf.y + dy * 110)
        func fluegel(_ w: Double) -> CGPoint {
            CGPoint(x: kopf.x + (dx * cos(w) - dy * sin(w)) * 20, y: kopf.y + (dx * sin(w) + dy * cos(w)) * 20)
        }
        return ([ende, kopf], [fluegel(0.5), kopf, fluegel(-0.5)])
    }

    private static func textort(neben r: CGRect, flaeche f: CGRect) -> CGPoint {
        let unten = r.maxY + 8
        let y = unten + textmass.height <= f.maxY ? unten : r.minY - 8 - textmass.height
        return CGPoint(
            x: min(max(r.minX, f.minX + 8), max(f.minX + 8, f.maxX - textmass.width - 8)), y: min(max(y, f.minY + 8), max(f.minY + 8, f.maxY - textmass.height)))
    }
}
