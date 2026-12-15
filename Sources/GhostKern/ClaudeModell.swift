import Foundation

/// Claude über die Messages-Schnittstelle. Intern spricht Ghost überall das
/// Chat-Format; hier wird es übersetzt.
public struct ClaudeModell: Denker {
    let adresse: String
    let modell: String
    let ausweis: Ausweis
    let sitzung: URLSession

    static func ausweisen(_ a: inout URLRequest, _ ausweis: Ausweis) {
        a.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        switch ausweis {
        case .schluessel(let s): a.setValue(s, forHTTPHeaderField: "x-api-key")
        case .konto(let t): a.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Modelle, die Zwischenberichte liefern und bei einer Ablehnung auf ein anderes Modell ausweichen können.
    private var kannZusatz: Bool { ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5"].contains { modell.hasPrefix($0) } }

    func koerper(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], zusatz: Bool) -> JSONWert {
        let (system, verlauf) = Self.uebersetzt(nachrichten)
        var o: [String: JSONWert] = ["model": .text(modell), "max_tokens": 16000, "messages": .liste(verlauf)]
        // Werkzeuge und Anweisung bleiben über den ganzen Auftrag gleich.
        if !system.isEmpty { o["system"] = [["type": "text", "text": .text(system), "cache_control": ["type": "ephemeral"]]] }
        if !werkzeuge.isEmpty {
            o["tools"] = .liste(werkzeuge.compactMap { w in
                guard let f = w["function"], let name = f["name"] else { return nil }
                return ["name": name, "description": f["description"] ?? "", "input_schema": f["parameters"] ?? ["type": "object"]]
            })
        }
        // Für einen Klick zählt die Antwortzeit. Die 4.5er kennen das Feld nicht.
        if !modell.contains("-4-5") { o["output_config"] = ["effort": "low"] }
        if zusatz {
            o["thinking"] = ["type": "adaptive", "display": "updates"]
            o["fallbacks"] = "default"
        }
        return .objekt(o)
    }

    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort {
        guard !ausweis.wert.isEmpty else { throw Modellfehler("Für das Modell fehlt der Schlüssel.") }
        func fragen(_ zusatz: Bool) async throws -> Modellantwort {
            var a = URLRequest(url: try ChatModell.ziel(adresse, pfad: "/messages").url, timeoutInterval: 120)
            a.httpMethod = "POST"
            a.setValue("application/json", forHTTPHeaderField: "Content-Type")
            Self.ausweisen(&a, ausweis)
            if zusatz { a.setValue("thinking-display-updates-2026-08-18,server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
            a.httpBody = try koerper(nachrichten, werkzeuge: werkzeuge, zusatz: zusatz).daten()
            return try Self.lesen(await Leitung.senden(a, sitzung))
        }
        guard kannZusatz else { return try await fragen(false) }
        do { return try await fragen(true) } catch let f as Modellfehler where f.code == 400 { return try await fragen(false) }
    }

    /// Aufeinanderfolgende Nachrichten derselben Seite werden eine: Claude
    /// erwartet die Ergebnisse aller Werkzeuge gesammelt am Anfang.
    static func uebersetzt(_ nachrichten: [JSONWert]) -> (system: String, verlauf: [JSONWert]) {
        var system: [String] = []
        var folge: [(rolle: String, teile: [JSONWert])] = []
        func dazu(_ rolle: String, _ teile: [JSONWert]) {
            guard !teile.isEmpty else { return }
            if folge.last?.rolle == rolle { folge[folge.count - 1].teile += teile } else { folge.append((rolle, teile)) }
        }
        for n in nachrichten {
            switch n["role"]?.alsText {
            case "system": if let t = n["content"]?.alsText { system.append(t) }
            case "tool":
                guard let id = n["tool_call_id"] else { continue }
                let t = n["content"]?.alsText ?? ""
                dazu("user", [["type": "tool_result", "tool_use_id": id, "content": .text(t.isEmpty ? "Erledigt." : t)]])
            case "assistant":
                let rufe = (n["tool_calls"]?.alsListe ?? []).compactMap { r -> JSONWert? in
                    guard let id = r["id"], let name = r["function"]?["name"] else { return nil }
                    let a = (r["function"]?["arguments"]?.alsText).flatMap { try? JSONWert.lesen(Data($0.utf8)) }
                    return ["type": "tool_use", "id": id, "name": name, "input": a ?? [:]]
                }
                dazu("assistant", inhalt(n["content"]) + rufe)
            default: dazu("user", inhalt(n["content"]))
            }
        }
        return (system.joined(separator: "\n\n"), folge.map { ["role": .text($0.rolle), "content": .liste($0.teile)] })
    }

    private static func inhalt(_ c: JSONWert?) -> [JSONWert] {
        func text(_ t: String) -> [JSONWert] { t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [["type": "text", "text": .text(t)]] }
        if let t = c?.alsText { return text(t) }
        return (c?.alsListe ?? []).flatMap { teil -> [JSONWert] in
            if let t = teil["text"]?.alsText { return text(t) }
            guard let b = teil["image_url"]?["url"]?.alsText.flatMap(Bilddaten.init) else { return [] }
            return [["type": "image", "source": ["type": "base64", "media_type": .text(b.art), "data": .text(b.daten)]]]
        }
    }

    static func lesen(_ daten: Data) throws -> Modellantwort {
        guard let w = try? JSONWert.lesen(daten), let teile = w["content"]?.alsListe else { throw Modellfehler("Die Antwort des Modells ist nicht lesbar.") }
        let grund = w["stop_reason"]?.alsText
        if grund == "refusal" { throw Modellfehler("Claude lehnt diesen Auftrag ab.") }
        var rufe: [Werkzeugruf] = []
        var text: [String] = []
        var berichte: [String] = []
        for t in teile {
            switch t["type"]?.alsText {
            case "text": text.append(t["text"]?.alsText ?? "")
            case "thinking": berichte.append(t["thinking"]?.alsText ?? "")
            case "tool_use":
                guard let id = t["id"]?.alsText, let name = t["name"]?.alsText else { continue }
                rufe.append(Werkzeugruf(id: id, name: name, argumente: t["input"]))
            default: break
            }
        }
        // Abgeschnitten: der letzte Aufruf ist womöglich unvollständig.
        if grund == "max_tokens", let l = rufe.popLast() { rufe.append(Werkzeugruf(id: l.id, name: l.name, argumente: nil)) }
        // Denkblöcke gehen nicht zurück: Ghost kürzt alte Fensterstände, dann
        // wären sie ungültig. Alle wegzulassen ist erlaubt. Zwischenberichte
        // bleiben als Text im Verlauf, sonst wären Funde beim Scrollen verloren.
        let alles = (rufe.isEmpty ? [] : berichte) + text
        return .gebaut(text: alles.filter { !$0.isEmpty }.joined(separator: "\n"), rufe: rufe)
    }
}

/// `data:image/jpeg;base64,…` in seinen Teilen.
struct Bilddaten {
    let art: String
    let daten: String
    init?(_ url: String) {
        guard url.hasPrefix("data:"), let k = url.range(of: ";base64,") else { return nil }
        art = String(url[url.index(url.startIndex, offsetBy: 5)..<k.lowerBound])
        daten = String(url[k.upperBound...])
    }
}

extension Modellantwort {
    /// Baut die Nachricht für den Verlauf im gemeinsamen Chat-Format.
    static func gebaut(text: String, rufe: [Werkzeugruf]) -> Modellantwort {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var roh: [String: JSONWert] = ["role": "assistant", "content": .text(t)]
        if !rufe.isEmpty {
            roh["tool_calls"] = .liste(rufe.map { r in
                let a = (try? r.argumente?.daten()).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                return ["id": .text(r.id), "type": "function", "function": ["name": .text(r.name), "arguments": .text(a)]]
            })
        }
        return Modellantwort(text: t, rufe: rufe, roh: .objekt(roh))
    }
}
