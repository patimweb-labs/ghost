import Foundation

/// OpenAI über die Responses-Schnittstelle, mit Schlüssel oder ChatGPT-Konto.
/// Das Konto verlangt `store: false`, `stream: true` und Werkzeuge in einem Namensraum.
public struct ResponsesModell: Denker {
    let adresse: String
    let modell: String
    let ausweis: Ausweis
    let sitzung: URLSession
    static let raum = "ghost"

    func koerper(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], zusatz: Bool) -> JSONWert {
        let (anweisung, eingabe) = Self.uebersetzt(nachrichten)
        var o: [String: JSONWert] = ["model": .text(modell), "input": .liste(eingabe), "store": false, "stream": true]
        if !anweisung.isEmpty { o["instructions"] = .text(anweisung) }
        if !werkzeuge.isEmpty {
            let w = werkzeuge.compactMap { w -> JSONWert? in
                guard let f = w["function"], let name = f["name"] else { return nil }
                return ["type": "function", "name": name, "description": f["description"] ?? "", "parameters": f["parameters"] ?? ["type": "object"], "strict": false]
            }
            o["tools"] = [["type": "namespace", "name": .text(Self.raum), "description": "Bedient den Mac des Nutzers.", "tools": .liste(w)]]
        }
        if zusatz { o["reasoning"] = ["effort": "low"] }
        return .objekt(o)
    }

    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort {
        try await antworten(nachrichten, werkzeuge: werkzeuge, sofort: { _ in })
    }

    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort {
        guard !ausweis.wert.isEmpty else { throw Modellfehler("Für das Modell fehlt der Schlüssel.") }
        func fragen(_ zusatz: Bool) async throws -> Modellantwort {
            var a = URLRequest(url: try ChatModell.ziel(adresse, pfad: "/responses").url, timeoutInterval: 120)
            a.httpMethod = "POST"
            a.setValue("application/json", forHTTPHeaderField: "Content-Type")
            a.setValue("Bearer \(ausweis.wert)", forHTTPHeaderField: "Authorization")
            a.httpBody = try koerper(nachrichten, werkzeuge: werkzeuge, zusatz: zusatz).daten()
            return try await Leitung.strom(a, sitzung, ResponsesLeser(), sofort: sofort)
        }
        // Nicht jedes Modell kennt die Denktiefe.
        do { return try await fragen(true) } catch let f as Modellfehler where f.code == 400 { return try await fragen(false) }
    }

    static func uebersetzt(_ nachrichten: [JSONWert]) -> (anweisung: String, eingabe: [JSONWert]) {
        var anweisung: [String] = []
        var e: [JSONWert] = []
        for n in nachrichten {
            switch n["role"]?.alsText {
            case "system": if let t = n["content"]?.alsText { anweisung.append(t) }
            case "tool":
                guard let id = n["tool_call_id"] else { continue }
                e.append(["type": "function_call_output", "call_id": id, "output": n["content"] ?? ""])
            case "assistant":
                if let t = n["content"]?.alsText, !t.isEmpty { e.append(["role": "assistant", "content": .text(t)]) }
                for r in n["tool_calls"]?.alsListe ?? [] {
                    guard let id = r["id"], let name = r["function"]?["name"] else { continue }
                    e.append(["type": "function_call", "call_id": id, "name": name, "namespace": .text(raum), "arguments": r["function"]?["arguments"] ?? "{}"])
                }
            default:
                let teile: [JSONWert] = n["content"]?.alsText.map { [["type": "input_text", "text": .text($0)]] }
                    ?? (n["content"]?.alsListe ?? []).compactMap { t in
                        if let x = t["text"] { return ["type": "input_text", "text": x] }
                        return t["image_url"]?["url"].map { ["type": "input_image", "image_url": $0, "detail": "high"] }
                    }
                if !teile.isEmpty { e.append(["role": "user", "content": .liste(teile)]) }
            }
        }
        return (anweisung.joined(separator: "\n\n"), e)
    }

    static func lesen(_ daten: Data) throws -> Modellantwort {
        var l = ResponsesLeser()
        for zeile in String(decoding: daten, as: UTF8.self).split(whereSeparator: \.isNewline) { _ = try l.nimm(String(zeile)) }
        return try l.ende()
    }
}
