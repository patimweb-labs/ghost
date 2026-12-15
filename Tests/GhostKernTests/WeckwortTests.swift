import Testing
@testable import GhostKern

@Test("Weckwort liefert den Rest im Wortlaut")
func weckwortMitAuftrag() {
    let w = Weckwort()
    #expect(w.rest(von: "High Gost, öffne Safari") == "öffne Safari")
    #expect(w.rest(von: "Hallo Gost, mach leiser") == "mach leiser")
    #expect(w.rest(von: "Ghost, stopp") == "stopp")
}

@Test("Nur gerufen bleibt der Rest leer")
func weckwortOhneAuftrag() {
    #expect(Weckwort().rest(von: "Hi Gust.") == "")
}

@Test("Ähnliche deutsche Wörter wecken nicht")
func keineFehlweckung() {
    let w = Weckwort()
    #expect(w.rest(von: "Der Gast geht ins Hotel") == nil)
    #expect(w.rest(von: "Hallo Gast") == nil)
    #expect(w.rest(von: "Hallo zusammen") == nil)
    #expect(w.rest(von: "Guten Morgen") == nil)
}

@Test("Ohne Anrede gilt der Name nur genau")
func ohneAnredeNurGenau() {
    let w = Weckwort()
    #expect(w.rest(von: "Ghost, öffne Safari") == "öffne Safari")
    #expect(w.rest(von: "Gost, öffne Safari") == nil)
}

@Test("Gelernte Schreibweisen wecken")
func gelernteSchreibweisen() {
    let w = Weckwort(name: "Ghost", gelernt: ["High Cost"])
    #expect(w.rest(von: "High Cost, öffne Safari") == "öffne Safari")
    #expect(w.rest(von: "High Cost") == "")
}

@Test("Wörter werden klein ohne Satzzeichen zerlegt")
func woerterZerlegen() {
    #expect(woerter("Straße, groß!") == ["strasse", "gross"])
    #expect(woerter("  Hallo   Welt  ") == ["hallo", "welt"])
}

@Test("Gemessene Schreibweisen von „Hey Ghost“ wecken", arguments: ["Hi Gott.", "Hi Gust.", "High Gost.", "Hi Dust.", "Hi Lust.", "Helgust.", "Hellghost.", "Igost", "Hey Ghost"])
func gemesseneSchreibweisen(_ t: String) {
    let w = Weckwort()
    #expect(w.rest(von: t) == "")
}

@Test("Alltagssätze wecken nicht", arguments: [
    "Oh Gott", "Hallo Gott", "Hallo Gast", "Hallo Gute", "Hallo Lust auf Kino?", "Hi du, wie geht es dir?", "Hey, ist das gut?", "Ist das der Geist?", "Hey Leute", "Hi Tobias",
    "Ich muss los", "Hilfst du mir?", "Guten Morgen", "Okay, gut.", "Hey, guck mal",
])
func alltagssaetze(_ t: String) { #expect(Weckwort().rest(von: t) == nil) }
