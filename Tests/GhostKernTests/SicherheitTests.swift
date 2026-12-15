import Testing
@testable import GhostKern

@Test("Sperrliste vergleicht Bündel-IDs ohne Groß- und Kleinschreibung")
func sperrliste() {
    let s = Sicherheit(sperrliste: ["com.apple.Passwords", "de.weppelmann.ghost"])
    #expect(s.gesperrt("com.apple.passwords"))
    #expect(s.gesperrt("COM.APPLE.PASSWORDS"))
    #expect(s.gesperrt("de.weppelmann.ghost"))
    #expect(!s.gesperrt("com.apple.Safari"))
    #expect(!s.gesperrt(nil))
}

@Test("Heikle Wörter lösen auch ohne Modellhinweis eine Rückfrage aus")
func heikleWoerter() {
    let klick = Aktion.klicken(.element(1), .links, was: "Papierkorb", heikel: false)
    #expect(Sicherheit.heikel(klick, beschriftung: nil, buendel: "com.apple.finder"))

    let klickMitBeschriftung = Aktion.klicken(.element(1), .links, was: "Button", heikel: false)
    #expect(Sicherheit.heikel(klickMitBeschriftung, beschriftung: "Alles löschen", buendel: "com.apple.finder"))

    #expect(Sicherheit.heikel(.menue(["Ablage", "Entfernen"], heikel: false), beschriftung: nil, buendel: "x"))
    #expect(Sicherheit.heikel(.ziehen(von: .element(0), nach: .element(1), was: "Bestellung"), beschriftung: nil, buendel: "x"))
    #expect(!Sicherheit.heikel(.klicken(.element(1), .links, was: "Speichern", heikel: false), beschriftung: "Sichern", buendel: "x"))
}

@Test("Heikle Tastenkombinationen werden im Finder und global erkannt")
func heikleTasten() {
    #expect(Sicherheit.heikel(.taste("cmd+delete", heikel: false), beschriftung: nil, buendel: "com.apple.finder"))
    #expect(!Sicherheit.heikel(.taste("cmd+delete", heikel: false), beschriftung: nil, buendel: "com.apple.Safari"))
    #expect(!Sicherheit.heikel(.taste("delete", heikel: false), beschriftung: nil, buendel: "com.apple.finder"))
    #expect(Sicherheit.heikel(.taste("cmd+shift+q", heikel: false), beschriftung: nil, buendel: "com.apple.Safari"))
}

@Test("Im Rechner gilt Löschen nicht als heikel")
func rechnerAusnahme() {
    let a = Aktion.klicken(.element(1), .links, was: "Löschen", heikel: false)
    #expect(!Sicherheit.heikel(a, beschriftung: "Löschen", buendel: "com.apple.calculator"))
}

@Test("Schreiben fragt nur mit Heikel-Hinweis des Modells")
func schreibenHeikel() {
    let ohneHinweis = Aktion.schreiben("löschen", nil, ersetzen: false, absenden: false, was: "Feld", heikel: false)
    #expect(!Sicherheit.heikel(ohneHinweis, beschriftung: "Löschen", buendel: "x"))
    let mitHinweis = Aktion.schreiben("egal", nil, ersetzen: false, absenden: true, was: "Feld", heikel: true)
    #expect(Sicherheit.heikel(mitHinweis, beschriftung: nil, buendel: "x"))
}

@Test("In Nachrichtenprogrammen geht nichts ohne Rückfrage raus", arguments: ["com.microsoft.teams2", "com.apple.mail"])
func sendenFragtImmer(_ b: String) {
    func h(_ a: Aktion, _ t: String? = nil) -> Bool { Sicherheit.heikel(a, beschriftung: t, buendel: b) }
    #expect(h(.schreiben("Hallo", nil, ersetzen: false, absenden: true, was: "Feld", heikel: false)))
    #expect(h(.schreiben("Hallo\nDu", nil, ersetzen: false, absenden: false, was: "Feld", heikel: false)))
    #expect(h(.taste("return", heikel: false)))
    #expect(h(.taste("cmd+enter", heikel: false)))
    #expect(h(.klicken(.element(1), .links, was: "Knopf", heikel: false), "Senden (⌘⏎)"))
    #expect(!h(.schreiben("Hallo", nil, ersetzen: false, absenden: false, was: "Feld", heikel: false)))
    #expect(!h(.klicken(.element(1), .links, was: "Chat", heikel: false), "Chat"))
}
