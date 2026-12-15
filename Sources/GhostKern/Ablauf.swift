import Foundation

/// Was Ghost gerade tut. Die Ansicht zeichnet genau das.
public enum Zustand: Sendable, Equatable {
    /// Hört nicht zu (Mikrofon aus oder „geh schlafen“).
    case schlaeft
    /// Wartet auf das Weckwort.
    case bereit
    /// Das Weckwort ist gefallen (oder die Sprechtaste gedrückt): Auftrag kommt.
    case hoert(bis: Date)
    case arbeitet(auftrag: String)
    case fragt(frage: String, art: Frageart, auftrag: String, bis: Date)
    case diktiert
}

public enum Frageart: Sendable, Equatable {
    /// Ja oder nein. Schweigen heißt nein.
    case erlaubnis
    /// Eine offene Rückfrage des Modells.
    case offen
}

public enum Ereignis: Sendable, Equatable {
    /// Fertig erkannte Äußerung. `beginn`: wann sie angefangen hat.
    case gehoert(String, beginn: Date)
    /// Zwischenstand. Darf anzeigen und anhalten, sonst nichts.
    case zwischen(String)
    case sprechtaste
    /// Geschriebener Auftrag aus dem Menü.
    case geschrieben(String)
    /// Ein Kurzbefehl war nicht eindeutig: das Modell soll ran.
    case ansModell(String)
    case stopp
    case antwort(Bool)
    case fertig(String)
    case gescheitert(String)
    case frage(String, Frageart)
    case uhr(sprichtNutzer: Bool)
    case wecken
    case schlafen
}

public enum Wirkung: Sendable, Equatable {
    case beauftragen(String)
    /// Korrektur für den laufenden Auftrag.
    case nachreichen(String)
    case anhalten
    case erlaubnis(Bool)
    case auskunft(String)
    case kurzbefehl(Kurzbefehl)
    case diktieren(String)
    case sagen(String)
    case schweigen
    case ton(Ton)
}

public enum Ton: Sendable, Equatable { case gehoert, fertig, fehler }

/// Der Gesprächsablauf als reine Funktion: Zustand + Ereignis → Zustand + Wirkungen.
public struct Ablauf: Sendable {
    public var weckwort: Weckwort
    /// So lange darf man nach dem Weckwort oder einer Antwort weiterreden.
    public var geduld: TimeInterval = 7
    /// Wer gleich nach dem Auftrag weiterspricht, meint noch Ghost.
    public var nachsatz: TimeInterval = 2
    public private(set) var zustand: Zustand = .schlaeft
    private var nachsatzBis = Date.distantPast

    private static let aufwachen: Set<String> = ["wach auf", "wache auf", "aufwachen", "hör zu", "hör wieder zu"]

    public init(weckwort: Weckwort) { self.weckwort = weckwort }

    public mutating func schritt(_ e: Ereignis, jetzt: Date = Date()) -> [Wirkung] {
        switch e {
        case .wecken:
            guard zustand == .schlaeft else { return [] }
            zustand = .bereit
            return []
        case .schlafen:
            let lief = laeuft
            zustand = .schlaeft
            return lief ? [.anhalten, .schweigen] : [.schweigen]
        case .sprechtaste:
            return zuhoeren(jetzt)
        case .geschrieben(let t):
            return laeuft ? nachreichen(t) : auftrag(t, jetzt)
        case .ansModell(let t):
            guard !laeuft, zustand != .schlaeft else { return [] }
            return beauftragen(t, jetzt)
        case .stopp:
            return stoppen()
        case .antwort(let ja):
            return antworten(ja)
        case .zwischen(let t):
            return zwischen(t, jetzt)
        case .gehoert(let t, let beginn):
            return gehoert(t, beginn: beginn, jetzt)
        case .fertig(let antwort):
            guard laeuft else { return [] }
            zustand = .hoert(bis: jetzt + geduld + sprechdauer(antwort))
            return [.ton(.fertig)] + (antwort.isEmpty ? [] : [.sagen(antwort)])
        case .gescheitert(let grund):
            guard laeuft else { return [] }
            zustand = .bereit
            return [.ton(.fehler), .sagen(grund)]
        case .frage(let f, let art):
            guard case .arbeitet(let a) = zustand else { return [] }
            zustand = .fragt(frage: f, art: art, auftrag: a, bis: jetzt + 20 + sprechdauer(f))
            return [.sagen(f)]
        case .uhr(let spricht):
            return uhr(spricht, jetzt)
        }
    }

    /// Wäre das jetzt ein Auftrag fürs Modell? Dann lohnt es, schon vorzuarbeiten.
    /// Nur was an Ghost gerichtet ist, darf das Gerät verlassen.
    public func vorab(_ t: String) -> String? {
        let satz: String
        switch zustand {
        case .bereit:
            guard let r = weckwort.rest(von: t) else { return nil }
            satz = r
        case .hoert: satz = weckwort.rest(von: t) ?? t
        default: return nil
        }
        guard woerter(satz).count >= 2, Zuruf.lesen(satz) == nil, Kurzbefehl.lesen(satz) == nil else { return nil }
        return satz
    }

    public var laeuft: Bool {
        switch zustand {
        case .arbeitet, .fragt: true
        default: false
        }
    }

    private func sprechdauer(_ text: String) -> TimeInterval { Double(text.count) / 14 }

    private mutating func zuhoeren(_ jetzt: Date) -> [Wirkung] {
        // Beim Arbeiten heißt „Hey Ghost“ allein: gleich kommt eine Korrektur.
        if laeuft {
            nachsatzBis = jetzt + geduld
        } else {
            zustand = .hoert(bis: jetzt + geduld)
        }
        return [.schweigen, .ton(.gehoert)]
    }

    private mutating func stoppen() -> [Wirkung] {
        switch zustand {
        case .arbeitet, .fragt:
            zustand = .bereit
            return [.anhalten, .schweigen, .ton(.fertig)]
        case .hoert, .diktiert:
            zustand = .bereit
            return [.schweigen]
        case .bereit, .schlaeft:
            return [.schweigen]
        }
    }

    private mutating func antworten(_ ja: Bool) -> [Wirkung] {
        guard case .fragt(_, .erlaubnis, let a, _) = zustand else { return [] }
        zustand = .arbeitet(auftrag: a)
        return [.schweigen, .erlaubnis(ja)]
    }

    private mutating func nachreichen(_ t: String) -> [Wirkung] {
        switch zustand {
        case .fragt(_, .offen, let a, _):
            zustand = .arbeitet(auftrag: a)
            return [.schweigen, .auskunft(t)]
        case .fragt(_, .erlaubnis, let a, _):
            // Wer statt ja oder nein etwas anderes will, hat nicht zugestimmt.
            zustand = .arbeitet(auftrag: a)
            return [.schweigen, .nachreichen(t), .erlaubnis(false)]
        default:
            return [.schweigen, .nachreichen(t)]
        }
    }

    private mutating func auftrag(_ text: String, _ jetzt: Date) -> [Wirkung] {
        if let k = Kurzbefehl.lesen(text) {
            switch k {
            case .diktat:
                zustand = .diktiert
                return [.ton(.gehoert)]
            case .schlafen:
                zustand = .schlaeft
                return [.sagen("Gut. Sag „wach auf“, wenn du mich brauchst.")]
            default:
                zustand = .hoert(bis: jetzt + geduld)
                return [.kurzbefehl(k)]
            }
        }
        return beauftragen(text, jetzt)
    }

    private mutating func beauftragen(_ text: String, _ jetzt: Date) -> [Wirkung] {
        zustand = .arbeitet(auftrag: text)
        nachsatzBis = jetzt + nachsatz
        return [.schweigen, .beauftragen(text)]
    }

    private mutating func zwischen(_ t: String, _ jetzt: Date) -> [Wirkung] {
        // „Stopp“ wirkt sofort, nicht erst nach der Sprechpause.
        if meintStopp(weckwort.rest(von: t) ?? t) { return stoppen() }
        if zustand == .bereit, weckwort.rest(von: t) != nil {
            zustand = .hoert(bis: jetzt + geduld)
            return [.schweigen]
        }
        return []
    }

    private func meintStopp(_ satz: String) -> Bool {
        switch zustand {
        // Auf eine offene Frage kann „Stoff“ die Antwort sein.
        case .fragt(_, .offen, _, _): Zuruf.lesen(satz) == .stopp
        case .arbeitet, .fragt: Zuruf.klingtNachStopp(satz)
        default: false
        }
    }

    private mutating func gehoert(_ t: String, beginn: Date, _ jetzt: Date) -> [Wirkung] {
        guard !woerter(t).isEmpty else { return [] }
        let gerufen = weckwort.rest(von: t)
        let satz = gerufen ?? t
        let zuruf = Zuruf.lesen(satz)
        switch zustand {
        case .schlaeft:
            guard let gerufen else { return [] }
            if Self.aufwachen.contains(woerter(gerufen).joined(separator: " ")) { return zuhoeren(jetzt) }
            // Wer ruft, soll nicht ins Leere reden. Getan wird trotzdem nichts.
            return [.sagen("Ich schlafe. Sag „Hey \(weckwort.name), wach auf“.")]
        case .bereit:
            guard let gerufen else { return [] }
            if zuruf == .stopp { return [.schweigen] }
            return gerufen.isEmpty ? zuhoeren(jetzt) : auftrag(gerufen, jetzt)
        case .hoert:
            if satz.isEmpty { return zuhoeren(jetzt) }
            if zuruf == .stopp || zuruf == .nein { return stoppen() }
            return auftrag(satz, jetzt)
        case .arbeitet:
            if meintStopp(satz) { return stoppen() }
            if let gerufen { return gerufen.isEmpty ? zuhoeren(jetzt) : nachreichen(gerufen) }
            if beginn <= nachsatzBis {
                nachsatzBis = .distantPast
                return nachreichen(t)
            }
            return []
        case .fragt(_, let art, _, _):
            if meintStopp(satz) { return stoppen() }
            if art == .offen { return satz.isEmpty ? [] : nachreichen(satz) }
            switch zuruf {
            case .ja: return antworten(true)
            case .nein: return antworten(false)
            default: return gerufen.map { $0.isEmpty ? [] : nachreichen($0) } ?? []
            }
        case .diktiert:
            if zuruf == .diktatEnde || (gerufen != nil && zuruf == .stopp) {
                zustand = .bereit
                return [.ton(.fertig)]
            }
            return [.diktieren(t)]
        }
    }

    private mutating func uhr(_ spricht: Bool, _ jetzt: Date) -> [Wirkung] {
        switch zustand {
        case .hoert(let bis) where jetzt > bis && !spricht:
            zustand = .bereit
            return []
        case .fragt(_, let art, let a, let bis) where jetzt > bis && !spricht:
            zustand = .arbeitet(auftrag: a)
            return art == .erlaubnis ? [.erlaubnis(false)] : [.auskunft("")]
        default:
            return []
        }
    }
}

/// Während Ghost spricht, hört das Mikrofon ihn mit. Dann zählt nur, was am
/// Ende steht und Ghost nicht selbst gesagt hat.
public func unterbricht(_ gehoert: String, eigenes: String, weckwort: Weckwort) -> Bool {
    let g = woerter(gehoert)
    let selbst = Set(woerter(eigenes))
    guard let letztes = g.last else { return false }
    if ["stopp", "stop", "halt"].contains(letztes), !selbst.contains(letztes) { return true }
    return g.count >= 2 && weckwort.rest(von: g.suffix(2).joined(separator: " ")) == "" && !selbst.contains(letztes)
}
