import Foundation

/// Ein Element des Fensters, wie der Treiber es liefert.
public struct Element: Sendable, Equatable {
    public let nummer: Int
    public let rolle: String
    public let text: String
    public let rahmen: CGRect?
    public let eltern: Int?
    /// Lässt sich ohne Maus drücken.
    public let drueckbar: Bool

    public init(nummer: Int, rolle: String, text: String, rahmen: CGRect?, eltern: Int?, drueckbar: Bool) {
        self.nummer = nummer
        self.rolle = rolle
        self.text = text
        self.rahmen = rahmen
        self.eltern = eltern
        self.drueckbar = drueckbar
    }
}

/// Trennt, was im Bild ist, von dem, was erst nach dem Scrollen kommt.
public struct Blickfeld: Sendable {
    public enum Lage: Sendable, Equatable { case sichtbar, oben, unten, seitlich, verborgen }

    public let fenster: CGRect
    public let elemente: [Int: Element]

    public init(fenster: CGRect, elemente: [Element]) {
        self.fenster = fenster
        self.elemente = Dictionary(elemente.map { ($0.nummer, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func vorfahren(_ n: Int) -> [Element] {
        var kette: [Element] = []
        var e = elemente[n]?.eltern
        while let i = e, let v = elemente[i], kette.count < 60 {
            kette.append(v)
            e = v.eltern
        }
        return kette
    }

    public func imWeb(_ n: Int) -> Bool { vorfahren(n).contains { $0.rolle == "AXWebArea" } }

    /// Der Ausschnitt, in dem ein Element zu sehen sein kann.
    public func ausschnitt(_ n: Int) -> CGRect {
        vorfahren(n).filter { $0.rolle == "AXScrollArea" }.compactMap(\.rahmen).reduce(fenster) { a, r in
            let s = a.intersection(r)
            return s.isNull || s.isEmpty ? a : s
        }
    }

    public func lage(_ n: Int) -> Lage {
        guard let e = elemente[n] else { return .verborgen }
        if e.rolle.hasPrefix("AXMenuBar") { return .sichtbar }
        guard let r = e.rahmen else { return .sichtbar }
        // Web-Oberflächen wie Teams drücken Weggescrolltes zu einem Strich am
        // Rand der Liste zusammen. Der Rand verrät die Richtung.
        if r.height <= 3 {
            guard r.width > 1, let liste = vorfahren(n).first(where: { ($0.rahmen?.height ?? 0) > 3 })?.rahmen else { return .verborgen }
            if r.minY <= liste.minY + 2 { return .oben }
            return r.maxY >= liste.maxY - 2 ? .unten : .verborgen
        }
        guard r.width > 1 else { return .verborgen }
        let a = ausschnitt(n)
        // Ein Streifen am Rand ist noch nicht „zu sehen“.
        let rand = min(6, r.height / 2)
        if r.maxY <= a.minY + rand { return .oben }
        if r.minY >= a.maxY - rand { return .unten }
        return r.maxX <= a.minX || r.minX >= a.maxX ? .seitlich : .sichtbar
    }

    /// Die Liste fürs Modell: alles Sichtbare, dazu eine Vorschau auf den Rest.
    public func liste(_ baum: String, alles: Bool = false, hoechstens: Int = 450) -> (text: String, gekuerzt: Bool) {
        var zeilen: [String] = []
        var zuletzt = true
        for z in baum.split(separator: "\n", omittingEmptySubsequences: true) {
            if z.contains("AXListMarker") { continue }
            if let n = Self.nummer(z) {
                let l = lage(n)
                zuletzt = l == .sichtbar || alles
                if zuletzt { zeilen.append(z + (l == .sichtbar ? "" : " (nicht im Bild: \(Self.wort(l)))")) }
            } else if zuletzt {
                zeilen.append(String(z))
            }
        }
        let gekuerzt = zeilen.count > hoechstens
        var text = zeilen.prefix(hoechstens).joined(separator: "\n")
        if !alles { text += vorschau(.oben, 8) + vorschau(.unten, 25) }
        return (text, gekuerzt)
    }

    private static func wort(_ l: Lage) -> String {
        switch l {
        case .oben: "weiter oben"
        case .unten: "weiter unten"
        case .seitlich: "seitlich"
        default: "verborgen"
        }
    }

    private func vorschau(_ l: Lage, _ hoechstens: Int) -> String {
        let alle = elemente.values.filter { !$0.text.isEmpty && lage($0.nummer) == l }
        guard !alle.isEmpty else { return "" }
        let naechste = alle.sorted { a, b in
            let x = a.rahmen?.minY ?? 0, y = b.rahmen?.minY ?? 0
            return x == y ? a.nummer < b.nummer : (l == .oben ? x > y : x < y)
        }.prefix(hoechstens)
        return "\n\(l == .oben ? "Weiter oben" : "Weiter unten"), nicht im Bild (\(alle.count)): "
            + naechste.map { "[\($0.nummer)] \(gekuerzt($0.text, 50))" }.joined(separator: "; ")
    }

    /// Der ganze Text unter einem Element oder im Fenster, auch außerhalb des Bildes, in Lesereihenfolge.
    public func lesetext(_ n: Int? = nil) -> String {
        var zeilen: [String] = []
        for e in elemente.values.sorted(by: { $0.nummer < $1.nummer }) where !e.text.isEmpty && !e.rolle.hasPrefix("AXMenu") {
            if let n, e.nummer != n, !vorfahren(e.nummer).contains(where: { $0.nummer == n }) { continue }
            // Absätze stehen oft doppelt da: als Gruppe und als Text darin.
            if let l = zeilen.last, l == e.text || l.hasSuffix(e.text) { continue }
            zeilen.append(e.text)
        }
        return zeilen.joined(separator: "\n")
    }

    static func nummer(_ zeile: some StringProtocol) -> Int? {
        let t = zeile.drop { $0 == " " }
        guard t.hasPrefix("- [") else { return nil }
        return Int(t.dropFirst(3).prefix { $0.isNumber })
    }

    /// Sichtbares mit Ort: bleibt das gleich, hat sich nichts bewegt.
    public var abdruck: Set<String> {
        Set(elemente.values.filter { !$0.text.isEmpty && lage($0.nummer) == .sichtbar }.map {
            "\($0.rolle)|\($0.text)|\(Int($0.rahmen?.minX ?? 0))|\(Int($0.rahmen?.minY ?? 0))"
        })
    }

    /// Wie weit ein Element von der Mitte seines Ausschnitts weg ist; nach unten positiv.
    public func abstand(_ n: Int) -> Double? {
        guard let r = elemente[n]?.rahmen else { return nil }
        return r.midY - ausschnitt(n).midY
    }

    /// Das knappste Element in dieser Lage, in dem der Text als Wortfolge steht.
    /// Kurze Namen dürfen gedreht sein („Muster, Erika“), aber nur, wenn es
    /// nirgends eine wörtliche Stelle gibt. Mit Zahlen nie: „Artikel 30“ ist
    /// nicht „Artikel 184, 30 Euro“.
    public func finde(_ text: String, _ wo: Lage = .sichtbar) -> Element? {
        let gesucht = woerter(text)
        guard !gesucht.isEmpty else { return nil }
        let alle = elemente.values.filter { $0.rolle != "AXWindow" && $0.rolle != "AXWebArea" && !$0.rolle.hasPrefix("AXMenu") && !$0.text.isEmpty }
        func knappstes(_ e: [Element]) -> Element? {
            e.filter { lage($0.nummer) == wo }.min { ($0.text.count, $0.nummer) < ($1.text.count, $1.nummer) }
        }
        let woertlich = alle.filter { Self.enthaelt(woerter($0.text), gesucht) && lage($0.nummer) != .verborgen }
        if !woertlich.isEmpty { return knappstes(woertlich) }
        guard gesucht.count <= 3, !text.contains(where: \.isNumber) else { return nil }
        return knappstes(alle.filter { Set(woerter($0.text)).isSuperset(of: gesucht) })
    }

    static func enthaelt(_ w: [String], _ folge: [String]) -> Bool {
        guard !folge.isEmpty, w.count >= folge.count else { return false }
        return (0...(w.count - folge.count)).contains { w[$0..<($0 + folge.count)].elementsEqual(folge) }
    }
}
