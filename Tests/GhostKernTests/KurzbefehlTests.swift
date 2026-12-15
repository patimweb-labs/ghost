import Testing
@testable import GhostKern

@Test("Feste Kurzbefehle erkennen auch Füllwörter")
func festeKurzbefehle() {
    #expect(Kurzbefehl.lesen("mach lauter, bitte") == .lautstaerke(12))
    #expect(Kurzbefehl.lesen("Bitte geh schlafen") == .schlafen)
    #expect(Kurzbefehl.lesen("Diktat an") == .diktat)
    #expect(Kurzbefehl.lesen("scroll ganz nach unten") == .scrollen(runter: true, weit: true))
}

@Test("Einfache Öffnen- und Klickbefehle werden erkannt")
func einfacheBefehle() {
    #expect(Kurzbefehl.lesen("Öffne Safari") == .oeffnen("safari"))
    #expect(Kurzbefehl.lesen("klicke auf den roten Knopf") == .klicken("roten knopf"))
}

@Test("Längere oder unklare Sätze gehen ans Modell")
func keineKurzbefehle() {
    #expect(Kurzbefehl.lesen("öffne Safari und Kalender") == nil)
    #expect(Kurzbefehl.lesen("öffne das") == nil)
    #expect(Kurzbefehl.lesen("") == nil)
}

@Test("Zurufe zählen nur als ganzer Satz")
func zurufe() {
    #expect(Zuruf.lesen("Stopp!") == .stopp)
    #expect(Zuruf.lesen("Ja, bitte.") == .ja)
    #expect(Zuruf.lesen("Nein danke") == .nein)
    #expect(Zuruf.lesen("Diktat Ende") == .diktatEnde)
    #expect(Zuruf.lesen("Ja, das ist gut") == nil)
}
