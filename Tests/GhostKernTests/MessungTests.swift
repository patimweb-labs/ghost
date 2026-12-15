import Foundation
import Testing
@testable import GhostKern

private let null = Date(timeIntervalSince1970: 1000)

@Test("Gemessen wird vom letzten Wort bis zur ersten Bewegung")
func bisErsteAktion() {
    var m = Messung(gesprochen: null, beauftragt: null + 1)
    m.merken(.gedacht(0.8), jetzt: null + 2)
    m.merken(.handelt("klicken"), jetzt: null + 2.5)
    m.merken(.ergebnis("klicken", gut: true), jetzt: null + 3)
    m.merken(.handelt("taste"), jetzt: null + 4)
    m.merken(.ergebnis("taste", gut: false), jetzt: null + 4)
    m.beenden(.fertig, jetzt: null + 6)
    #expect(m.bisErsteAktion == 2.5)
    #expect(m.dauer == 6)
    #expect(m.zeile == "erste Aktion nach 2,5 s · gesamt 6,0 s, davon Modell 0,8 s und Hinsehen 0,0 s · 1 von 2 Schritten ausgeführt")
    #expect(m.fehlgeschlagen == ["taste": 1])
}

@Test("Geschriebene Aufträge zählen ab dem Auftrag, und nach dem Ende ändert sich nichts mehr")
func ohneSprache() {
    var m = Messung(beauftragt: null)
    m.beenden(.abgebrochen, jetzt: null + 3)
    let fest = m
    m.merken(.handelt("klicken"), jetzt: null + 4)
    m.beenden(.fertig, jetzt: null + 5)
    #expect(m == fest)
    #expect(m.bisErsteAktion == nil && m.dauer == 3)
}

@Test("Programmwissen findet per Bündel-ID, ohne auf Großschreibung zu achten")
func programmwissen() {
    let w = Programmwissen(["Für: com.a.Eins, com.b.zwei\n- Tipp\n", "Ohne Kopf\n- zählt nicht", "Für: com.b.zwei\n- Eigener"])
    #expect(w.text("com.a.eins") == "- Tipp")
    #expect(w.text("COM.B.ZWEI") == "- Eigener")
    #expect(w.text("com.c.drei").isEmpty && w.text(nil).isEmpty)
}

@Test("Jede mitgelieferte Datei ist lesbar, und kein Programm steht doppelt")
func mitgelieferteHinweise() throws {
    let ordner = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("programme")
    let dateien = try FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }
    #expect(!dateien.isEmpty)
    var ids: [String] = []
    for d in dateien {
        let t = try String(contentsOf: d, encoding: .utf8)
        let kopf = try #require(t.split(separator: "\n").first)
        #expect(kopf.hasPrefix("Für:"), "\(d.lastPathComponent)")
        #expect(t.count < 2000, "\(d.lastPathComponent)")
        let eigene = kopf.dropFirst(4).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for id in eigene { #expect(!Programmwissen([t]).text(id).isEmpty) }
        ids += eigene
    }
    #expect(Set(ids).count == ids.count)
}
