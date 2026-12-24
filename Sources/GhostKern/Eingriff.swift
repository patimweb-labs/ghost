import Foundation

/// Der Nutzer greift selbst zu Maus oder Tastatur. Dann hält Ghost still, statt
/// ihm den Zeiger wegzuziehen oder in sein Wort zu tippen.
public struct Eingriff: Sendable, Equatable {
    public enum Art: Sendable, Equatable { case bewegung, klick, taste }

    /// So lange nach der letzten Regung gilt der Platz noch als besetzt.
    static let nachBewegung: TimeInterval = 0.7
    static let nachKlick: TimeInterval = 1.5
    static let nachTaste: TimeInterval = 1.5

    private var bewegung = Date.distantPast
    private var klick = Date.distantPast
    private var taste = Date.distantPast

    public init() {}

    public mutating func merken(_ a: Art, jetzt: Date = Date()) {
        switch a {
        case .bewegung: bewegung = jetzt
        case .klick: klick = jetzt
        case .taste: taste = jetzt
        }
    }

    /// Wie lange diese Aktion noch warten muss. Wer nur die Maus bewegt, stört kein Tippen.
    public func wartezeit(_ a: Aktion, jetzt: Date = Date()) -> TimeInterval {
        guard a.bewegt else { return 0 }
        var bis = max(klick + Self.nachKlick, taste + Self.nachTaste)
        switch a {
        case .klicken, .ziehen, .malen, .scrollen: bis = max(bis, bewegung + Self.nachBewegung)
        default: break
        }
        return max(0, bis.timeIntervalSince(jetzt))
    }

    /// Hat der Nutzer seitdem geklickt oder getippt? Dann stimmt der Plan nicht mehr.
    public func veraendert(seit t: Date) -> Bool { max(klick, taste) > t }
}
