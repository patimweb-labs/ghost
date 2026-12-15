import Foundation
import Testing

@testable import GhostKern

private func feld() -> Blickfeld {
    func e(_ n: Int, _ rolle: String, _ t: String, _ y: Double, _ h: Double = 20, eltern: Int? = nil) -> Element {
        Element(nummer: n, rolle: rolle, text: t, rahmen: CGRect(x: 10, y: y, width: 100, height: h), eltern: eltern, drueckbar: false)
    }
    return Blickfeld(
        fenster: CGRect(x: 0, y: 0, width: 800, height: 600),
        elemente: [
            e(0, "AXWindow", "Fenster", 0, 600), e(1, "AXRow", "Anna", 100), e(2, "AXRow", "Erika Muster", 900), e(3, "AXRow", "Früher", -50),
            e(4, "AXScrollArea", "", 200, 100), e(5, "AXRow", "Abgeschnitten", 400, eltern: 4), e(6, "AXRow", "Leer", 100, 0),
            e(7, "AXRow", "Bernd Muster", 120),
        ])
}

@Test("Lage im Fenster und im Rollbereich")
func lageImFenster() {
    let f = feld()
    #expect(f.lage(1) == .sichtbar)
    #expect(f.lage(2) == .unten)
    #expect(f.lage(3) == .oben)
    #expect(f.lage(5) == .unten)
    #expect(f.lage(6) == .verborgen)
    #expect(f.lage(99) == .verborgen)
}

@Test("Die Liste zeigt Sichtbares und eine Vorschau auf den Rest")
func listeMitVorschau() {
    let baum = "- [0] AXWindow\n  - [1] AXRow \"Anna\"\n  - [2] AXRow \"Erika Muster\"\n    - AXStaticText = \"gehört zu Erika\"\n  - [7] AXRow \"Bernd Muster\""
    let (t, gekuerzt) = feld().liste(baum)
    #expect(!gekuerzt)
    #expect(t.contains("[1] AXRow"))
    #expect(!t.contains("[2] AXRow"))
    #expect(!t.contains("gehört zu Erika"))
    #expect(t.contains("Weiter unten, nicht im Bild (2): [5] Abgeschnitten; [2] Erika Muster"))
    #expect(feld().liste(baum, alles: true).text.contains("Erika Muster\" (nicht im Bild: weiter unten)"))
    #expect(feld().liste(baum, hoechstens: 2).gekuerzt)
}

@Test("Finden nur im Sichtbaren und nur mit allen Wörtern")
func findenImSichtbaren() {
    #expect(feld().finde("Muster")?.nummer == 7)
    #expect(feld().finde("Erika Muster") == nil)
    #expect(feld().finde("") == nil)
    #expect(feld().finde("Erika Muster", .unten)?.nummer == 2)
    #expect(feld().abstand(2) == 610)
    #expect(feld().abstand(5) == 160)
}

@Test("Wortfolge zählt, Namen dürfen gedreht sein, Zahlen nicht")
func wortfolge() {
    func f(_ texte: [String]) -> Blickfeld {
        Blickfeld(
            fenster: CGRect(x: 0, y: 0, width: 800, height: 600),
            elemente: texte.enumerated().map {
                Element(nummer: $0.offset, rolle: "AXStaticText", text: $0.element, rahmen: CGRect(x: 0, y: 20 * $0.offset, width: 100, height: 20), eltern: nil, drueckbar: false)
            })
    }
    #expect(f(["Beschreibung zu Artikel 184. Preis: 30 Euro."]).finde("Beschreibung zu Artikel 30. Preis") == nil)
    #expect(f(["Artikel 184, 30 Euro"]).finde("Artikel 30") == nil)
    #expect(f(["Artikel 300", "Artikel 30"]).finde("Artikel 30")?.nummer == 1)
    #expect(f(["Muster, Erika"]).finde("Erika Muster")?.nummer == 0)
}

@Test("Zum Strich gedrückte Listeneinträge liegen oben oder unten")
func strichAmRand() {
    func e(_ n: Int, _ y: Double, _ h: Double, _ eltern: Int?) -> Element {
        Element(nummer: n, rolle: "AXRow", text: "E\(n)", rahmen: CGRect(x: 0, y: y, width: 400, height: h), eltern: eltern, drueckbar: false)
    }
    let f = Blickfeld(
        fenster: CGRect(x: 0, y: 30, width: 2560, height: 1312),
        elemente: [e(0, 209, 1133, nil), e(1, 209, 2, 0), e(2, 209, 2, 1), e(3, 1341, 1, 0), e(4, 500, 63, 0), e(5, 600, 1, 0)])
    #expect((1...5).map(f.lage) == [.oben, .oben, .unten, .sichtbar, .verborgen])
}

@Test("Lesetext umfasst auch, was nicht im Bild ist, aber nichts doppelt")
func lesetextVollstaendig() {
    func e(_ n: Int, _ t: String, _ y: Double, _ eltern: Int?) -> Element {
        Element(nummer: n, rolle: "AXStaticText", text: t, rahmen: CGRect(x: 0, y: y, width: 50, height: 10), eltern: eltern, drueckbar: false)
    }
    let f = Blickfeld(
        fenster: CGRect(x: 0, y: 0, width: 100, height: 100),
        elemente: [e(1, "Leiste", 0, nil), e(2, "Absatz eins", 20, nil), e(3, "Absatz eins", 20, 2), e(4, "Weit unten", 900, 2)])
    #expect(f.lesetext() == "Leiste\nAbsatz eins\nWeit unten")
    #expect(f.lesetext(2) == "Absatz eins\nWeit unten")
}

@Test("Fehlen im Menüpfad nur die drei Punkte, wird er ergänzt, sonst nichts")
func menuepunkte() {
    let meldung = #"invoke_menu: path segment 1 "Neu" was not found under "Ablage". Items there: "Neu …", "Öffnen …""#
    #expect(Textstelle.mitPunkten(["Ablage", "Neu"], laut: meldung) == ["Ablage", "Neu …"])
    #expect(Textstelle.mitPunkten(["Ablage", "Weg"], laut: meldung) == nil)
}
