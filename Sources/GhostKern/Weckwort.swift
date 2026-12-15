import Foundation

/// Text so, wie ihn Vergleiche brauchen: klein, ohne Satzzeichen, ß als ss.
public func woerter(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\u{00AD}", with: "").lowercased()
        .replacingOccurrences(of: "ß", with: "ss")
        .split { !$0.isLetter && !$0.isNumber }
        .map(String.init)
}

/// Erkennt „Hey Ghost“ am Satzanfang und gibt zurück, was danach kommt.
///
/// Die Spracherkennung schreibt ein englisches Wort im deutschen Satz jedes Mal
/// anders („Hi Gost“, „High Ghost“, „Hallo Gust“). Deshalb wird der Name nach
/// einer Anrede großzügig verglichen, ohne Anrede nur genau. Was bei der
/// Einrichtung gehört wurde, zählt wörtlich.
public struct Weckwort: Sendable, Equatable {
    public var name: String
    /// Schreibweisen aus der Einrichtung, z. B. „high cost“.
    public var gelernt: [String]

    static let anreden: Set<String> = ["hey", "hei", "hi", "high", "hay", "he", "ey", "hallo", "ok", "okay"]

    public init(name: String = "Ghost", gelernt: [String] = []) {
        self.name = name
        self.gelernt = gelernt
    }

    /// `nil`: nicht gemeint. `""`: nur gerufen. Sonst der Auftrag im Wortlaut.
    public func rest(von text: String) -> String? {
        let teile = Self.teile(text)
        let klein = teile.map(\.wort)
        guard !klein.isEmpty else { return nil }

        for muster in gelernt.map(woerter) where !muster.isEmpty {
            if klein.starts(with: muster) { return Self.ab(muster.count, teile, text) }
        }
        let ziel = woerter(name)
        guard !ziel.isEmpty else { return nil }
        // „Ghost, …“ ohne Anrede: nur genau.
        if klein.starts(with: ziel) { return Self.ab(ziel.count, teile, text) }
        // Mit Anrede: ähnlich genügt.
        if Self.anreden.contains(klein[0]), klein.count > ziel.count {
            let locker = Self.lockere.contains(klein[0])
            if zip(klein[1...ziel.count], ziel).allSatisfy({ Self.aehnlich($0, $1, locker: locker) }) {
                return Self.ab(1 + ziel.count, teile, text)
            }
        }
        // Zusammengezogen: „Helgust, öffne …“
        if ziel.count == 1 {
            for vorn in ["hell", "hel", "hey", "hei", "hi", "i"] where klein[0].hasPrefix(vorn) {
                let rest = String(klein[0].dropFirst(vorn.count))
                if rest.count >= 4, Self.aehnlich(rest, ziel[0], locker: true) { return Self.ab(1, teile, text) }
            }
        }
        return nil
    }

    /// Nach „Hey“ kommt im Deutschen kaum etwas anderes, nach „Hallo“ schon.
    private static let lockere: Set<String> = ["hey", "hei", "hi", "high", "hay", "ey"]
    /// Wie die deutsche Erkennung den Namen schreibt (gemessen mit sieben Stimmen).
    private static let schreibweisen = ["ghost": ["ghost", "gost", "gust"]]
    /// Echte Wörter, die dem Namen nahekommen.
    private static let verboten: Set<String> = ["gast", "gut", "gute", "guten", "guter", "gott", "gross", "just", "ist", "du", "dort"]

    static func aehnlich(_ gehoert: String, _ ziel: String, locker: Bool) -> Bool {
        if gehoert == ziel { return true }
        // „Hi Gott“ ist ein verhörtes „Hey Ghost“, „Hallo Gott“ eher nicht.
        guard !verboten.contains(gehoert) || (locker && gehoert == "gott") else { return false }
        guard locker || gehoert.first == ziel.first else { return false }
        return (schreibweisen[ziel] ?? [ziel]).contains { abstand(gehoert, $0) <= 1 }
    }

    static func abstand(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var zeile = Array(0...b.count)
        for i in a.indices {
            var links = zeile[0]
            zeile[0] = i + 1
            for j in b.indices {
                let neu = min(zeile[j + 1] + 1, zeile[j] + 1, links + (a[i] == b[j] ? 0 : 1))
                links = zeile[j + 1]
                zeile[j + 1] = neu
            }
        }
        return zeile[b.count]
    }

    private static func teile(_ text: String) -> [(wort: String, ende: String.Index)] {
        var liste: [(wort: String, ende: String.Index)] = []
        var start: String.Index?
        for i in text.indices {
            if text[i].isLetter || text[i].isNumber {
                if start == nil { start = i }
            } else if let s = start {
                liste.append((woerter(String(text[s..<i])).joined(), i))
                start = nil
            }
        }
        if let s = start { liste.append((woerter(String(text[s...])).joined(), text.endIndex)) }
        return liste
    }

    private static func ab(_ anzahl: Int, _ teile: [(wort: String, ende: String.Index)], _ text: String) -> String {
        guard anzahl > 0, anzahl <= teile.count else { return text }
        let rest = text[teile[anzahl - 1].ende...]
        return String(rest.drop { !$0.isLetter && !$0.isNumber })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
