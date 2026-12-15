import Foundation

/// Was ohne Modell geht, geht sofort: eindeutige, kurze Sätze.
public enum Kurzbefehl: Sendable, Equatable {
    case oeffnen(String)
    case klicken(String)
    case scrollen(runter: Bool, weit: Bool)
    case taste(String)
    case lautstaerke(Int)
    case stumm(Bool)
    case diktat
    case schlafen

    private static let feste: [String: Kurzbefehl] = {
        var t: [String: Kurzbefehl] = [:]
        func alle(_ saetze: [String], _ b: Kurzbefehl) { saetze.forEach { t[$0] = b } }
        alle(["scroll runter", "scrolle runter", "scroll nach unten", "scrolle nach unten", "runter scrollen", "weiter runter", "nach unten scrollen"], .scrollen(runter: true, weit: false))
        alle(["scroll hoch", "scrolle hoch", "scroll nach oben", "scrolle nach oben", "hoch scrollen", "weiter hoch", "nach oben scrollen"], .scrollen(runter: false, weit: false))
        alle(["ganz nach unten", "scroll ganz nach unten", "scrolle ganz nach unten"], .scrollen(runter: true, weit: true))
        alle(["ganz nach oben", "scroll ganz nach oben", "scrolle ganz nach oben"], .scrollen(runter: false, weit: true))
        alle(["kopieren", "kopier das", "kopiere das"], .taste("cmd+c"))
        alle(["einfügen", "füg das ein", "füge das ein"], .taste("cmd+v"))
        alle(["alles auswählen", "alles markieren", "markiere alles"], .taste("cmd+a"))
        alle(["rückgängig", "mach das rückgängig"], .taste("cmd+z"))
        alle(["wiederholen", "wiederherstellen"], .taste("cmd+shift+z"))
        alle(["speichern", "speicher das", "speichere das"], .taste("cmd+s"))
        alle(["neuer tab", "neuen tab öffnen", "öffne einen neuen tab", "mach einen neuen tab auf"], .taste("cmd+t"))
        alle(["tab schliessen", "schliess den tab", "schliesse den tab", "mach den tab zu"], .taste("cmd+w"))
        alle(["nächster tab"], .taste("ctrl+tab"))
        alle(["vorheriger tab"], .taste("ctrl+shift+tab"))
        alle(["zurück", "geh zurück", "gehe zurück"], .taste("cmd+left"))
        alle(["enter", "eingabe", "eingabetaste", "bestätigen", "drück enter", "drücke enter"], .taste("return"))
        alle(["escape", "drück escape", "drücke escape"], .taste("escape"))
        alle(["lauter", "mach lauter", "mach es lauter"], .lautstaerke(12))
        alle(["leiser", "mach leiser", "mach es leiser"], .lautstaerke(-12))
        alle(["viel lauter"], .lautstaerke(30))
        alle(["viel leiser"], .lautstaerke(-30))
        alle(["stumm", "ton aus", "stumm schalten"], .stumm(true))
        alle(["ton an", "stumm aus", "ton wieder an"], .stumm(false))
        alle(["diktat", "diktieren", "diktat an", "diktat starten", "starte diktat", "starte das diktat", "diktiermodus"], .diktat)
        alle(["schlaf", "geh schlafen", "gehe schlafen", "pause", "hör nicht mehr zu", "nicht mehr zuhören"], .schlafen)
        return t
    }()

    public static func lesen(_ satz: String) -> Kurzbefehl? {
        var w = woerter(satz)
        while let l = w.last, ["bitte", "mal", "danke"].contains(l) { w.removeLast() }
        if w.first == "bitte" { w.removeFirst() }
        guard !w.isEmpty else { return nil }
        if let fest = feste[w.joined(separator: " ")] { return fest }

        // Alles Längere ist ein Auftrag fürs Modell („öffne Safari und …“).
        let bindung: Set<String> = [
            "und", "dann", "danach", "auf", "in", "im", "mit", "von", "vom", "die", "das", "den", "der", "dem", "ein",
            "eine", "einen", "mein", "meine", "meinen", "neue", "neues", "neuen", "datei", "ordner", "seite", "webseite", "website",
        ]
        if ["öffne", "starte"].contains(w[0]), (2...4).contains(w.count), bindung.isDisjoint(with: w.dropFirst()) {
            return .oeffnen(w.dropFirst().joined(separator: " "))
        }
        if w.count > 2, ["klick", "klicke", "drück", "drücke"].contains(w[0]), w[1] == "auf" {
            let ziel = w.dropFirst(2).drop { ["den", "die", "das"].contains($0) }
            if (1...4).contains(ziel.count), bindung.isDisjoint(with: ziel) {
                return .klicken(ziel.joined(separator: " "))
            }
        }
        return nil
    }
}

/// Kurze Antworten und Zurufe. Nur wenn der ganze Satz so lautet — ein „ja“ in
/// einem Gespräch nebenan darf nichts auslösen.
public enum Zuruf: Sendable, Equatable {
    case stopp, ja, nein, diktatEnde

    private static let stoppSaetze: Set<String> = [
        "stopp", "stop", "halt", "halt stopp", "stopp stopp", "stopp stopp stopp", "abbrechen", "abbruch", "brich ab", "hör auf",
        "aufhören", "sei still", "ruhe",
    ]
    private static let jaSaetze: Set<String> = [
        "ja", "ja bitte", "ja mach", "ja mach das", "ja mach es", "mach das", "mach es", "ja gerne", "ja genau", "genau", "okay", "ok",
        "ja okay", "in ordnung", "bestätigt", "bestätigen", "ja wirklich", "ja sicher", "ja löschen", "ja senden", "ja kaufen",
    ]
    private static let neinSaetze: Set<String> = [
        "nein", "nein danke", "ne", "nee", "nö", "nicht", "lieber nicht", "nein nicht", "nein lass das", "lass das", "nein lass es", "lass es",
        "nein stopp",
    ]
    private static let diktatEndeSaetze: Set<String> = [
        "diktat ende", "diktat beenden", "diktat stopp", "diktat stop", "diktat aus", "ende diktat", "ende des diktats", "beende das diktat",
        "beende diktat", "stopp diktat",
    ]

    public static func lesen(_ satz: String) -> Zuruf? {
        let s = woerter(satz).joined(separator: " ")
        if stoppSaetze.contains(s) { return .stopp }
        if jaSaetze.contains(s) { return .ja }
        if neinSaetze.contains(s) { return .nein }
        if diktatEndeSaetze.contains(s) { return .diktatEnde }
        // „Diktalen Ende“: das Wort verhört die Erkennung gern, den Schluss nicht.
        let w = woerter(satz)
        if w.count == 2, w[0].hasPrefix("dikt"), ["ende", "beenden", "stopp", "stop", "aus"].contains(w[1]) { return .diktatEnde }
        return nil
    }

    /// Verhörtes „Stopp“ („Staub.“). Nur solange Ghost arbeitet: einmal zu viel
    /// anhalten schadet nicht, einmal zu wenig schon.
    public static func klingtNachStopp(_ satz: String) -> Bool {
        if lesen(satz) == .stopp { return true }
        let nah: Set<String> = ["staub", "stock", "stoff", "stopf", "stob", "stub", "stoppt", "stoppe", "stoppen", "stups", "top", "topp", "stepp", "stapp"]
        let w = woerter(satz)
        return (1...3).contains(w.count) && w.allSatisfy { nah.contains($0) || ["stopp", "stop", "halt"].contains($0) }
    }
}
