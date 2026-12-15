import Foundation

/// Design-Tokens aus `tokens/`: flache Namen, Verweise aufgelöst.
public struct Tokens: Sendable, Equatable {
    private let werte: [String: String]

    public init(_ dateien: [Data]) throws {
        var roh: [String: String] = [:]
        func sammeln(_ w: JSONWert, _ pfad: String) {
            guard case .objekt(let o) = w else { return }
            if let v = o["$value"] {
                roh[pfad] = v.alsText ?? v.alsZahl.map { String($0) }
                return
            }
            for (k, v) in o where !k.hasPrefix("$") { sammeln(v, pfad.isEmpty ? k : "\(pfad).\(k)") }
        }
        for d in dateien { sammeln(try JSONWert.lesen(d), "") }
        werte = roh.mapValues { anfang in
            var v = anfang
            for _ in 0..<8 {
                guard v.hasPrefix("{"), v.hasSuffix("}"), let ziel = roh[String(v.dropFirst().dropLast())] else { break }
                v = ziel
            }
            return v
        }
    }

    /// Rot, Grün, Blau, Deckkraft von 0 bis 1.
    public func farbe(_ name: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard let h = werte[name], h.hasPrefix("#"), h.count == 7 || h.count == 9, let n = UInt64(h.dropFirst(), radix: 16) else { return nil }
        let v = h.count == 7 ? n << 8 | 0xFF : n
        func t(_ s: UInt64) -> Double { Double((v >> s) & 0xFF) / 255 }
        return (t(24), t(16), t(8), t(0))
    }

    public func mass(_ name: String) -> Double? {
        werte[name].flatMap { Double($0.replacingOccurrences(of: "px", with: "")) }
    }
}

/// Jede Farbe, die die Oberfläche benutzt. Der Test prüft sie in allen Themes.
public enum Farbe: String, CaseIterable, Sendable {
    case grund = "color.bg.canvas"
    case flaeche = "color.bg.panel"
    case gehoben = "color.bg.raised"
    case schwebend = "color.bg.hover"
    case linie = "color.border.subtle"
    case linieStark = "color.border.strong"
    case text = "color.text.default"
    case textLeise = "color.text.muted"
    case aufAkzent = "color.text.on-accent"
    case akzent = "color.akzent.normal"
    case akzentHell = "color.akzent.hell"
    case akzentTief = "color.akzent.tief"
    case akzentSanft = "color.akzent.sanft"
    case schein = "color.akzent.schein"
    case gut = "color.ok.normal"
    case warnung = "color.warnung.normal"
    case zeigerRand = "zeiger.rand"
    case zeigerKoerper = "zeiger.koerper"
}

public enum Mass: String, CaseIterable, Sendable {
    case a1 = "space.1"
    case a2 = "space.2"
    case a3 = "space.3"
    case a4 = "space.4"
    case a5 = "space.5"
    case a6 = "space.6"
    case rand = "size.rand"
    case radiusKnopf = "radius.knopf"
    case radiusKarte = "radius.karte"
    case schriftKlein = "font.size.sm"
    case schrift = "font.size.md"
    case schriftGross = "font.size.xl"
    case schriftTitel = "font.size.titel"
    case zeiger = "buehne.zeiger"
    case schildX = "buehne.schild-x"
    case schildY = "buehne.schild-y"
    case ring = "buehne.ring"
    case ringStrich = "buehne.ring-strich"
    case kante = "buehne.kante"
    case scheinKlein = "buehne.schein-klein"
    case scheinGross = "buehne.schein-gross"
    case leisteBreite = "buehne.leiste-breite"
    case leisteHoehe = "buehne.leiste-hoehe"
    case leisteAbstand = "buehne.leiste-abstand"
    case leisteSchatten = "buehne.leiste-schatten"
    case punkt = "buehne.punkt"
    case leisteSeite = "buehne.seitenleiste"
    case symbol = "buehne.symbol"
    case feldBreite = "buehne.feld-breite"
    case textHoehe = "buehne.text-hoehe"
    case einrichtungBreite = "buehne.einrichtung-breite"
    case einrichtungHoehe = "buehne.einrichtung-hoehe"
}
