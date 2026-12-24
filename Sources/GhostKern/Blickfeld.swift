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

    /// Rolle für Text, den nur die Texterkennung sieht.
    public static let bildtext = "Bildtext"

    /// Verrät das Programm fast nichts über sich? Dann hilft nur, das Bild zu lesen.
    public var blind: Bool {
        elemente.values.count { !$0.text.isEmpty && $0.rolle != "AXWindow" && !$0.rolle.hasPrefix("AXMenu") && lage($0.nummer) == .sichtbar } < 6
    }

    /// Dasselbe Fenster, ergänzt um Gelesenes. Was schon als Element da ist, kommt nicht doppelt.
    public func ergaenzt(_ funde: [(text: String, rahmen: CGRect)]) -> Blickfeld {
        var n = (elemente.keys.max() ?? -1) + 1
        var neu: [Element] = []
        for f in funde.sorted(by: { ($0.rahmen.minY, $0.rahmen.minX) < ($1.rahmen.minY, $1.rahmen.minX) }) {
            let mitte = CGPoint(x: f.rahmen.midX, y: f.rahmen.midY)
            let bekannt = elemente.values.contains { $0.rahmen?.contains(mitte) == true && woerter($0.text) == woerter(f.text) }
            guard !bekannt, !f.text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            neu.append(Element(nummer: n, rolle: Self.bildtext, text: f.text, rahmen: f.rahmen, eltern: nil, drueckbar: false))
            n += 1
        }
        return Blickfeld(fenster: fenster, elemente: Array(elemente.values) + neu)
    }

    /// Was an diesem Punkt gedrückt würde: das kleinste Element mit Namen, das sich drücken lässt oder im Bild gelesen wurde.
    public func an(_ p: CGPoint) -> Element? {
        elemente.values.filter { e in
            guard e.drueckbar || e.rolle == Self.bildtext, !e.text.isEmpty, let r = e.rahmen else { return false }
            // Ein Knopf ist größer als seine Schrift.
            return (e.rolle == Self.bildtext ? r.insetBy(dx: -12, dy: -8) : r).contains(p) && lage(e.nummer) == .sichtbar
        }.min { a, b in
            func groesse(_ e: Element) -> Double { (e.rahmen?.width ?? 0) * (e.rahmen?.height ?? 0) }
            return (groesse(a), a.nummer) < (groesse(b), b.nummer)
        }
    }

    /// Ein Strich, der hier beginnt, würde einen Knopf drücken statt zu malen.
    public func knopf(an p: CGPoint) -> Element? {
        guard let e = an(p), e.rolle != Self.bildtext, let r = e.rahmen else { return nil }
        // Die Zeichenfläche selbst meldet sich manchmal auch als drückbar.
        return r.width * r.height < fenster.width * fenster.height / 8 ? e : nil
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
        // Gelesenes steht nicht im Baum des Treibers.
        zeilen += elemente.values.filter { $0.rolle == Self.bildtext }.sorted { $0.nummer < $1.nummer }
            .map { "- [\($0.nummer)] \(Self.bildtext) \"\($0.text)\"" }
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

    /// Rollen, in die man schreiben kann.
    public static let textrollen: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    public enum Treffer: Sendable, Equatable { case keiner, genau(Element), mehrere(Int) }

    /// Das Element mit genau dieser Beschriftung. Es muss eindeutig sein: Beim
    /// Klicken ist raten schlimmer als nachfragen.
    public func treffer(_ name: String, fuerText: Bool = false) -> Treffer {
        let moeglich = elemente.values.filter { e in
            guard !e.text.isEmpty, e.rahmen != nil, e.rolle != "AXWindow", e.rolle != "AXWebArea", e.rolle != "AXMenu", !e.rolle.hasPrefix("AXMenuBar") else { return false }
            if fuerText, !Self.textrollen.contains(e.rolle) { return false }
            return [.sichtbar, .oben, .unten].contains(lage(e.nummer))
        }
        var gleich = moeglich.filter { Self.wortgleich($0.text, name) }
        if gleich.isEmpty { gleich = moeglich.filter { Self.sinngleich($0.text, name) } }
        // Knopf und Beschriftung darin sind dasselbe Ziel.
        let nummern = Set(gleich.map(\.nummer))
        let ziele = Dictionary(grouping: gleich) { e in vorfahren(e.nummer).last { nummern.contains($0.nummer) }?.nummer ?? e.nummer }
            .values.compactMap { g in g.min { ($0.drueckbar ? 0 : 1, $0.nummer) < ($1.drueckbar ? 0 : 1, $1.nummer) } }
        if ziele.count > 1, !fuerText {
            // Eine Überschrift „Drucken“ neben dem Knopf „Drucken“ ist nicht gemeint.
            let drueckbar = ziele.filter(\.drueckbar)
            if drueckbar.count == 1 { return .genau(drueckbar[0]) }
        }
        return ziele.count > 1 ? .mehrere(ziele.count) : ziele.first.map(Treffer.genau) ?? .keiner
    }

    private static func wortgleich(_ a: String, _ b: String) -> Bool {
        func glatt(_ t: String) -> String { t.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return glatt(a) == glatt(b)
    }

    /// „Senden (⌘⏎)“ ist „Senden“. Aber „+1“ ist nicht „1“ und „C++“ nicht „C“.
    private static func sinngleich(_ a: String, _ b: String) -> Bool {
        guard !(a + b).contains(where: \.isNumber) else { return false }
        let w = woerter(b)
        return w.reduce(0) { $0 + $1.count } >= 3 && woerter(a) == w
    }

    /// Sucht das Element, das in einem früheren Stand die Nummer `n` hatte. Nummern
    /// verschieben sich mit jedem Lesen. Im Zweifel lieber keines als das falsche.
    public func wiedergefunden(_ n: Int, aus alt: Blickfeld) -> Element? {
        guard let e = alt.elemente[n] else { return nil }
        if elemente == alt.elemente { return e }
        func gleiche(_ f: Blickfeld) -> [Element] { f.elemente.values.filter { $0.rolle == e.rolle && $0.text == e.text } }
        // Zweimal „Löschen“, und eines ist weg: Welches übrig blieb, weiß niemand.
        guard !e.text.isEmpty, gleiche(alt).count == 1 else { return nil }
        let jetzt = gleiche(self)
        return jetzt.count == 1 ? jetzt[0] : nil
    }

    static func enthaelt(_ w: [String], _ folge: [String]) -> Bool {
        guard !folge.isEmpty, w.count >= folge.count else { return false }
        return (0...(w.count - folge.count)).contains { w[$0..<($0 + folge.count)].elementsEqual(folge) }
    }
}
