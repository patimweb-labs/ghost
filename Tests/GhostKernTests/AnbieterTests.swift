import Foundation
import Testing

@testable import GhostKern

private let verlauf: [JSONWert] = [
    ["role": "system", "content": "Du bist Ghost."],
    ["role": "user", "content": "Auftrag: Öffne Safari"],
    ["role": "user", "content": [["type": "text", "text": "Stand"], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,QUJD"]]]],
    ["role": "assistant", "content": "", "tool_calls": [
        ["id": "a", "type": "function", "function": ["name": "oeffnen", "arguments": #"{"was":"Safari"}"#]],
        ["id": "b", "type": "function", "function": ["name": "taste", "arguments": #"{"taste":"cmd+t"}"#]],
    ]],
    ["role": "tool", "tool_call_id": "a", "content": "Offen."],
    ["role": "tool", "tool_call_id": "b", "content": ""],
    ["role": "user", "content": "Neuer Stand"],
]

@Test("Claude: Rollen wechseln sich ab, Ergebnisse stehen vorn, Bild ist übersetzt")
func claudeVerlauf() {
    let (system, v) = ClaudeModell.uebersetzt(verlauf)
    #expect(system == "Du bist Ghost.")
    #expect(v.map { $0["role"]?.alsText } == ["user", "assistant", "user"])
    #expect(v[0]["content"]?.alsListe?.last?["source"]?["data"]?.alsText == "QUJD")
    #expect(v[1]["content"]?.alsListe?.count == 2)
    #expect(v[1]["content"]?.alsListe?.first?["input"]?["was"]?.alsText == "Safari")
    #expect(v[2]["content"]?.alsListe?.map { $0["type"]?.alsText } == ["tool_result", "tool_result", "text"])
}

@Test("Claude: Anfrage ohne verbotene Felder, Schlüssel und Konto getrennt")
func claudeAnfrage() {
    let m = ClaudeModell(adresse: "https://api.anthropic.com/v1", modell: "claude-opus-5-5", ausweis: .konto("t"), sitzung: .shared)
    let k = m.koerper(verlauf, werkzeuge: Aktion.katalog, zusatz: true)
    #expect(k["temperature"] == nil)
    #expect(k["tool_choice"] == nil)
    #expect(k["tools"]?.alsListe?.count == Aktion.katalog.count)
    #expect(k["tools"]?.alsListe?.allSatisfy { $0["input_schema"]?["type"]?.alsText == "object" } == true)
    var a = URLRequest(url: URL(fileURLWithPath: "/"))
    ClaudeModell.ausweisen(&a, .konto("t"))
    #expect(a.value(forHTTPHeaderField: "Authorization") == "Bearer t" && a.value(forHTTPHeaderField: "x-api-key") == nil)
    var b = URLRequest(url: URL(fileURLWithPath: "/"))
    ClaudeModell.ausweisen(&b, .schluessel("s"))
    #expect(b.value(forHTTPHeaderField: "x-api-key") == "s" && b.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test("Claude: Antwort, Ablehnung und abgeschnittener Aufruf")
func claudeAntwort() throws {
    let a = try ClaudeModell.lesen(Data(#"{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"Artikel 30 kostet 19 Euro.","signature":"x"},{"type":"tool_use","id":"u","name":"klicken","input":{"element":4}}]}"#.utf8))
    #expect(a.rufe == [Werkzeugruf(id: "u", name: "klicken", argumente: ["element": 4])])
    #expect(a.roh["content"]?.alsText == "Artikel 30 kostet 19 Euro.")
    #expect(a.roh["tool_calls"]?.alsListe?.first?["function"]?["arguments"]?.alsText == #"{"element":4}"#)
    let kurz = try ClaudeModell.lesen(Data(#"{"stop_reason":"max_tokens","content":[{"type":"tool_use","id":"u","name":"klicken","input":{}}]}"#.utf8))
    #expect(kurz.rufe.first?.argumente == nil)
    #expect(throws: Modellfehler.self) { try ClaudeModell.lesen(Data(#"{"stop_reason":"refusal","content":[]}"#.utf8)) }
}

@Test("OpenAI: Anfrage erfüllt die Regeln für das ChatGPT-Konto")
func responsesAnfrage() {
    let k = ResponsesModell(adresse: "https://api.openai.com/v1", modell: "m", ausweis: .konto("t"), sitzung: .shared)
        .koerper(verlauf, werkzeuge: Aktion.katalog, zusatz: true)
    #expect(k["store"]?.alsWahr == false && k["stream"]?.alsWahr == true)
    #expect(k["instructions"]?.alsText == "Du bist Ghost.")
    for f in ["temperature", "max_output_tokens", "previous_response_id", "truncation", "user"] { #expect(k[f] == nil) }
    let e = k["input"]?.alsListe ?? []
    #expect(!e.contains { $0["role"]?.alsText == "system" })
    #expect(e.compactMap { $0["type"]?.alsText } == ["function_call", "function_call", "function_call_output", "function_call_output"])
    #expect(k["tools"]?.alsListe?.first?["type"]?.alsText == "namespace")
    #expect(k["tools"]?.alsListe?.first?["tools"]?.alsListe?.count == Aktion.katalog.count)
}

@Test("OpenAI: Strom gilt erst mit Abschluss")
func responsesAntwort() throws {
    let teil = #"""
        event: response.output_item.done
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c","name":"klicken","namespace":"ghost","arguments":"{\"element\":4}"}}

        data: {"type":"response.output_item.done","item":{"type":"message","content":[{"type":"output_text","text":"Fertig."}]}}

        """#
    #expect(throws: Modellfehler.self) { try ResponsesModell.lesen(Data(teil.utf8)) }
    let a = try ResponsesModell.lesen(Data((teil + "\ndata: {\"type\":\"response.completed\"}\n").utf8))
    #expect(a.text == "Fertig.")
    #expect(a.rufe == [Werkzeugruf(id: "c", name: "klicken", argumente: ["element": 4])])
    let voll = #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"x"}}}"#
    let f = #expect(throws: Modellfehler.self) { try ResponsesModell.lesen(Data(voll.utf8)) }
    #expect(f?.text.contains("Kontingent") == true)
}

@Test("Modellliste für Schlüssel und Konto")
func modellliste() {
    #expect(Einstellungen.modelle(in: Data(#"{"data":[{"id":"a"},{"id":"b"}]}"#.utf8)) == ["a", "b"])
    #expect(Einstellungen.modelle(in: Data(#"{"models":[{"slug":"a","visibility":"list"},{"slug":"b","visibility":"hide"}]}"#.utf8)) == ["a"])
}

@Test("Anmeldung: PKCE nach RFC 7636 und Adresse ohne Geheimnis")
func anmeldeadresse() throws {
    let v = Anmeldeversuch(port: 1455, kennung: nil, zufall: { "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk" })
    let t = try #require(v.adresse(rechner: "urn:uuid:1", idToken: "geheim", mail: "a@b.c")?.absoluteString)
    #expect(t.contains("code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"))
    #expect(t.contains("client_id=dynamic_agent_client") && t.contains("agent_name_hint=Ghost"))
    #expect(t.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback"))
    #expect(!t.contains("geheim"))
    let wieder = try #require(Anmeldeversuch(port: 1, kennung: "oaiapp_1").adresse(rechner: "r", idToken: "i", mail: "a@b.c")?.absoluteString)
    #expect(wieder.contains("client_id=oaiapp_1") && wieder.contains("login_hint=a%40b.c") && !wieder.contains("agent_name_hint"))
}

@Test("Anmeldung: Rückruf wird streng geprüft")
func rueckruf() throws {
    let v = Anmeldeversuch(port: 1, kennung: nil, zufall: { "s" })
    let r = try v.rueckruf("/auth/callback?code=c&state=s&client_id=oaiapp_1")
    #expect(r.code == "c" && r.kennung == "oaiapp_1")
    for schlecht in ["/auth/callback?code=c&state=x&client_id=o", "/auth/callback?code=c&state=s", "/callback?code=c&state=s&client_id=o", "/auth/callback?error=access_denied&state=s"] {
        #expect(throws: Modellfehler.self) { try v.rueckruf(schlecht) }
    }
    #expect(throws: Modellfehler.self) { try Anmeldeversuch(port: 1, kennung: "o1", zufall: { "s" }).rueckruf("/auth/callback?code=c&state=s&client_id=o2") }
}

@Test("Anmeldung: ID-Token muss für uns, frisch und zu diesem Versuch sein")
func idToken() {
    let jetzt = Date(timeIntervalSince1970: 1000)
    func t(_ iss: String = "https://auth.openai.com", _ aud: JSONWert = "k", _ exp: Int = 2000, _ nonce: String = "n") -> Bool {
        Anmeldeversuch.pruefen(["iss": .text(iss), "aud": aud, "exp": .ganz(exp), "nonce": .text(nonce), "sub": "p"], kennung: "k", nonce: "n", jetzt: jetzt)
    }
    #expect(t() && t("https://auth.openai.com", ["k"]))
    #expect(!t("https://boese.example") && !t("https://auth.openai.com", "x") && !t("https://auth.openai.com", "k", 999) && !t("https://auth.openai.com", "k", 2000, "x"))
}
