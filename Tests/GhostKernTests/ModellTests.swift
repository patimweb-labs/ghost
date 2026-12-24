import Foundation
import Testing
@testable import GhostKern

private final class AnfrageSpeicher: @unchecked Sendable {
    private let schloss = NSLock()
    private var anfragen: [URLRequest] = []
    private var antwortDaten = Data()
    private var status = 200

    func setzeAntwort(_ daten: Data, status: Int) {
        schloss.lock()
        defer { schloss.unlock() }
        antwortDaten = daten
        self.status = status
    }

    func merke(_ anfrage: URLRequest) {
        schloss.lock()
        defer { schloss.unlock() }
        anfragen.append(anfrage)
    }

    func gespeicherteAnfragen() -> [URLRequest] {
        schloss.lock()
        defer { schloss.unlock() }
        return anfragen
    }

    func holeAntwort() -> (daten: Data, status: Int) {
        schloss.lock()
        defer { schloss.unlock() }
        return (antwortDaten, status)
    }

    func leeren() {
        schloss.lock()
        defer { schloss.unlock() }
        anfragen = []
    }
}

private final class AttrappenProtokoll: URLProtocol, @unchecked Sendable {
    static let speicher = AnfrageSpeicher()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.speicher.merke(request)
        let (daten, status) = Self.speicher.holeAntwort()
        guard let url = request.url,
            let antwort = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: antwort, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: daten)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func testSitzung() -> URLSession {
    let konfiguration = URLSessionConfiguration.ephemeral
    konfiguration.protocolClasses = [AttrappenProtokoll.self]
    return URLSession(configuration: konfiguration)
}

private func gueltigeAntwort() -> Data {
    Data(#"{"choices":[{"message":{"content":"Hallo"}}]}"#.utf8)
}

private func modellFehlerText(_ arbeit: () throws -> Void) -> String? {
    do {
        try arbeit()
        return nil
    } catch let f as Modellfehler {
        return f.text
    } catch {
        return nil
    }
}

@Suite(.serialized)
struct ModellTests {
    @Test("Schlüssel geht nie an localhost")
    func schluesselNichtAnLocalhost() async throws {
        let speicher = AttrappenProtokoll.speicher
        speicher.leeren()
        speicher.setzeAntwort(gueltigeAntwort(), status: 200)
        let modell = ChatModell(
            adresse: "http://localhost:11434/v1", modell: "llama", schluessel: "geheim", sitzung: testSitzung())

        _ = try await modell.antworten([], werkzeuge: [])
        let anfragen = speicher.gespeicherteAnfragen()
        #expect(anfragen.count == 1)
        #expect(anfragen.first?.url?.path == "/v1/chat/completions")
        #expect(anfragen.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("Entferntes Modell bekommt den Schlüssel als Bearer")
    func schluesselAnEntferntesModell() async throws {
        let speicher = AttrappenProtokoll.speicher
        speicher.leeren()
        speicher.setzeAntwort(gueltigeAntwort(), status: 200)
        let modell = ChatModell(
            adresse: "https://api.example.com/v1/", modell: "m", schluessel: "geheim", sitzung: testSitzung())

        _ = try await modell.antworten([], werkzeuge: [])
        let anfragen = speicher.gespeicherteAnfragen()
        #expect(anfragen.count == 1)
        #expect(anfragen.first?.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(anfragen.first?.value(forHTTPHeaderField: "Authorization") == "Bearer geheim")
    }

    @Test("Ohne Schlüssel geht keine Anfrage an ein entferntes Modell")
    func fehlenderSchluessel() async {
        let speicher = AttrappenProtokoll.speicher
        speicher.leeren()
        speicher.setzeAntwort(gueltigeAntwort(), status: 200)
        let modell = ChatModell(
            adresse: "https://api.example.com/v1", modell: "m", schluessel: "", sitzung: testSitzung())

        var fehler: Modellfehler?
        do {
            _ = try await modell.antworten([], werkzeuge: [])
        } catch let f as Modellfehler {
            fehler = f
        } catch {
            Issue.record("Falscher Fehler: \(error)")
        }
        #expect(fehler == Modellfehler("Für das Modell fehlt der Schlüssel."))
        #expect(speicher.gespeicherteAnfragen().isEmpty)
    }

    @Test("http ohne localhost wird abgelehnt")
    func httpNurLokal() throws {
        let oeffentlich = modellFehlerText { _ = try ChatModell.ziel("http://example.com/v1") }
        let heimnetz = modellFehlerText { _ = try ChatModell.ziel("http://192.168.1.10:8080/v1") }
        #expect(oeffentlich == "Das Modell muss über https erreichbar sein.")
        #expect(heimnetz == "Das Modell muss über https erreichbar sein.")

        let lokal = try ChatModell.ziel("http://127.0.0.1:11434/v1/")
        #expect(lokal.lokal)
        #expect(lokal.url.path == "/v1/chat/completions")

        let fern = try ChatModell.ziel("https://api.example.com")
        #expect(!fern.lokal)
    }

    @Test("Kaputte Werkzeug-Argumente ergeben argumente == nil")
    func kaputteArgumente() throws {
        let daten = Data(
            #"""
            {"choices":[{"message":{"content":"","tool_calls":[
              {"id":"r1","type":"function","function":{"name":"klicken","arguments":"{\"element\": 1"}},
              {"id":"r2","type":"function","function":{"name":"suchen","arguments":"{\"text\":\"hi\"}"}}
            ]}}]}
            """#.utf8)
        let antwort = try ChatModell.lesen(daten)
        #expect(antwort.rufe.count == 2)
        #expect(antwort.rufe.first?.argumente == nil)
        if let letzte = antwort.rufe.last, let argumente = letzte.argumente {
            #expect(argumente == .objekt(["text": .text("hi")]))
        } else {
            Issue.record("Die gültigen Argumente fehlen.")
        }
    }

    @Test("Antworttext wird getrimmt")
    func antwortLesen() throws {
        let daten = Data(#"{"choices":[{"message":{"content":"  Fertig. \n"}}]}"#.utf8)
        let antwort = try ChatModell.lesen(daten)
        #expect(antwort.text == "Fertig.")
        #expect(antwort.rufe.isEmpty)
    }

    @Test("Anfragekörper trägt Werkzeuge und DeepSeek-Schalter")
    func koerper() {
        let deepseek = ChatModell(adresse: "https://api.deepseek.com/v1", modell: "m", schluessel: "k")
        let k = deepseek.koerper([], werkzeuge: [])
        #expect(k["thinking"]?["type"]?.alsText == "disabled")
        #expect(k["tools"] == nil)

        let anderer = ChatModell(adresse: "https://api.example.com/v1", modell: "m", schluessel: "k")
        let k2 = anderer.koerper([], werkzeuge: Aktion.katalog)
        #expect(k2["thinking"] == nil)
        #expect((k2["tools"]?.alsListe?.count ?? -1) == Aktion.katalog.count)
    }

    @Test("Strom: Aufrufe werden gemeldet, Fehler vor dem ersten Wort bleiben verständlich")
    func strom() async throws {
        let speicher = AttrappenProtokoll.speicher
        speicher.leeren()
        let zeilen = [
            #"data: {"choices":[{"delta":{"content":"","tool_calls":[{"index":0,"id":"a","function":{"name":"taste","arguments":""}}]}}]}"#,
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"kombi\":\"tab\"}"}}]}}]}"#,
            #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#, "data: [DONE]",
        ]
        speicher.setzeAntwort(Data(zeilen.joined(separator: "\n\n").utf8), status: 200)
        let modell = ChatModell(adresse: "https://api.example.com/v1", modell: "m", schluessel: "k", sitzung: testSitzung())
        let (gemeldet, zufuhr) = AsyncStream.makeStream(of: Werkzeugruf.self)
        let a = try await modell.antworten([], werkzeuge: [], sofort: { zufuhr.yield($0) })
        zufuhr.finish()
        var rufe: [Werkzeugruf] = []
        for await r in gemeldet { rufe.append(r) }
        #expect(rufe == [Werkzeugruf(id: "a", name: "taste", argumente: ["kombi": "tab"])] && a.rufe == rufe)

        speicher.setzeAntwort(Data(#"{"error":{"message":"x"}}"#.utf8), status: 401)
        await #expect(throws: Modellfehler("Das Modell nimmt den Schlüssel nicht an.", code: 401)) { try await modell.antworten([], werkzeuge: [], sofort: { _ in }) }
    }
}

private func lesen(_ zeilen: [String]) throws -> (je: [Int], antwort: Modellantwort) {
    var l = ChatLeser()
    let je = try zeilen.map { try l.nimm($0).count }
    return (je, try l.ende())
}

@Test("Chat-Strom: Ein Aufruf steht fest, sobald der nächste beginnt")
func chatStrom() throws {
    let (je, a) = try lesen([
        #"data: {"choices":[{"delta":{"content":"Los."}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"taste","arguments":"{\"kombi\":"}}]}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"tab\"}"}}]}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":1,"id":"b","function":{"name":"taste","arguments":"{\"kombi\":"}}]}}]}"#,
        #"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#,
    ])
    #expect(je == [0, 0, 0, 1, 1])
    #expect(a.text == "Los.")
    // Der abgeschnittene Aufruf hat keine Argumente und wird nicht ausgeführt.
    #expect(a.rufe == [Werkzeugruf(id: "a", name: "taste", argumente: ["kombi": "tab"]), Werkzeugruf(id: "b", name: "taste", argumente: nil)])
}

@Test("Chat-Strom: gleiche Nummer, neue Kennung ist ein neuer Aufruf; Abriss und Fehler fallen auf")
func chatStromSonderfaelle() throws {
    let zwei = #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"x","arguments":"{}"}},{"index":0,"id":"b","function":{"name":"y","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}"#
    #expect(try lesen([zwei]).antwort.rufe.map(\.name) == ["x", "y"])
    #expect(throws: Modellfehler.self) { try lesen([#"data: {"choices":[{"delta":{"content":"Hal"}}]}"#]) }
    #expect(throws: Modellfehler.self) { try lesen([#"data: {"error":{"message":"kaputt"}}"#]) }
    // Ein Server ohne Strom antwortet am Stück.
    #expect(try lesen([#"{"choices":[{"message":{"content":"Hallo"}}]}"#]).antwort.text == "Hallo")
}
