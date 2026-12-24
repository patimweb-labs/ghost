import Testing
@testable import GhostKern

@Test("Aktion liest Werkzeuge mit Vorgaben und Grenzen")
func werkzeugeLesen() throws {
    let klick = try Aktion.lesen("klicken", ["element": 3, "was": "Speichern"])
    #expect(klick == .klicken(.element(3), .links, was: "Speichern", heikel: false))

    let scroll = try Aktion.lesen("scrollen", ["richtung": "runter", "menge": 100])
    #expect(scroll == .scrollen(.runter, menge: 40, nil))

    let warten = try Aktion.lesen("warten", ["sekunden": 0])
    #expect(warten == .warten(0.1))

    let schreiben = try Aktion.lesen("schreiben", ["text": "Hallo", "x": 10, "y": 20, "absenden": true])
    #expect(schreiben == .schreiben("Hallo", .punkt(x: 10, y: 20), ersetzen: false, absenden: true, was: "Textfeld", heikel: false))

    let menue = try Aktion.lesen("menue", ["pfad": ["Ablage", "Neues Fenster"], "heikel": true])
    #expect(menue == .menue(["Ablage", "Neues Fenster"], heikel: true))
}

@Test("Aktion weist ungültige Angaben mit Werkzeugfehler zurück")
func ungueltigeAngaben() {
    func fehler(_ name: String, _ a: JSONWert) -> String? {
        do {
            _ = try Aktion.lesen(name, a)
            return nil
        } catch let f as Werkzeugfehler {
            return f.text
        } catch {
            return nil
        }
    }
    #expect(fehler("klicken", ["was": "Knopf"]) == "Gib „ziel“, „element“ oder „x“ und „y“ an.")
    #expect(fehler("scrollen", ["richtung": "quer"]) == "„richtung“ muss runter, hoch, links oder rechts sein.")
    #expect(fehler("auswaehlen", ["x": 1, "y": 2, "wert": "A"]) == "„element“ fehlt.")
    #expect(fehler("klicken", ["x": -1, "y": 2, "was": "Knopf"]) == "Der Punkt liegt außerhalb des Bildes.")
    #expect(fehler("gibtsnicht", [:]) == "Das Werkzeug „gibtsnicht“ gibt es nicht.")
}

@Test("Aktion unterscheidet Bedienung und Kurztext")
func bedientUndKurz() {
    #expect(!Aktion.suchen("x").bedient)
    #expect(Aktion.klicken(.element(0), .rechts, was: "Ablage", heikel: false).kurz == "Rechtsklick auf Ablage")
    #expect(Aktion.schreiben(String(repeating: "a", count: 50), nil, ersetzen: false, absenden: false, was: "Feld", heikel: false).kurz.hasSuffix("…“"))
    #expect(gekuerzt("abcdef", 4) == "abc…")
}

@Test("Werkzeugkatalog enthält jedes Werkzeug genau einmal")
func katalog() {
    let namen = Aktion.katalog.compactMap { $0["function"]?["name"]?.alsText }
    let erwartet: Set<String> = [
        "oeffnen", "klicken", "schreiben", "auswaehlen", "einfuegen", "markieren", "lesen", "taste", "scrollen", "ziehen", "menue", "fenster", "suchen",
        "zeigen", "anzeichnen", "malen", "warten", "fragen",
    ]
    #expect(Set(namen) == erwartet)
    #expect(namen.count == erwartet.count)
}

@Test("Ziele per Beschriftung und Warten auf Text")
func zielPerName() throws {
    #expect(try Aktion.lesen("klicken", ["ziel": " Weiter "]) == .klicken(.name("Weiter"), .links, was: "Weiter", heikel: false))
    // Die Nummer ist genauer und geht vor.
    #expect(try Aktion.lesen("klicken", ["ziel": "Weiter", "element": 4, "was": "Weiter"]) == .klicken(.element(4), .links, was: "Weiter", heikel: false))
    #expect(try Aktion.lesen("auswaehlen", ["ziel": "Land", "wert": "Italien"]) == .auswaehlen(.name("Land"), wert: "Italien"))
    #expect(try Aktion.lesen("warten", ["bis": "Fertig"]) == .warten(10, bis: "Fertig"))
    #expect(try Aktion.lesen("warten", ["bis": "Fertig", "sekunden": 99]) == .warten(20, bis: "Fertig"))
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("klicken", ["ziel": "  ", "was": "x"]) }
}
