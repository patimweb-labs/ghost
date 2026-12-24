import CoreGraphics
import Foundation
import Testing

@testable import GhostKern

private let schirm = CGRect(x: 0, y: 0, width: 1440, height: 900)
private func nah(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 0.01 }

@Test("Striche: dicht, durch alle Punkte, geschlossene Formen")
func striche() throws {
    let a = CGPoint(x: 10, y: 10), b = CGPoint(x: 110, y: 10), c = CGPoint(x: 110, y: 60)
    for form in Strich.Form.allCases {
        let bahn = Strich(form, form == .linie || form == .kurve ? [a, b, c] : [a, c]).bahn(abstand: 5)
        #expect(zip(bahn, bahn.dropFirst()).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) <= 5.01 })
    }
    let kurve = Strich(.kurve, [a, b, c]).bahn(abstand: 5)
    #expect([a, b, c].allSatisfy { p in kurve.contains { nah($0, p) } })
    let kreis = Strich(.ellipse, [a, c]).bahn(abstand: 5)
    #expect(nah(try #require(kreis.first), try #require(kreis.last)))
    #expect(kreis.allSatisfy { CGRect(x: 9.9, y: 9.9, width: 100.2, height: 50.2).contains($0) })
    // Ein einzelner Punkt ist ein Tupfer.
    #expect(Strich(.linie, [a]).bahn(abstand: 5) == [a])
}

@Test("Malen und Anzeichnen werden gelesen, Unsinn wird erklärt")
func malenLesen() throws {
    let strich: JSONWert = ["form": "ellipse", "punkte": [[1, 2], [30, 40]]]
    #expect(try Aktion.lesen("malen", ["striche": [strich], "was": "einen Kopf"]) == .malen([Strich(.ellipse, [CGPoint(x: 1, y: 2), CGPoint(x: 30, y: 40)])], was: "einen Kopf"))
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("malen", ["was": "nichts"]) }
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("malen", ["striche": [["form": "ellipse", "punkte": [[1, 2]]]]]) }
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("malen", ["striche": [["form": "linie", "punkte": [[1, -2], [3, 4]]]]]) }
    #expect(try Aktion.lesen("anzeichnen", ["art": "kreis", "ziel": "Ebenen", "text": "Hier"]) == .anzeichnen(.kreis, .name("Ebenen"), punkte: [], text: "Hier"))
    #expect(try Aktion.lesen("anzeichnen", ["art": "leeren"]) == .wegwischen)
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("anzeichnen", ["art": "notiz", "x": 1, "y": 1]) }
    #expect(throws: Werkzeugfehler.self) { try Aktion.lesen("anzeichnen", ["art": "stift", "punkte": [[1, 1]]]) }
    #expect(Aktion.malen([], was: "").bedient && !Aktion.anzeichnen(.kreis, nil, punkte: [], text: nil).bedient)
}

@Test("Anmerkungen umschließen das Ziel, und der Text bleibt auf dem Bildschirm")
func anmerkungen() {
    for ort in [CGPoint(x: 0, y: 0), CGPoint(x: 1380, y: 870), CGPoint(x: 700, y: 440), CGPoint(x: 0, y: 870)] {
        let ziel = CGRect(origin: ort, size: CGSize(width: 60, height: 30))
        for art in Zeichen.allCases {
            let a = Anmerkung(art, um: ziel, punkte: [ort, CGPoint(x: 500, y: 500)], text: "Hier", flaeche: schirm)
            #expect(schirm.contains(CGRect(origin: a.textort, size: Anmerkung.textmass)), "\(art) bei \(ort)")
        }
        let pfeil = Anmerkung(.pfeil, um: ziel, text: nil, flaeche: schirm)
        // Die Spitze berührt das Ziel nicht, zeigt aber darauf.
        let spitze = pfeil.linien[0][1]
        #expect(!ziel.contains(spitze) && ziel.insetBy(dx: -10, dy: -10).contains(spitze))
    }
    let kreis = Anmerkung(.kreis, um: CGRect(x: 300, y: 300, width: 80, height: 20), text: "", flaeche: schirm)
    #expect(kreis.text == nil)
    #expect(kreis.linien[0].allSatisfy { !CGRect(x: 310, y: 305, width: 60, height: 10).contains($0) })
}

@Test("Gelesener Bildtext wird zum Element, ohne Bekanntes zu verdoppeln")
func bildtext() {
    let knopf = Element(nummer: 4, rolle: "AXButton", text: "Sichern", rahmen: CGRect(x: 10, y: 10, width: 80, height: 30), eltern: nil, drueckbar: true)
    let leer = Blickfeld(fenster: CGRect(x: 0, y: 0, width: 800, height: 600), elemente: [knopf])
    #expect(leer.blind)
    let voll = leer.ergaenzt([("Material", CGRect(x: 20, y: 200, width: 60, height: 14)), ("Sichern", CGRect(x: 25, y: 18, width: 50, height: 14)), (" ", .zero)])
    #expect(voll.elemente.count == 2)
    #expect(voll.elemente[5]?.text == "Material")
    #expect(voll.liste("- [4] AXButton \"Sichern\"").text.contains("- [5] Bildtext \"Material\""))
    if case .genau(let e) = voll.treffer("Material") { #expect(e.nummer == 5) } else { Issue.record("nicht gefunden") }
    #expect(voll.an(CGPoint(x: 15, y: 206))?.nummer == 5)
    #expect(voll.an(CGPoint(x: 50, y: 25))?.nummer == 4)
    #expect(voll.an(CGPoint(x: 500, y: 500)) == nil)
    // Malen darf nicht auf einem Knopf beginnen, auf Schrift schon.
    #expect(voll.knopf(an: CGPoint(x: 50, y: 25))?.nummer == 4)
    #expect(voll.knopf(an: CGPoint(x: 30, y: 206)) == nil)
}

@Test("Im Fernfenster fragt Ghost schon vor dem Sichern")
func fernfenster() {
    let citrix = "com.citrix.receiver.icaviewer.mac"
    #expect(Fernfenster.windows(citrix) && Fernfenster.ist("com.apple.ScreenSharing") && !Fernfenster.windows("com.apple.ScreenSharing"))
    #expect(!Fernfenster.ist("com.apple.Safari") && Fernfenster.hinweis("com.apple.Safari").isEmpty && !Fernfenster.hinweis(citrix).isEmpty)
    let klick = Aktion.klicken(.punkt(x: 1, y: 1), .links, was: "das Symbol", heikel: false)
    #expect(Sicherheit.heikel(klick, beschriftung: "Buchen", buendel: citrix))
    #expect(!Sicherheit.heikel(klick, beschriftung: "Sichern", buendel: "com.apple.TextEdit"))
    #expect(Sicherheit.heikel(.taste("Strg+S", heikel: false), beschriftung: nil, buendel: citrix))
    #expect(Sicherheit.heikel(.taste("f11", heikel: false), beschriftung: nil, buendel: citrix))
}

@Test("Tastennamen werden vor der Prüfung vereinheitlicht")
func tastennamen() {
    #expect(Tasten.lesen("Befehl + Rückschritt") == ["cmd", "delete"])
    #expect(Sicherheit.heikel(.taste("Befehl+Rückschritt", heikel: false), beschriftung: nil, buendel: "com.apple.finder"))
    #expect(Sicherheit.heikel(.taste("command+shift+q", heikel: false), beschriftung: nil, buendel: nil))
}

@Test("Zerstörerische Befehle gehen auch mit Zustimmung nicht")
func verbotenes() {
    func v(_ t: String, _ b: String = "com.apple.Terminal") -> Bool {
        Sicherheit.verboten(.schreiben(t, nil, ersetzen: false, absenden: true, was: "", heikel: false), buendel: b) != nil
    }
    for t in ["sudo rm -rf /", "rm -r -f ~", "rm -rf ~/ ", "rm -rf /*", "RM -RF $HOME; ls", ":(){ :|:& };:", "sudo dd if=x of=/dev/disk2", "diskutil eraseDisk APFS X disk2"] { #expect(v(t), "\(t)") }
    for t in ["rm -rf ./build", "rm -rf ~/Projekte/alt", "rm -rf /tmp/x", "rm datei", "ls /"] { #expect(!v(t), "\(t)") }
    #expect(!v("Nie rm -rf / eingeben", "com.apple.Notes"))
}

@Test("Unterschreiben geht nie ohne Rückfrage")
func unterschrift() {
    #expect(Sicherheit.heikel(.malen([], was: "die Unterschrift"), beschriftung: nil, buendel: "com.apple.Preview"))
    #expect(!Sicherheit.heikel(.malen([], was: "eine Katze"), beschriftung: nil, buendel: "com.apple.Preview"))
}
