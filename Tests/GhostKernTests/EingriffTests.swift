import Foundation
import Testing
@testable import GhostKern

private let t0 = Date(timeIntervalSince1970: 1000)
private let klick = Aktion.klicken(.element(1), .links, was: "OK", heikel: false)
private let tippen = Aktion.schreiben("a", nil, ersetzen: false, absenden: false, was: "", heikel: false)

@Test("Mausbewegung hält Klicks auf, aber kein Tippen")
func bewegungHaeltKlicks() {
    var e = Eingriff()
    e.merken(.bewegung, jetzt: t0)
    #expect(abs(e.wartezeit(klick, jetzt: t0) - Eingriff.nachBewegung) < 0.001)
    #expect(e.wartezeit(tippen, jetzt: t0) == 0)
    #expect(e.wartezeit(klick, jetzt: t0 + 1) == 0)
    #expect(!e.veraendert(seit: t0 - 1))
}

@Test("Tippt der Nutzer, wartet alles, was etwas bewegt, und der Plan gilt nicht mehr")
func tastenHaltenAllesAuf() {
    var e = Eingriff()
    e.merken(.taste, jetzt: t0)
    #expect(e.wartezeit(klick, jetzt: t0 + 0.5) == 1)
    #expect(e.wartezeit(tippen, jetzt: t0 + 0.5) == 1)
    #expect(e.wartezeit(.suchen("x"), jetzt: t0) == 0)
    #expect(e.veraendert(seit: t0 - 1) && !e.veraendert(seit: t0 + 1))
}

@Test("Textstellen: eindeutig, mehrdeutig, mit Umgebung und hinter Emojis")
func textstellen() throws {
    let text = "👻 let a = 1\nlet b = 1\n"
    #expect(throws: Werkzeugfehler.self) { try Textstelle.finden("= 1", in: text) }
    #expect(throws: Werkzeugfehler.self) { try Textstelle.finden("= 2", in: text) }
    let r = try Textstelle.finden("1", in: text, vor: "b = ")
    #expect((text as NSString).substring(with: NSRange(location: r.location - 4, length: 5)) == "b = 1")
    let davor = try Textstelle.finden("let a", in: text, marke: .davor)
    #expect(davor == NSRange(location: 3, length: 0))
    let dahinter = try Textstelle.finden("let a", in: text, marke: .dahinter)
    #expect(dahinter == NSRange(location: 8, length: 0))
    // Überlappende Treffer zählen auch, sonst wäre die Stelle zu Unrecht eindeutig.
    #expect(throws: Werkzeugfehler.self) { try Textstelle.finden("aa", in: "aaa") }
}

@Test("Lange Texte kommen in Stücken")
func ausschnitte() {
    let t = String(repeating: "x", count: 10)
    #expect(Textstelle.ausschnitt(t, ab: 0, hoechstens: 4) == "Zeichen 0 bis 4 von 10, weiter mit ab=4:\nxxxx")
    #expect(Textstelle.ausschnitt(t, ab: 8, hoechstens: 4) == "Zeichen 8 bis 10 von 10:\nxx")
    #expect(Textstelle.ausschnitt(t, ab: 99).hasPrefix("Zeichen 10 bis 10"))
}

@Test("Mehrzeiliges Einfügen im Terminal braucht ein Ja")
func einfuegenImTerminal() {
    let a = Aktion.einfuegen("ls\nrm x", html: false, heikel: false)
    #expect(Sicherheit.heikel(a, beschriftung: nil, buendel: "com.apple.Terminal"))
    #expect(!Sicherheit.heikel(a, beschriftung: nil, buendel: "com.microsoft.VSCode"))
    #expect(!Sicherheit.heikel(.einfuegen("ls", html: false, heikel: false), beschriftung: nil, buendel: "com.apple.Terminal"))
}

@Test("Vorgearbeitet wird nur für Sätze an Ghost, die das Modell braucht")
func vorabNurFuerGhost() {
    var a = Ablauf(weckwort: Weckwort(name: "Ghost"))
    #expect(a.vorab("Hey Ghost, schreib Anna eine Mail") == nil)
    _ = a.schritt(.wecken)
    #expect(a.vorab("Wir sollten Anna eine Mail schreiben") == nil)
    #expect(a.vorab("Hey Ghost") == nil)
    #expect(a.vorab("Hey Ghost, schreib Anna eine Mail").map(woerter) == ["schreib", "anna", "eine", "mail"])
    _ = a.schritt(.sprechtaste)
    #expect(a.vorab("schreib Anna eine Mail") != nil)
    #expect(a.vorab("stopp stopp") == nil)
}

@Test("Weiche Trennzeichen in Programmnamen stören nicht")
func weicheTrennzeichen() {
    #expect(woerter("System\u{00AD}einstellungen") == ["systemeinstellungen"])
}
