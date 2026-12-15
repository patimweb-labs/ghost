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
}
