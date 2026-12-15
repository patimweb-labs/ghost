import Foundation

public enum Marke: String, Sendable, Equatable { case text, davor, dahinter }

/// Findet eine Stelle in einem Text, auch wenn sie mehrfach vorkommt.
public enum Textstelle {
    /// `vor` und `nach` sind der Wortlaut unmittelbar davor und dahinter.
    /// Ergebnis in UTF-16-Einheiten, wie macOS sie für Markierungen will.
    public static func finden(_ gesucht: String, in text: String, vor: String = "", nach: String = "", marke: Marke = .text) throws -> NSRange {
        guard !gesucht.isEmpty else { throw Werkzeugfehler("„text“ fehlt.") }
        let ganz = text as NSString
        var treffer: [NSRange] = []
        var ab = 0
        while ab < ganz.length {
            let r = ganz.range(of: vor + gesucht + nach, options: .literal, range: NSRange(location: ab, length: ganz.length - ab))
            guard r.location != NSNotFound else { break }
            treffer.append(NSRange(location: r.location + vor.utf16.count, length: gesucht.utf16.count))
            ab = r.location + 1
        }
        guard let t = treffer.first else { throw Werkzeugfehler("Diese Stelle steht nicht im Feld. Lies den genauen Wortlaut mit „lesen“.") }
        guard treffer.count == 1 else { throw Werkzeugfehler("Die Stelle kommt \(treffer.count)-mal vor. Gib mit „vor“ oder „nach“ an, was direkt daneben steht.") }
        switch marke {
        case .text: return t
        case .davor: return NSRange(location: t.location, length: 0)
        case .dahinter: return NSRange(location: NSMaxRange(t), length: 0)
        }
    }

    /// Der Menüpfad mit den Auslassungspunkten, die laut Fehlermeldung dazugehören.
    public static func mitPunkten(_ pfad: [String], laut meldung: String) -> [String]? {
        for (i, teil) in pfad.enumerated() where meldung.contains("\"\(teil)\" was not found") {
            for ende in [" …", "…", "..."] where meldung.contains("\"\(teil + ende)\"") {
                var neu = pfad
                neu[i] = teil + ende
                return neu
            }
        }
        return nil
    }

    /// Ein Stück eines langen Textes, mit Angabe, wie es weitergeht.
    public static func ausschnitt(_ text: String, ab: Int, hoechstens: Int = 6000) -> String {
        guard !text.isEmpty else { return "Das Feld ist leer." }
        let von = min(max(ab, 0), text.count)
        let stueck = text.dropFirst(von).prefix(hoechstens)
        let bis = von + stueck.count
        return "Zeichen \(von) bis \(bis) von \(text.count)\(bis < text.count ? ", weiter mit ab=\(bis)" : ""):\n\(stueck)"
    }
}
