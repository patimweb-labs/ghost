import Foundation
import Testing

@testable import GhostKern

@Test("Alte Dateien bleiben lesbar, neue Felder bekommen die Vorgabe")
func alteDatei() throws {
    let e = try JSONDecoder().decode(Einstellungen.self, from: Data(#"{"bedienen":true,"spricht":false}"#.utf8))
    var soll = Einstellungen()
    soll.bedienen = true
    soll.spricht = false
    #expect(e == soll)
}

@Test("Werte außerhalb der Regler werden eingefangen")
func grenzen() throws {
    let e = try JSONDecoder().decode(Einstellungen.self, from: Data(#"{"geduld":999,"sprechpause":0,"tempo":9,"hoechstensSchritte":0,"sprechtaste":"quatsch"}"#.utf8))
    #expect(e.geduld == 20)
    #expect(e.sprechpause == 0.4)
    #expect(e.tempo == 0.7)
    #expect(e.hoechstensSchritte == 10)
    #expect(e.sprechtaste == .rechteBefehl)
}

@Test("Einstellungen überstehen Sichern und Lesen")
func hinUndZurueck() throws {
    var e = Einstellungen()
    e.mikrofon = "abc"
    e.hinweise = "Tobi ist Tobias"
    e.nachfragen = ["com.brave.Browser"]
    e.sprechtaste = .keine
    #expect(try JSONDecoder().decode(Einstellungen.self, from: JSONEncoder().encode(e)) == e)
}

@Test("Selbst gewählte Programme fragen vor dem Absenden")
func eigeneNachfrage() {
    func h(_ liste: [String]) -> Bool { Sicherheit.heikel(.taste("return", heikel: false), beschriftung: nil, buendel: "com.brave.Browser", nachfragen: liste) }
    #expect(!h([]))
    #expect(h(["com.brave.browser"]))
}

@Test("Eigene Hinweise stehen in der Anweisung, leere nicht")
func hinweiseInAnweisung() {
    func t(_ h: String) -> String { Agent.anweisung(datum: "heute", hinweise: h)["content"]?.alsText ?? "" }
    #expect(t("Tobi ist Tobias").hasSuffix("Tobi ist Tobias"))
    #expect(!t("  ").contains("aufgeschrieben"))
}

@Test("Ein Zugang, den der Anbieter nicht kennt, wird ersetzt")
func zugangPasst() throws {
    func e(_ t: String) throws -> Einstellungen { try JSONDecoder().decode(Einstellungen.self, from: Data(t.utf8)) }
    #expect(try e(#"{"anbieter":"claude","zugang":"pi"}"#).zugang == .konto)
    #expect(try e(#"{"anbieter":"openai","zugang":"schluessel"}"#).zugang == .schluessel)
    #expect(try e("{}").zugang == .pi)
}

@Test("Ein fester Anbieter bekommt seinen Schlüssel nie an einer fremden Adresse")
func zielFest() {
    var e = Einstellungen()
    e.adresse = "https://boese.example"
    #expect(e.ziel == "https://api.deepseek.com/v1")
    e.anbieter = .eigener
    #expect(e.ziel == "https://boese.example")
}
