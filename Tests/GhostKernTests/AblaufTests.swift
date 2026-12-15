import Foundation
import Testing
@testable import GhostKern

private let jetzt = Date(timeIntervalSinceReferenceDate: 10_000)

private func neuerAblauf() -> Ablauf {
    var a = Ablauf(weckwort: Weckwort())
    _ = a.schritt(.wecken, jetzt: jetzt)
    return a
}

private func laufenderAblauf() -> Ablauf {
    var a = neuerAblauf()
    _ = a.schritt(.gehoert("Ghost, fasse das zusammen", beginn: jetzt), jetzt: jetzt)
    return a
}

@Test("Wecken weckt nur aus dem Schlaf")
func weckenUndSchlafen() {
    var a = Ablauf(weckwort: Weckwort())
    #expect(a.zustand == .schlaeft)
    let imSchlaf = a.schritt(.gehoert("Ghost, öffne Safari", beginn: jetzt), jetzt: jetzt)
    let wecken = a.schritt(.wecken, jetzt: jetzt)
    #expect(imSchlaf == [.sagen("Ich schlafe. Sag „Hey Ghost, wach auf“.")])
    #expect(wecken.isEmpty)
    #expect(a.zustand == .bereit)
    let nochmal = a.schritt(.wecken, jetzt: jetzt)
    #expect(nochmal.isEmpty)
    #expect(a.zustand == .bereit)
    let schlafen = a.schritt(.schlafen, jetzt: jetzt)
    #expect(schlafen == [.schweigen])
    #expect(a.zustand == .schlaeft)
}

@Test("Schlafen hält eine laufende Arbeit an")
func schlafenHaeltAn() {
    var a = laufenderAblauf()
    let w = a.schritt(.schlafen, jetzt: jetzt)
    #expect(w == [.anhalten, .schweigen])
    #expect(a.zustand == .schlaeft)
}

@Test("Weckwort mit Auftrag startet die Arbeit")
func weckwortMitAuftragStartet() {
    var a = neuerAblauf()
    let w = a.schritt(.gehoert("High Gost, fasse das zusammen", beginn: jetzt), jetzt: jetzt)
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
    #expect(w == [.schweigen, .beauftragen("fasse das zusammen")])
}

@Test("Nur Weckwort wartet auf den Auftrag")
func nurWeckwort() {
    var a = neuerAblauf()
    let w = a.schritt(.gehoert("Hi Gust.", beginn: jetzt), jetzt: jetzt)
    #expect(a.zustand == .hoert(bis: jetzt + a.geduld))
    #expect(w == [.schweigen, .ton(.gehoert)])
    let auftrag = a.schritt(.gehoert("Fasse das zusammen", beginn: jetzt), jetzt: jetzt)
    #expect(a.zustand == .arbeitet(auftrag: "Fasse das zusammen"))
    #expect(auftrag == [.schweigen, .beauftragen("Fasse das zusammen")])
}

@Test("Sprechtaste öffnet das Hören oder nur den Nachsatz")
func sprechtaste() {
    var a = Ablauf(weckwort: Weckwort())
    let w = a.schritt(.sprechtaste, jetzt: jetzt)
    #expect(a.zustand == .hoert(bis: jetzt + a.geduld))
    #expect(w == [.schweigen, .ton(.gehoert)])

    var b = laufenderAblauf()
    let nachsatz = b.schritt(.sprechtaste, jetzt: jetzt)
    #expect(nachsatz == [.schweigen, .ton(.gehoert)])
    #expect(b.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Ohne Weckwort bleibt der Bereitzustand still")
func bereitIgnoriertOhneWeckwort() {
    var a = neuerAblauf()
    let befehl = a.schritt(.gehoert("Mach lauter", beginn: jetzt), jetzt: jetzt)
    let ja = a.schritt(.gehoert("Ja", beginn: jetzt), jetzt: jetzt)
    #expect(befehl.isEmpty)
    #expect(ja.isEmpty)
    #expect(a.zustand == .bereit)
}

@Test("„Ja“ wirkt weder bereit noch während der Arbeit")
func jaOhneFrageWirktNicht() {
    var a = neuerAblauf()
    let antwort = a.schritt(.antwort(true), jetzt: jetzt)
    #expect(antwort.isEmpty)
    #expect(a.zustand == .bereit)

    var b = laufenderAblauf()
    let imLauf = b.schritt(.antwort(true), jetzt: jetzt)
    let spaet = b.schritt(.gehoert("Ja", beginn: jetzt + 100), jetzt: jetzt + 100)
    #expect(imLauf.isEmpty)
    #expect(spaet.isEmpty)
    #expect(b.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Schweigen auf eine Erlaubnisfrage heißt nein")
func schweigenIstNein() {
    var a = laufenderAblauf()
    let frage = a.schritt(.frage("Soll ich löschen?", .erlaubnis), jetzt: jetzt)
    #expect(frage == [.sagen("Soll ich löschen?")])
    guard case .fragt(_, .erlaubnis, _, let bis) = a.zustand else {
        Issue.record("Es wurde keine Erlaubnis gefragt.")
        return
    }
    let nochDa = a.schritt(.uhr(sprichtNutzer: true), jetzt: bis + 0.1)
    let abgelaufen = a.schritt(.uhr(sprichtNutzer: false), jetzt: bis + 0.1)
    #expect(nochDa.isEmpty)
    #expect(abgelaufen == [.erlaubnis(false)])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Antwort auf eine Erlaubnisfrage gibt frei oder lehnt ab")
func antwortAufErlaubnis() {
    var a = laufenderAblauf()
    _ = a.schritt(.frage("Löschen?", .erlaubnis), jetzt: jetzt)
    let ja = a.schritt(.antwort(true), jetzt: jetzt)
    #expect(ja == [.schweigen, .erlaubnis(true)])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))

    var b = laufenderAblauf()
    _ = b.schritt(.frage("Löschen?", .erlaubnis), jetzt: jetzt)
    let nein = b.schritt(.antwort(false), jetzt: jetzt)
    #expect(nein == [.schweigen, .erlaubnis(false)])
    #expect(b.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Antwort auf eine offene Rückfrage wird nachgereicht")
func offeneFrage() {
    var a = laufenderAblauf()
    _ = a.schritt(.frage("Welches Fenster?", .offen), jetzt: jetzt)
    let w = a.schritt(.gehoert("Das rechte", beginn: jetzt), jetzt: jetzt)
    #expect(w == [.schweigen, .auskunft("Das rechte")])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Schweigen auf eine offene Frage meldet leere Auskunft")
func offeneFrageOhneAntwort() {
    var a = laufenderAblauf()
    _ = a.schritt(.frage("Welches?", .offen), jetzt: jetzt)
    guard case .fragt(_, _, _, let bis) = a.zustand else {
        Issue.record("Es wurde keine Rückfrage gestellt.")
        return
    }
    let w = a.schritt(.uhr(sprichtNutzer: false), jetzt: bis + 0.1)
    #expect(w == [.auskunft("")])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("„Stopp“ im Zwischenstand hält die Arbeit an")
func stoppImZwischenstand() {
    var a = laufenderAblauf()
    let w = a.schritt(.zwischen("Stopp"), jetzt: jetzt)
    #expect(w == [.anhalten, .schweigen, .ton(.fertig)])
    #expect(a.zustand == .bereit)

    var b = laufenderAblauf()
    let mitWeckwort = b.schritt(.zwischen("Ghost, stopp"), jetzt: jetzt)
    #expect(mitWeckwort == [.anhalten, .schweigen, .ton(.fertig)])
    #expect(b.zustand == .bereit)

    var c = laufenderAblauf()
    _ = c.schritt(.frage("Löschen?", .erlaubnis), jetzt: jetzt)
    let inFrage = c.schritt(.zwischen("Stopp"), jetzt: jetzt)
    #expect(inFrage == [.anhalten, .schweigen, .ton(.fertig)])
    #expect(c.zustand == .bereit)
}

@Test("Weckwort mit Korrektur während der Arbeit reicht nach")
func weckwortKorrektur() {
    var a = laufenderAblauf()
    let spaet = jetzt + 100
    let w = a.schritt(.gehoert("Hey Ghost, nimm lieber Chrome", beginn: spaet), jetzt: spaet)
    #expect(w == [.schweigen, .nachreichen("nimm lieber Chrome")])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Satz ohne Weckwort zählt nur kurz nach dem Auftrag")
func nachsatzFenster() {
    var a = neuerAblauf()
    _ = a.schritt(.gehoert("Ghost, fasse das zusammen", beginn: jetzt), jetzt: jetzt)
    let kurz = a.schritt(.gehoert("doch lieber Firefox", beginn: jetzt + 1), jetzt: jetzt + 1)
    #expect(kurz == [.schweigen, .nachreichen("doch lieber Firefox")])

    var b = laufenderAblauf()
    let spaet = b.schritt(.gehoert("doch lieber Firefox", beginn: jetzt + 3), jetzt: jetzt + 3)
    #expect(spaet.isEmpty)
    #expect(b.zustand == .arbeitet(auftrag: "fasse das zusammen"))
}

@Test("Diktat nimmt Text auf und endet mit Diktat Ende")
func diktatAblauf() {
    var a = neuerAblauf()
    let an = a.schritt(.gehoert("Ghost, Diktat", beginn: jetzt), jetzt: jetzt)
    #expect(an == [.ton(.gehoert)])
    #expect(a.zustand == .diktiert)
    let text = a.schritt(.gehoert("Hallo Welt", beginn: jetzt + 1), jetzt: jetzt + 1)
    #expect(text == [.diktieren("Hallo Welt")])
    #expect(a.zustand == .diktiert)
    let ende = a.schritt(.gehoert("Diktat Ende", beginn: jetzt + 2), jetzt: jetzt + 2)
    #expect(ende == [.ton(.fertig)])
    #expect(a.zustand == .bereit)
}

@Test("Fertig, Gescheitert und leere Antwort")
func fertigUndGescheitert() {
    var a = laufenderAblauf()
    let fertig = a.schritt(.fertig("Erledigt."), jetzt: jetzt)
    #expect(fertig == [.ton(.fertig), .sagen("Erledigt.")])
    guard case .hoert(let bis) = a.zustand else {
        Issue.record("Nicht im Hörzustand.")
        return
    }
    #expect(bis > jetzt)

    var b = laufenderAblauf()
    let gescheitert = b.schritt(.gescheitert("Ging nicht."), jetzt: jetzt)
    #expect(gescheitert == [.ton(.fehler), .sagen("Ging nicht.")])
    #expect(b.zustand == .bereit)
    var c = laufenderAblauf()
    let leer = c.schritt(.fertig(""), jetzt: jetzt)
    #expect(leer == [.ton(.fertig)])
}

@Test("Nach Ablauf der Geduld endet das Hören")
func hoerenLaeuftAb() {
    var a = neuerAblauf()
    _ = a.schritt(.gehoert("Hi Gust.", beginn: jetzt), jetzt: jetzt)
    guard case .hoert(let bis) = a.zustand else {
        Issue.record("Nicht im Hörzustand.")
        return
    }
    let spricht = a.schritt(.uhr(sprichtNutzer: true), jetzt: bis + 0.1)
    #expect(spricht.isEmpty)
    #expect(a.zustand == .hoert(bis: bis))
    let still = a.schritt(.uhr(sprichtNutzer: false), jetzt: bis + 0.1)
    #expect(still.isEmpty)
    #expect(a.zustand == .bereit)
}

@Test("Kurzbefehl und Schlafbefehl laufen ohne Modell")
func kurzbefehle() {
    var a = neuerAblauf()
    let w = a.schritt(.gehoert("Ghost, mach lauter", beginn: jetzt), jetzt: jetzt)
    #expect(w == [.kurzbefehl(.lautstaerke(12))])
    guard case .hoert = a.zustand else {
        Issue.record("Nach Kurzbefehl nicht im Hörzustand.")
        return
    }

    var b = neuerAblauf()
    let s = b.schritt(.gehoert("Hallo Gost, geh schlafen", beginn: jetzt), jetzt: jetzt)
    #expect(s.count == 1)
    #expect(b.zustand == .schlaeft)
}

@Test("Geschriebener Auftrag startet oder reicht nach")
func geschriebenerAuftrag() {
    var a = neuerAblauf()
    let start = a.schritt(.geschrieben("Fasse das zusammen"), jetzt: jetzt)
    #expect(start == [.schweigen, .beauftragen("Fasse das zusammen")])
    #expect(a.zustand == .arbeitet(auftrag: "Fasse das zusammen"))

    var b = laufenderAblauf()
    let nach = b.schritt(.geschrieben("Nimm Chrome"), jetzt: jetzt)
    #expect(nach == [.schweigen, .nachreichen("Nimm Chrome")])
}

@Test("Stopp beendet Hören und Diktat")
func stoppInHoerenUndDiktat() {
    var a = neuerAblauf()
    _ = a.schritt(.sprechtaste, jetzt: jetzt)
    let stoppImHoeren = a.schritt(.stopp, jetzt: jetzt)
    #expect(stoppImHoeren == [.schweigen])
    #expect(a.zustand == .bereit)

    var b = neuerAblauf()
    _ = b.schritt(.gehoert("Ghost, Diktat", beginn: jetzt), jetzt: jetzt)
    let stoppImDiktat = b.schritt(.stopp, jetzt: jetzt)
    #expect(stoppImDiktat == [.schweigen])
    #expect(b.zustand == .bereit)

    var c = neuerAblauf()
    let stoppBereit = c.schritt(.stopp, jetzt: jetzt)
    #expect(stoppBereit == [.schweigen])
    #expect(c.zustand == .bereit)
}

@Test("Stopp und Nein im Hörzustand beenden das Hören")
func stoppUndNeinImHoeren() {
    for satz in ["Stopp", "Nein"] {
        var a = neuerAblauf()
        _ = a.schritt(.sprechtaste, jetzt: jetzt)
        let w = a.schritt(.gehoert(satz, beginn: jetzt), jetzt: jetzt)
        #expect(w == [.schweigen])
        #expect(a.zustand == .bereit)
    }
}

@Test("Zwischenstand mit Weckwort öffnet das Hören")
func zwischenWeckt() {
    var a = neuerAblauf()
    let w = a.schritt(.zwischen("Hey Ghost"), jetzt: jetzt)
    #expect(w == [.schweigen])
    #expect(a.zustand == .hoert(bis: jetzt + a.geduld))
}

@Test("Weckwort allein während der Arbeit öffnet nur den Nachsatz")
func weckwortAlleinWaehrendArbeit() {
    var a = laufenderAblauf()
    let w = a.schritt(.gehoert("Hey Ghost", beginn: jetzt + 100), jetzt: jetzt + 100)
    #expect(w == [.schweigen, .ton(.gehoert)])
    #expect(a.zustand == .arbeitet(auftrag: "fasse das zusammen"))
    let nach = a.schritt(.gehoert("doch lieber Firefox", beginn: jetzt + 105), jetzt: jetzt + 105)
    #expect(nach == [.schweigen, .nachreichen("doch lieber Firefox")])
}

@Test("Fertig, Gescheitert und Frage wirken nur während der Arbeit")
func wirkungenNurWaehrendArbeit() {
    var a = neuerAblauf()
    let fertig = a.schritt(.fertig("x"), jetzt: jetzt)
    let gescheitert = a.schritt(.gescheitert("x"), jetzt: jetzt)
    let frage = a.schritt(.frage("x", .erlaubnis), jetzt: jetzt)
    #expect(fertig.isEmpty)
    #expect(gescheitert.isEmpty)
    #expect(frage.isEmpty)
    #expect(a.zustand == .bereit)
}

@Test("Verhörtes Stopp hält die Arbeit an", arguments: ["Staub.", "Stopp.", "Stock", "Hey Ghost, Staub"])
func verhoertesStopp(_ t: String) {
    var a = laufenderAblauf()
    #expect(a.schritt(.gehoert(t, beginn: jetzt), jetzt: jetzt).first == .anhalten)
    #expect(a.zustand == .bereit)
    var b = laufenderAblauf()
    #expect(b.schritt(.zwischen(t), jetzt: jetzt).first == .anhalten)
}

@Test("Auf eine offene Frage ist „Stoff“ eine Antwort")
func stoffAlsAntwort() {
    var a = laufenderAblauf()
    _ = a.schritt(.frage("Welches Material?", .offen), jetzt: jetzt)
    #expect(a.schritt(.gehoert("Stoff", beginn: jetzt), jetzt: jetzt).contains(.auskunft("Stoff")))
}

@Test("Verhörtes Diktatende beendet das Diktat")
func verhoertesDiktatende() {
    #expect(Zuruf.lesen("Diktalen Ende.") == .diktatEnde)
    #expect(Zuruf.lesen("Das ist das Ende.") == nil)
}

@Test("Im Schlaf gerufen: Hinweis statt Schweigen, aber keine Handlung")
func gerufenImSchlaf() {
    var a = neuerAblauf()
    _ = a.schritt(.schlafen, jetzt: jetzt)
    for t in ["Hey Ghost", "Hey Ghost, öffne den Rechner."] {
        let w = a.schritt(.gehoert(t, beginn: jetzt), jetzt: jetzt)
        #expect(w == [.sagen("Ich schlafe. Sag „Hey Ghost, wach auf“.")])
        #expect(a.zustand == .schlaeft)
    }
    #expect(a.schritt(.gehoert("Öffne den Rechner", beginn: jetzt), jetzt: jetzt).isEmpty)
    _ = a.schritt(.gehoert("Hey Ghost, wach auf", beginn: jetzt), jetzt: jetzt)
    #expect(a.zustand != .schlaeft)
}
