import Foundation

/// Setzt eine Antwort aus Ereignissen zusammen und meldet jeden Werkzeugaufruf,
/// sobald er vollständig ist. So klickt Ghost schon, während das Modell noch schreibt.
protocol Stromleser {
    /// Eine Zeile des Stroms; zurück kommt, was damit fertig wurde.
    mutating func nimm(_ zeile: String) throws -> [Werkzeugruf]
    /// Wirft, wenn der Strom zu früh endete.
    mutating func ende() throws -> Modellantwort
}

extension Leitung {
    /// Wiederholt nur, solange noch nichts angekommen ist: Danach könnte schon gehandelt worden sein.
    static func strom<L: Stromleser>(_ anfrage: URLRequest, _ sitzung: URLSession, _ leser: L, sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort {
        var leser = leser
        var versuch = 0
        while true {
            versuch += 1
            let zeilen: AsyncThrowingStream<String, any Error>
            let antwort: URLResponse
            do {
                (zeilen, antwort) = try await Self.zeilen(anfrage, sitzung)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                guard versuch < 3 else { throw Modellfehler("Ich erreiche das Modell nicht.") }
                try await Task.sleep(for: .milliseconds(400 * versuch))
                continue
            }
            let code = (antwort as? HTTPURLResponse)?.statusCode ?? 0
            var gemeldet = 0
            var grund: [String] = []
            do {
                for try await z in zeilen {
                    guard (200..<300).contains(code) else { grund.append(z); continue }
                    for r in try leser.nimm(z) {
                        gemeldet += 1
                        sofort(r)
                    }
                }
            } catch let f as Modellfehler { throw f } catch {
                if Task.isCancelled { throw CancellationError() }
                throw Modellfehler("Die Verbindung zum Modell brach ab.")
            }
            try Task.checkCancellation()
            if (200..<300).contains(code) {
                let a = try leser.ende()
                a.rufe.dropFirst(gemeldet).forEach(sofort)
                return a
            }
            try await abwarten(code, Data(grund.joined(separator: "\n").utf8), versuch)
        }
    }
}

/// Der Strom der Chat-Schnittstelle: Aufrufe kommen in Stücken, mit laufender Nummer.
struct ChatLeser: Stromleser {
    private var text = ""
    private var fertige: [Werkzeugruf] = []
    private var offen: (nummer: Int, id: String, name: String, argumente: String)?
    private var beendet = false
    /// Manche Server können keinen Strom und schicken die Antwort am Stück.
    private var amStueck: [String] = []

    mutating func nimm(_ zeile: String) throws -> [Werkzeugruf] {
        guard zeile.hasPrefix("data:") else {
            if !zeile.hasPrefix("event:"), !zeile.hasPrefix(":"), !zeile.hasPrefix("id:") { amStueck.append(zeile) }
            return []
        }
        let inhalt = zeile.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if inhalt == "[DONE]" {
            beendet = true
            return abschliessen()
        }
        guard let e = try? JSONWert.lesen(Data(inhalt.utf8)) else { return [] }
        if let f = e["error"], f != .nichts {
            let grund = f["message"]?.alsText ?? "unbekannter Fehler"
            throw Modellfehler(Leitung.bekannt(f["code"]?.alsText ?? "", grund) ?? "Das Modell ist gescheitert: \(gekuerzt(grund, 160))")
        }
        guard let wahl = e["choices"]?.alsListe?.first else { return [] }
        text += wahl["delta"]?["content"]?.alsText ?? ""
        var neu: [Werkzeugruf] = []
        for r in wahl["delta"]?["tool_calls"]?.alsListe ?? [] {
            let id = r["id"]?.alsText ?? ""
            let nummer = r["index"]?.alsGanz ?? offen?.nummer ?? 0
            if let o = offen, o.nummer != nummer || (!id.isEmpty && id != o.id) { neu += abschliessen() }
            if offen == nil { offen = (nummer, id.isEmpty ? "ruf-\(fertige.count)" : id, "", "") }
            offen?.name += r["function"]?["name"]?.alsText ?? ""
            offen?.argumente += r["function"]?["arguments"]?.alsText ?? ""
        }
        if wahl["finish_reason"]?.alsText != nil {
            beendet = true
            neu += abschliessen()
        }
        return neu
    }

    private mutating func abschliessen() -> [Werkzeugruf] {
        guard let o = offen else { return [] }
        offen = nil
        // Abgeschnittenes JSON bleibt `nil` und wird dem Modell als Fehler gemeldet.
        let r = Werkzeugruf(id: o.id, name: o.name, argumente: o.argumente.isEmpty ? [:] : try? JSONWert.lesen(Data(o.argumente.utf8)))
        fertige.append(r)
        return [r]
    }

    mutating func ende() throws -> Modellantwort {
        if !beendet, text.isEmpty, fertige.isEmpty, offen == nil, !amStueck.isEmpty { return try ChatModell.lesen(Data(amStueck.joined(separator: "\n").utf8)) }
        guard beendet else { throw Modellfehler("Die Verbindung zum Modell brach ab.") }
        return .gebaut(text: text, rufe: fertige)
    }
}

/// Der Strom von OpenAI. Gültig ist er erst mit `response.completed`; einzelne Aufrufe sind es, sobald sie ganz da sind.
struct ResponsesLeser: Stromleser {
    private var text: [String] = []
    private var rufe: [Werkzeugruf] = []
    private var ganz = false

    mutating func nimm(_ zeile: String) throws -> [Werkzeugruf] {
        guard zeile.hasPrefix("data:"), let e = try? JSONWert.lesen(Data(zeile.dropFirst(5).utf8)) else { return [] }
        switch e["type"]?.alsText {
        case "response.output_item.done":
            guard let i = e["item"] else { return [] }
            if i["type"]?.alsText == "function_call", let id = i["call_id"]?.alsText, let name = i["name"]?.alsText {
                let r = Werkzeugruf(id: id, name: name, argumente: (i["arguments"]?.alsText).flatMap { try? JSONWert.lesen(Data($0.utf8)) })
                rufe.append(r)
                return [r]
            }
            if i["type"]?.alsText == "message" {
                text += (i["content"]?.alsListe ?? []).compactMap { $0["text"]?.alsText ?? $0["refusal"]?.alsText }
            }
        case "response.completed": ganz = true
        case "response.failed", "error":
            let f = e["response"]?["error"] ?? e["error"] ?? e
            let grund = f["message"]?.alsText ?? "unbekannter Fehler"
            throw Modellfehler(Leitung.bekannt(f["code"]?.alsText ?? "", grund) ?? "Das Modell ist gescheitert: \(gekuerzt(grund, 160))")
        case "response.incomplete": throw Modellfehler("Die Antwort des Modells ist unvollständig.")
        default: break
        }
        return []
    }

    mutating func ende() throws -> Modellantwort {
        guard ganz else { throw Modellfehler("Die Verbindung zum Modell brach ab.") }
        return .gebaut(text: text.joined(separator: "\n"), rufe: rufe)
    }
}
