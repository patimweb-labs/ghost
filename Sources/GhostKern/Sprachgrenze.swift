import Foundation

/// Findet in einem Strom aus 16-kHz-Audio die Stellen, an denen gesprochen
/// wird. Nur diese gehen an die Erkennung — im Leerlauf rechnet Ghost fast nichts.
public struct Sprachgrenze: Sendable {
    public enum Ereignis: Sendable, Equatable {
        case beginn
        /// Zwischenstand, während noch gesprochen wird.
        case zwischen([Float])
        /// Kurz still. Vielleicht war das schon alles.
        case pause([Float])
        case ende([Float])
        /// War nur ein Geräusch.
        case verworfen
    }

    public static let rate = 16_000
    static let rahmen = 480  // 30 ms

    /// So lange Stille beendet eine Äußerung.
    public var stilleEnde: Double = 0.75
    static let pausenlaenge = 0.3
    private static let pausenrahmen = Int((pausenlaenge * Double(rate) / Double(rahmen)).rounded())
    public private(set) var pegel: Float = 0
    public private(set) var spricht = false

    private var grund: Float = 0.002
    private var rest: [Float] = []
    private var vorlauf: [Float] = []
    private var laut: [Float] = []
    private var lautFolge = 0
    private var lautGesamt = 0
    private var stilleRahmen = 0
    private var seitZwischen = 0

    public init() {}

    /// Wirft Angefangenes weg (z. B. weil Ghost selbst gesprochen hat).
    public mutating func leeren() {
        rest = []
        vorlauf = []
        laut = []
        lautFolge = 0
        lautGesamt = 0
        stilleRahmen = 0
        seitZwischen = 0
        spricht = false
    }

    public mutating func hoere(_ proben: [Float]) -> [Ereignis] {
        rest += proben
        var ereignisse: [Ereignis] = []
        var i = 0
        while i + Self.rahmen <= rest.count {
            if let e = rahmenPruefen(Array(rest[i..<(i + Self.rahmen)])) { ereignisse.append(e) }
            i += Self.rahmen
        }
        rest.removeFirst(i)
        return ereignisse
    }

    private mutating func rahmenPruefen(_ r: [Float]) -> Ereignis? {
        let rms = (r.reduce(0) { $0 + $1 * $1 } / Float(r.count)).squareRoot()
        pegel = rms
        let istLaut = rms > max(grund * (spricht ? 2.0 : 3.0), spricht ? 0.004 : 0.006)
        // Grundrauschen: schnell nach unten, langsam nach oben. So endet auch
        // neben laufender Musik irgendwann jede Äußerung.
        grund += (rms - grund) * (rms < grund ? 0.2 : (istLaut ? 0.004 : 0.03))
        grund = min(max(grund, 0.0005), 0.05)

        guard spricht else {
            vorlauf += r
            let hoechstens = Self.rate / 2
            if vorlauf.count > hoechstens { vorlauf.removeFirst(vorlauf.count - hoechstens) }
            lautFolge = istLaut ? lautFolge + 1 : 0
            guard lautFolge >= 3 else { return nil }
            spricht = true
            laut = vorlauf
            vorlauf = []
            lautGesamt = lautFolge
            lautFolge = 0
            stilleRahmen = 0
            seitZwischen = 0
            return .beginn
        }

        laut += r
        seitZwischen += 1
        if istLaut {
            lautGesamt += 1
            stilleRahmen = 0
        } else {
            stilleRahmen += 1
        }
        let stille = Double(stilleRahmen * Self.rahmen) / Double(Self.rate)
        let dauer = Double(laut.count) / Double(Self.rate)
        if stille >= stilleEnde || dauer > 45 {
            let fertig = laut
            let genug = lautGesamt >= 5
            leerenNachEnde()
            return genug ? .ende(fertig) : .verworfen
        }
        if stilleRahmen == Self.pausenrahmen, lautGesamt >= 5, stilleEnde > Self.pausenlaenge {
            seitZwischen = 0
            return .pause(laut)
        }
        if seitZwischen >= 12, istLaut || stilleRahmen == 4 {
            seitZwischen = 0
            return .zwischen(laut)
        }
        return nil
    }

    private mutating func leerenNachEnde() {
        spricht = false
        laut = []
        vorlauf = []
        lautFolge = 0
        lautGesamt = 0
        stilleRahmen = 0
    }
}
