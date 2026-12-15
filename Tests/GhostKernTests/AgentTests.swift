import Foundation
import Testing
@testable import GhostKern

private actor DenkerAttrappe: Denker {
    private var offen: [Modellantwort]
    private var verlauf: [[JSONWert]] = []

    init(_ antworten: [Modellantwort]) {
        offen = antworten
    }

    func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort {
        verlauf.append(nachrichten)
        guard !offen.isEmpty else { throw Modellfehler("Keine Antwort mehr.") }
        return offen.removeFirst()
    }

    func aufrufe() -> [[JSONWert]] {
        verlauf
    }

    func letzterAufruf() -> [JSONWert] {
        verlauf.last ?? []
    }
}

private actor HaendeAttrappe: Haende {
    private let blick: Blick
    private let heikelAlle: Bool
    private let abbrechenNachErstem: Bool
    private var akte: [Aktion] = []

    init(
        blick: Blick = Blick(app: "Safari", titel: "Start", elemente: "[0] Knopf"),
        heikel: Bool = false,
        abbrechenNachErstem: Bool = false
    ) {
        self.blick = blick
        self.heikelAlle = heikel
        self.abbrechenNachErstem = abbrechenNachErstem
    }

    func schauen() async throws -> Blick {
        blick
    }

    func ausfuehren(_ a: Aktion) async throws -> String {
        if abbrechenNachErstem && akte.isEmpty {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        akte.append(a)
        return "erledigt"
    }

    func heikel(_ a: Aktion) async -> Bool {
        heikelAlle
    }

    func ausgefuehrt() -> [Aktion] {
        akte
    }
}

private actor GegenueberAttrappe: Gegenueber {
    private var nachreichungen: [[String]]
    private let erlaubtAntwort: Bool
    private let frageAntwort: String
    private var schritte: [String] = []
    private var erlaubtFragen: [String] = []

    init(nachreichungen: [[String]] = [], erlaubt: Bool = true, frageAntwort: String = "") {
        self.nachreichungen = nachreichungen
        self.erlaubtAntwort = erlaubt
        self.frageAntwort = frageAntwort
    }

    func schritt(_ text: String) async {
        schritte.append(text)
    }

    func erlaubt(_ frage: String) async -> Bool {
        erlaubtFragen.append(frage)
        return erlaubtAntwort
    }

    func frage(_ text: String) async -> String {
        frageAntwort
    }

    func nachgereicht() async -> [String] {
        guard !nachreichungen.isEmpty else { return [] }
        return nachreichungen.removeFirst()
    }

    func protokollSchritte() -> [String] {
        schritte
    }

    func protokollErlaubtFragen() -> [String] {
        erlaubtFragen
    }
}

private func ruf(_ id: String, _ name: String = "suchen", _ argumente: JSONWert = .objekt(["text": .text("x")])) -> Werkzeugruf {
    Werkzeugruf(id: id, name: name, argumente: argumente)
}

private func antwort(_ text: String, _ rufe: [Werkzeugruf] = []) -> Modellantwort {
    var roh: [String: JSONWert] = ["role": "assistant", "content": .text(text)]
    if !rufe.isEmpty {
        let aufrufe: [JSONWert] = rufe.map { r in
            .objekt([
                "id": .text(r.id), "type": .text("function"),
                "function": .objekt(["name": .text(r.name), "arguments": .text("{}")]),
            ])
        }
        roh["tool_calls"] = .liste(aufrufe)
    }
    return Modellantwort(text: text, rufe: rufe, roh: .objekt(roh))
}

private func toolAntworten(in nachrichten: [JSONWert]) -> [JSONWert] {
    nachrichten.filter { $0["role"]?.alsText == "tool" }
}

private func toolInhalte(in nachrichten: [JSONWert]) -> [String: String] {
    var inhalt: [String: String] = [:]
    for n in toolAntworten(in: nachrichten) {
        if let id = n["tool_call_id"]?.alsText, let text = n["content"]?.alsText {
            inhalt[id] = text
        }
    }
    return inhalt
}

private func standText(_ nachricht: JSONWert) -> String? {
    nachricht["content"]?.alsText ?? nachricht["content"]?.alsListe?.first?["text"]?.alsText
}

@Test("Agent führt Werkzeug aus und liefert die Textantwort")
func normalerLauf() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1")]), antwort("Fertig.")])
    let haende = HaendeAttrappe()
    let gegenueber = GegenueberAttrappe()
    let agent = Agent(denker: denker, haende: haende, gegenueber: gegenueber, hoechstens: 5)

    let ergebnis = try await agent.laufen("Mach was", datum: "2026-01-01")
    #expect(ergebnis == "Fertig.")
    let ausgefuehrt = await haende.ausgefuehrt()
    #expect(ausgefuehrt.map(\.kurz) == ["Suche „x“"])
    let schritte = await gegenueber.protokollSchritte()
    #expect(schritte == ["Suche „x“"])
}

@Test("Abbruch verhindert jede weitere Aktion")
func abbruchStopptWeitereAktionen() async {
    let denker = DenkerAttrappe([
        antwort("", [ruf("r1", "suchen", ["text": "eins"]), ruf("r2", "suchen", ["text": "zwei"])])
    ])
    let haende = HaendeAttrappe(abbrechenNachErstem: true)
    let agent = Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5)

    var abgebrochen = false
    do {
        _ = try await agent.laufen("Mach was", datum: "2026-01-01")
    } catch is CancellationError {
        abgebrochen = true
    } catch {
        Issue.record("Falscher Fehler: \(error)")
    }
    let ausgefuehrt = await haende.ausgefuehrt()
    #expect(abgebrochen)
    #expect(ausgefuehrt.count == 1)
    #expect(ausgefuehrt.first?.kurz == "Suche „eins“")
}

@Test("Abgelehnte heikle Aktion stoppt auch die folgenden Aufrufe")
func abgelehnteHeikleAktion() async throws {
    let heikel = ruf("r1", "klicken", ["element": 1, "was": "Löschen", "heikel": true])
    let danach = ruf("r2", "suchen", ["text": "danach"])
    let denker = DenkerAttrappe([antwort("", [heikel, danach]), antwort("Alles klar.")])
    let haende = HaendeAttrappe(heikel: true)
    let gegenueber = GegenueberAttrappe(erlaubt: false)
    let agent = Agent(denker: denker, haende: haende, gegenueber: gegenueber, hoechstens: 5)

    let ergebnis = try await agent.laufen("Lösch das", datum: "2026-01-01")
    #expect(ergebnis == "Alles klar.")
    let ausgefuehrt = await haende.ausgefuehrt()
    #expect(ausgefuehrt.isEmpty)
    let fragen = await gegenueber.protokollErlaubtFragen()
    #expect(fragen.count == 1)

    let aufrufe = await denker.aufrufe()
    let zweiter = aufrufe[1]
    let tools = toolAntworten(in: zweiter)
    #expect(tools.count == 2)
    let inhalte = toolInhalte(in: zweiter)
    #expect(inhalte["r1"]?.contains("nicht erlaubt") == true)
    #expect(inhalte["r2"]?.contains("Nicht ausgeführt") == true)
}

@Test("Nachgereichtes verwirft den Plan der laufenden Antwort")
func nachgereichtesVerwirftPlan() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1"), ruf("r2")]), antwort("Fertig.")])
    let haende = HaendeAttrappe()
    let gegenueber = GegenueberAttrappe(nachreichungen: [["Mach es lieber anders"]])
    let agent = Agent(denker: denker, haende: haende, gegenueber: gegenueber, hoechstens: 5)

    let ergebnis = try await agent.laufen("Mach was", datum: "2026-01-01")
    #expect(ergebnis == "Fertig.")
    let ausgefuehrt = await haende.ausgefuehrt()
    #expect(ausgefuehrt.isEmpty)

    let aufrufe = await denker.aufrufe()
    let zweiter = aufrufe[1]
    let texte = zweiter.compactMap { $0["content"]?.alsText }
    #expect(texte.contains("Der Nutzer sagt: Mach es lieber anders"))
    let inhalte = toolInhalte(in: zweiter)
    #expect(inhalte["r1"]?.contains("nachgereicht") == true)
    #expect(inhalte["r2"]?.contains("nachgereicht") == true)
}

@Test("Nur der neueste Bildschirmstand bleibt im Verlauf")
func nurLetztesBild() async throws {
    let blick = Blick(app: "Safari", titel: "Start", elemente: "[0] Knopf", bild: Data([1, 2, 3]), breite: 10, hoehe: 10)
    let denker = DenkerAttrappe([antwort("", [ruf("r1")]), antwort("Fertig.")])
    let haende = HaendeAttrappe(blick: blick)
    let agent = Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5)

    _ = try await agent.laufen("Mach was", datum: "2026-01-01")
    let zweiter = await denker.letzterAufruf()
    let staende = zweiter.filter { standText($0)?.hasPrefix(Agent.marke) == true }
    let aktive = staende.filter { standText($0)?.contains("überholt") == false }
    #expect(staende.count == 2)
    #expect(aktive.count == 1)

    let mitBild = zweiter.filter { n in
        n["content"]?.alsListe?.contains { $0["type"]?.alsText == "image_url" } == true
    }
    #expect(mitBild.count == 1)
}

@Test("Jeder Werkzeugruf bekommt genau eine tool-Antwort")
func jedeRufBekommtAntwort() async throws {
    let denker = DenkerAttrappe([
        antwort("", [ruf("a"), ruf("b"), ruf("c")]),
        antwort("Fertig."),
    ])
    let haende = HaendeAttrappe()
    let agent = Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5)

    _ = try await agent.laufen("Mach was", datum: "2026-01-01")
    let zweiter = await denker.letzterAufruf()
    let tools = toolAntworten(in: zweiter)
    let ids = tools.compactMap { $0["tool_call_id"]?.alsText }
    #expect(tools.count == 3)
    #expect(ids == ["a", "b", "c"])
    let ausgefuehrt = await haende.ausgefuehrt()
    #expect(ausgefuehrt.count == 3)
}

@Test("Dritter gleicher Schritt vor gleichem Fenster wird gestoppt")
func wiederholungStoppt() {
    let ruf = Werkzeugruf(id: "1", name: "taste", argumente: ["kombi": "cmd+a"])
    var w = Wiederholung()
    let folge = [(0, "a"), (0, "a"), (0, "a"), (1, "a"), (2, "a"), (3, "b")].map { w.drehtSich(ruf, runde: $0.0, stand: $0.1) }
    #expect(folge == [false, false, false, false, true, false])
}

@Test("Beim Scrollen bleibt der gelesene Text erhalten")
func gelesenesBleibt() {
    let alt = Agent.nachricht(Blick(app: "A", titel: "T", elemente: "- [3] Row \"Anna\"\n- [4] Row \"Bernd\"", gekuerzt: false, fenster: [], bild: nil, breite: 0, hoehe: 0))
    var n = [alt]
    Agent.alteBlickeStreichen(&n, merken: true)
    Agent.alteBlickeStreichen(&n)
    #expect(n[0]["content"]?.alsText?.contains("Anna · Bernd") == true)
}

@Test("Dreht sich das Modell im Kreis, hört der Lauf früh auf")
func festgefahrenEndet() async {
    let denker = DenkerAttrappe((0..<30).map { antwort("", [ruf("r\($0)")]) })
    let haende = HaendeAttrappe()
    let agent = Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 30)
    var text = ""
    do { _ = try await agent.laufen("Mach was", datum: "heute") } catch { text = (error as? Modellfehler)?.text ?? "?" }
    #expect(text.hasPrefix("Ich komme hier nicht weiter"))
    #expect(await denker.aufrufe().count == 5)
    #expect(await haende.ausgefuehrt().count == 2)
}
