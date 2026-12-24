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

    private(set) var punkte: [Messpunkt] = []
    func gemessen(_ p: Messpunkt) async { punkte.append(p) }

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
    // Fünf Runden und die letzte Frage nach dem, was es weiß.
    #expect(await denker.aufrufe().count == 6)
    #expect(await haende.ausgefuehrt().count == 2)
}

@Test("Eine Korrektur zwischen zwei Aktionen stoppt den Rest derselben Antwort")
func korrekturMittendrin() async throws {
    let rufe = [ruf("r1", "taste", ["kombi": "tab"]), ruf("r2", "taste", ["kombi": "a"]), ruf("r3", "taste", ["kombi": "b"])]
    let denker = DenkerAttrappe([antwort("", rufe), antwort("Gut.")])
    let haende = HaendeAttrappe()
    // Nach der Antwort nichts, vor r1 nichts, vor r2 die Korrektur.
    let gegenueber = GegenueberAttrappe(nachreichungen: [[], [], ["Nein, das andere"]])
    _ = try await Agent(denker: denker, haende: haende, gegenueber: gegenueber, hoechstens: 5).laufen("Los", datum: "heute")

    #expect(await haende.ausgefuehrt().count == 1)
    let zweiter = await denker.aufrufe()[1]
    let inhalte = toolInhalte(in: zweiter)
    #expect(inhalte.count == 3)
    #expect(inhalte["r1"] == "erledigt")
    #expect(inhalte["r2"]?.contains("nachgereicht") == true && inhalte["r3"]?.contains("nachgereicht") == true)
    #expect(zweiter.compactMap { $0["content"]?.alsText }.filter { $0 == "Der Nutzer sagt: Nein, das andere" }.count == 1)
    #expect(await gegenueber.punkte.contains(.verworfen(2)))
}

@Test("Eine Korrektur während der Rückfrage geht vor das Ja")
func korrekturBeiRueckfrage() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1", "taste", ["kombi": "return", "heikel": true])]), antwort("Gut.")])
    let haende = HaendeAttrappe(heikel: true)
    let gegenueber = GegenueberAttrappe(nachreichungen: [[], [], ["Halt, anderer Text"]])
    _ = try await Agent(denker: denker, haende: haende, gegenueber: gegenueber, hoechstens: 5).laufen("Sende", datum: "heute")
    #expect(await haende.ausgefuehrt().isEmpty)
    #expect(await denker.aufrufe()[1].contains { $0["content"]?.alsText == "Der Nutzer sagt: Halt, anderer Text" })
}

@Test("Was während der letzten Aktion kommt, sieht schon die nächste Frage ans Modell")
func korrekturNachLetzterAktion() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1")]), antwort("Gut.")])
    let gegenueber = GegenueberAttrappe(nachreichungen: [[], [], ["Und danach schließen"]])
    _ = try await Agent(denker: denker, haende: HaendeAttrappe(), gegenueber: gegenueber, hoechstens: 5).laufen("Los", datum: "heute")
    #expect(await denker.aufrufe()[1].contains { $0["content"]?.alsText == "Der Nutzer sagt: Und danach schließen" })
}

@Test("Bedienhinweise kommen einmal je Programm und vor dem Stand")
func hinweiseEinmal() async throws {
    let blick = Blick(app: "Teams", titel: "Chat", elemente: "", buendel: "com.microsoft.teams2", wissen: "Erst schreiben, dann senden.")
    let denker = DenkerAttrappe([antwort("", [ruf("r1")]), antwort("", [ruf("r2")]), antwort("Gut.")])
    _ = try await Agent(denker: denker, haende: HaendeAttrappe(blick: blick), gegenueber: GegenueberAttrappe(), hoechstens: 5).laufen("Los", datum: "heute")
    let letzter = await denker.letzterAufruf()
    let stellen = letzter.indices.filter { letzter[$0]["content"]?.alsText?.contains("Erst schreiben, dann senden.") == true }
    #expect(stellen == [2])
    #expect(standText(letzter[3])?.hasPrefix(Agent.marke) == true)
}

@Test("Der Agent meldet Handlung, Ergebnis und fehlende Wirkung")
func meldetMesspunkte() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1", "taste", ["kombi": "tab"])]), antwort("", [ruf("r2")]), antwort("Gut.")])
    let gegenueber = GegenueberAttrappe()
    _ = try await Agent(denker: denker, haende: HaendeAttrappe(), gegenueber: gegenueber, hoechstens: 5).laufen("Los", datum: "heute")
    // Suchen bewegt nichts, also zählt es auch nicht als wirkungslos.
    let ohneZeiten = await gegenueber.punkte.filter {
        switch $0 {
        case .gedacht, .gesehen: false
        default: true
        }
    }
    #expect(ohneZeiten == [.handelt("taste"), .ergebnis("taste", gut: true), .ohneWirkung, .ergebnis("suchen", gut: true)])
}

@Test("Vorarbeit spart die erste Frage ans Modell und wird nahtlos fortgesetzt")
func vorarbeitWirdGenutzt() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1")]), antwort("Gut.")])
    let haende = HaendeAttrappe()
    let agent = Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5)
    let v = try await agent.vorarbeiten("such x", datum: "heute")
    #expect(await haende.ausgefuehrt().isEmpty)
    #expect(try await agent.laufen("Such x.", datum: "heute", vorarbeit: v) == "Gut.")
    #expect(await denker.aufrufe().count == 2)
    #expect(await haende.ausgefuehrt().count == 1)
    #expect(await denker.letzterAufruf().compactMap { $0["content"]?.alsText }.filter { $0.hasPrefix("Auftrag:") } == ["Auftrag: such x"])
}

@Test("Hat der Nutzer selbst geklickt, wird nichts mehr nach altem Plan getan")
func eingriffVerwirftPlan() async throws {
    let denker = DenkerAttrappe([antwort("", [ruf("r1", "taste", ["kombi": "a"]), ruf("r2")]), antwort("Gut.")])
    let haende = HaendeAttrappe()
    _ = try await Agent(denker: denker, haende: haende, gegenueber: DraengelndesGegenueber(), hoechstens: 5).laufen("Los", datum: "heute")
    #expect(await haende.ausgefuehrt().isEmpty)
    let inhalte = toolInhalte(in: await denker.letzterAufruf())
    #expect(inhalte["r1"] == Agent.eingegriffen && inhalte["r2"]?.contains("Nicht ausgeführt") == true)
}

private struct DraengelndesGegenueber: Gegenueber {
    func schritt(_ text: String) async {}
    func erlaubt(_ frage: String) async -> Bool { true }
    func frage(_ text: String) async -> String { "" }
    func nachgereicht() async -> [String] { [] }
    func platzLassen(vor a: Aktion, seit: Date) async -> Bool { true }
}

/// Zwei Seiten, zwischen denen geklickt wird.
private actor ZweiSeiten: Haende {
    private var seite = 1
    private(set) var klicks = 0
    func schauen() async throws -> Blick {
        Blick(app: "quiver", titel: "quiver", elemente: "- [1] Button \"Apps\"\n- [2] Button \"Agenten\"\n" + (seite == 1 ? "- [3] Text \"Drei Apps\"\n- [4] Text \"Uhr\"" : "- [3] Text \"Vier Agenten\"\n- [4] Text \"Claude\""))
    }
    func ausfuehren(_ a: Aktion) async throws -> String {
        klicks += 1
        if case .klicken(.element(let n), _, _, _) = a { seite = n }
        return "erledigt"
    }
    func heikel(_ a: Aktion) async -> Bool { false }
}

@Test("Hin und Her zwischen zwei Seiten endet von selbst, und beide Inhalte bleiben im Gedächtnis")
func pendelnEndet() async throws {
    func klick(_ i: Int) -> Modellantwort { antwort("", [ruf("r\(i)", "klicken", ["element": .ganz(i % 2 == 0 ? 2 : 1), "was": .text("Runde \(i)")])]) }
    let denker = DenkerAttrappe((0..<30).map(klick))
    let haende = ZweiSeiten()
    _ = try? await Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 30).laufen("Was gibt es?", datum: "heute")
    #expect(await haende.klicks <= 6)
    #expect(await denker.aufrufe().count <= 10)
    let gemerkt = await denker.aufrufe()[2].compactMap { $0["content"]?.alsText }.filter { $0.contains("(überholt)") }
    #expect(gemerkt.contains { $0.contains("Drei Apps") } && gemerkt.contains { $0.contains("Vier Agenten") })
    // Jede Seite steht nur einmal im Gedächtnis, auch nach mehreren Besuchen.
    let spaet = await denker.letzterAufruf().compactMap { $0["content"]?.alsText }.filter { $0.contains("(überholt)") && $0.contains("Drei Apps") }
    #expect(spaet.count == 1)
}

@Test("Wer am Ende genug weiß, antwortet statt zu scheitern")
func letzteFrageRettet() async throws {
    let denker = DenkerAttrappe((0..<5).map { antwort("", [ruf("r\($0)")]) } + [antwort("Es sind drei Apps.")])
    let text = try await Agent(denker: denker, haende: HaendeAttrappe(), gegenueber: GegenueberAttrappe(), hoechstens: 30).laufen("Wie viele?", datum: "heute")
    #expect(text == "Es sind drei Apps.")
}

/// Findet „Weiter“ hinter der Nummer 7, alles andere nie.
private actor SuchendeHaende: Haende {
    private(set) var getan: [Aktion] = []
    private(set) var geprueft: [Aktion] = []
    func schauen() async throws -> Blick { Blick(app: "A", titel: "T", elemente: "") }
    func vorbereiten(_ a: Aktion) async throws -> Aktion {
        guard case .klicken(.name(let n), let art, let was, let h) = a else { return a }
        guard n == "Weiter" else { throw Werkzeugfehler("„\(n)“ ist nicht erschienen.") }
        return .klicken(.element(7), art, was: was, heikel: h)
    }
    func ausfuehren(_ a: Aktion) async throws -> String { getan.append(a); return "erledigt" }
    func heikel(_ a: Aktion) async -> Bool { geprueft.append(a); return false }
}

@Test("Mehrere Schritte in einer Antwort: Ziele werden erst beim Ausführen gesucht, ein fehlendes stoppt den Rest")
func schritteAmStueck() async throws {
    let rufe = [ruf("r1", "klicken", ["ziel": "Weiter"]), ruf("r2", "klicken", ["ziel": "Fertig"]), ruf("r3", "taste", ["kombi": "return"])]
    let denker = DenkerAttrappe([antwort("", rufe), antwort("Gut.")])
    let haende = SuchendeHaende()
    _ = try await Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5).laufen("Los", datum: "heute")
    let erwartet = Aktion.klicken(.element(7), .links, was: "Weiter", heikel: false)
    #expect(await haende.getan == [erwartet])
    // Die Rückfrage richtet sich nach dem gefundenen Ziel, nicht nach dem gewünschten.
    #expect(await haende.geprueft == [erwartet])
    let inhalte = toolInhalte(in: await denker.letzterAufruf())
    #expect(inhalte["r2"]?.contains("nicht erschienen") == true)
    #expect(inhalte["r3"]?.contains("Nicht ausgeführt") == true)
    #expect(await denker.aufrufe().count == 2)
}

/// Meldet den ersten Aufruf und schreibt erst weiter, wenn er ausgeführt ist.
private actor SchreibenderDenker: Denker {
    let haende: HaendeAttrappe
    let reisstAb: Bool
    private(set) var fragen: [[JSONWert]] = []
    private(set) var schonGetan = false
    init(_ haende: HaendeAttrappe, reisstAb: Bool = false) { (self.haende, self.reisstAb) = (haende, reisstAb) }

    func antworten(_ n: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort { antwort("Fertig.") }
    func antworten(_ n: [JSONWert], werkzeuge: [JSONWert], sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort {
        fragen.append(n)
        guard fragen.count == 1 else { return antwort("Fertig.") }
        let a = ruf("r1", "suchen", ["text": "eins"]), b = ruf("r2", "suchen", ["text": "zwei"])
        sofort(a)
        for _ in 0..<200 where await haende.ausgefuehrt().isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        schonGetan = await haende.ausgefuehrt().count == 1
        if reisstAb { throw Modellfehler("Die Verbindung zum Modell brach ab.") }
        sofort(b)
        return antwort("", [a, b])
    }
}

@Test("Ghost handelt schon, während das Modell noch schreibt")
func handeltSofort() async throws {
    let haende = HaendeAttrappe()
    let denker = SchreibenderDenker(haende)
    #expect(try await Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5).laufen("Los", datum: "heute") == "Fertig.")
    #expect(await denker.schonGetan)
    #expect(await haende.ausgefuehrt().map(\.kurz) == ["Suche „eins“", "Suche „zwei“"])
    #expect(toolAntworten(in: await denker.fragen[1]).count == 2)
}

@Test("Reißt die Antwort nach einem Schritt ab, geht es vom neuen Stand weiter statt von vorn")
func abrissMittendrin() async throws {
    let haende = HaendeAttrappe()
    let denker = SchreibenderDenker(haende, reisstAb: true)
    #expect(try await Agent(denker: denker, haende: haende, gegenueber: GegenueberAttrappe(), hoechstens: 5).laufen("Los", datum: "heute") == "Fertig.")
    #expect(await haende.ausgefuehrt().count == 1)
    let zweite = await denker.fragen[1]
    // Der ausgeführte Aufruf und sein Ergebnis stehen im Verlauf, sonst täte es das Modell noch einmal.
    #expect(toolAntworten(in: zweite).count == 1)
    #expect(zweite.contains { $0["content"]?.alsText?.contains("brach ab") == true })
}
