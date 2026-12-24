import Foundation
import Testing

@testable import GhostKern

private func e(_ n: Int, _ rolle: String, _ t: String, y: Double = 100, eltern: Int? = nil, drueckbar: Bool = false) -> Element {
    Element(nummer: n, rolle: rolle, text: t, rahmen: CGRect(x: 10, y: y, width: 100, height: 20), eltern: eltern, drueckbar: drueckbar)
}
private func feld(_ e: [Element]) -> Blickfeld { Blickfeld(fenster: CGRect(x: 0, y: 0, width: 800, height: 600), elemente: e) }
private func nummer(_ t: Blickfeld.Treffer) -> Int? { if case .genau(let e) = t { e.nummer } else { nil } }

@Test("Knopf und Beschriftung darin sind ein Ziel, die Überschrift daneben keins")
func eindeutig() {
    let knopf = [e(1, "AXButton", "Drucken", drueckbar: true), e(2, "AXStaticText", "Drucken", eltern: 1)]
    #expect(nummer(feld(knopf).treffer("drucken")) == 1)
    #expect(nummer(feld(knopf + [e(3, "AXHeading", "Drucken", y: 20)]).treffer("Drucken")) == 1)
    #expect(nummer(feld([e(1, "AXGroup", "Zeile"), e(2, "AXButton", "Zeile", eltern: 1, drueckbar: true)]).treffer("Zeile")) == 2)
}

@Test("Mehrere gleiche Knöpfe sind kein Ziel, auch wenn nur einer im Bild ist")
func mehrdeutig() {
    let f = feld([e(1, "AXButton", "Löschen", drueckbar: true), e(2, "AXButton", "Löschen", y: 900, drueckbar: true)])
    #expect(f.treffer("Löschen") == .mehrere(2))
}

@Test("Nur die ganze Beschriftung zählt")
func ganzeBeschriftung() {
    let f = feld([e(1, "AXButton", "Alle löschen", drueckbar: true), e(2, "AXButton", "Senden (⌘⏎)", drueckbar: true), e(3, "AXButton", "+1", drueckbar: true), e(4, "AXButton", "C", drueckbar: true)])
    #expect(f.treffer("löschen") == .keiner)
    #expect(nummer(f.treffer("Senden")) == 2)
    #expect(f.treffer("1") == .keiner)
    #expect(f.treffer("C++") == .keiner)
    #expect(f.treffer("") == .keiner)
}

@Test("Zum Schreiben zählt das Feld, nicht sein Etikett")
func feldStattEtikett() {
    let f = feld([e(1, "AXStaticText", "Betreff"), e(2, "AXTextField", "Betreff", y: 130)])
    #expect(nummer(f.treffer("Betreff", fuerText: true)) == 2)
    #expect(feld([e(1, "AXStaticText", "Betreff")]).treffer("Betreff", fuerText: true) == .keiner)
}

@Test("Menüleiste und Verborgenes sind keine Ziele, offene Kontextmenüs schon")
func menues() {
    #expect(feld([e(1, "AXMenuBarItem", "Ablage")]).treffer("Ablage") == .keiner)
    #expect(nummer(feld([e(1, "AXMenuItem", "Kopieren", drueckbar: true)]).treffer("Kopieren")) == 1)
    let ohneRahmen = Element(nummer: 1, rolle: "AXMenuItem", text: "Kopieren", rahmen: nil, eltern: nil, drueckbar: true)
    #expect(feld([ohneRahmen]).treffer("Kopieren") == .keiner)
}

@Test("Alte Nummern werden übersetzt, im Zweifel verworfen")
func alteNummern() {
    let alt = feld([e(1, "AXButton", "Neu"), e(2, "AXRow", "Anna", y: 200), e(3, "AXButton", "Löschen", y: 200), e(4, "AXButton", "Löschen", y: 230), e(5, "AXImage", "", y: 300)])
    #expect(alt.wiedergefunden(4, aus: alt)?.nummer == 4)
    // Eine Zeile kam oben dazu, alles rückt weiter.
    let neu = feld([e(1, "AXRow", "Neueste", y: 170), e(2, "AXButton", "Neu"), e(3, "AXRow", "Anna", y: 230), e(4, "AXButton", "Löschen", y: 230), e(6, "AXImage", "", y: 300)])
    #expect(neu.wiedergefunden(1, aus: alt)?.nummer == 2)
    #expect(neu.wiedergefunden(2, aus: alt)?.nummer == 3)
    // Gleicher Name, gleiche Stelle, andere Zeile: genau der Fehler, der nicht passieren darf.
    #expect(neu.wiedergefunden(4, aus: alt) == nil)
    #expect(neu.wiedergefunden(5, aus: alt) == nil)
    #expect(neu.wiedergefunden(99, aus: alt) == nil)
}

@Test("Quittungen sagen, was sicher ist und was nicht")
func quittungen() {
    #expect(Quittung(effekt: "confirmed") == .bestaetigt)
    #expect(Quittung(effekt: "confirmed", fehler: true) == .abgelehnt)
    #expect(Quittung(effekt: "suspected_noop") == .wirkungslos)
    #expect(Quittung(effekt: "partial", fehler: true) == .teilweise)
    #expect(Quittung(effekt: nil) == .offen)
    #expect(Quittung(effekt: "etwas Neues") == .offen)
    #expect(Quittung(effekt: nil, fehler: true) == .abgelehnt)
}
