import Foundation

/// Was der Agent unterwegs meldet. Nur Zeiten und Werkzeugnamen, nie Inhalte.
public enum Messpunkt: Sendable, Equatable {
    /// Das Modell hat geantwortet, nach so vielen Sekunden.
    case gedacht(TimeInterval)
    /// Das Fenster ist gelesen, nach so vielen Sekunden.
    case gesehen(TimeInterval)
    /// Gleich bewegt sich etwas.
    case handelt(String)
    case ergebnis(String, gut: Bool)
    /// Geplante Aufrufe, die eine Korrektur oder ein Fehler davor verhindert hat.
    case verworfen(Int)
    /// Gehandelt, aber das Fenster sieht danach genauso aus.
    case ohneWirkung
}

/// Wie schnell und wie treffsicher ein Auftrag lief.
public struct Messung: Sendable, Equatable, Codable {
    public enum Ausgang: String, Sendable, Codable { case laeuft, fertig, gescheitert, abgebrochen }

    /// Ende des Sprechens. `nil`, wenn der Auftrag nicht gesprochen wurde.
    public let gesprochen: Date?
    public let beauftragt: Date
    public private(set) var ersteAktion: Date?
    public private(set) var ende: Date?
    public private(set) var ausgang = Ausgang.laeuft
    public private(set) var runden = 0
    public private(set) var denkzeit: TimeInterval = 0
    public private(set) var schauzeit: TimeInterval = 0
    public private(set) var gelungen = 0
    public private(set) var fehlgeschlagen: [String: Int] = [:]
    public private(set) var verworfen = 0
    public private(set) var ohneWirkung = 0

    public init(gesprochen: Date? = nil, beauftragt: Date = Date()) {
        self.gesprochen = gesprochen
        self.beauftragt = beauftragt
    }

    public mutating func merken(_ p: Messpunkt, jetzt: Date = Date()) {
        guard ausgang == .laeuft else { return }
        switch p {
        case .gedacht(let t):
            runden += 1
            denkzeit += t
        case .gesehen(let t): schauzeit += t
        case .handelt: if ersteAktion == nil { ersteAktion = jetzt }
        case .ergebnis(_, true): gelungen += 1
        case .ergebnis(let werkzeug, false): fehlgeschlagen[werkzeug, default: 0] += 1
        case .verworfen(let n): verworfen += n
        case .ohneWirkung: ohneWirkung += 1
        }
    }

    public mutating func beenden(_ a: Ausgang, jetzt: Date = Date()) {
        guard ausgang == .laeuft else { return }
        ausgang = a
        ende = jetzt
    }

    /// Vom letzten Wort bis zur ersten Bewegung: das, was man als Warten spürt.
    public var bisErsteAktion: TimeInterval? { ersteAktion.map { $0.timeIntervalSince(gesprochen ?? beauftragt) } }
    public var dauer: TimeInterval? { ende.map { $0.timeIntervalSince(gesprochen ?? beauftragt) } }
    public var fehler: Int { fehlgeschlagen.values.reduce(0, +) }

    /// Für Menü und Kommandozeile.
    public var zeile: String {
        func s(_ t: TimeInterval) -> String { String(format: "%.1f s", locale: Locale(identifier: "de_DE"), t) }
        var t: [String] = []
        if let b = bisErsteAktion { t.append("erste Aktion nach \(s(b))") }
        if let d = dauer { t.append("gesamt \(s(d)), davon Modell \(s(denkzeit)) und Hinsehen \(s(schauzeit))") }
        t.append("\(gelungen) von \(gelungen + fehler) Schritten ausgeführt")
        if ohneWirkung > 0 { t.append("\(ohneWirkung)-mal ohne sichtbare Wirkung") }
        if verworfen > 0 { t.append("\(verworfen) verworfen") }
        return t.joined(separator: " · ")
    }
}
