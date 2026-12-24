import Foundation

public struct Werkzeugruf: Sendable, Equatable {
    public let id: String
    public let name: String
    public let argumente: JSONWert?
    public init(id: String, name: String, argumente: JSONWert?) {
        self.id = id
        self.name = name
        self.argumente = argumente
    }
}

public struct Modellantwort: Sendable, Equatable {
    public let text: String
    public let rufe: [Werkzeugruf]
    /// Die Nachricht im Wortlaut, für den Verlauf.
    public let roh: JSONWert
    public init(text: String, rufe: [Werkzeugruf], roh: JSONWert) {
        self.text = text
        self.rufe = rufe
        self.roh = roh
    }
}

public protocol Denker: Sendable {
    func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort
    /// Meldet jeden Aufruf über `sofort`, sobald er feststeht, und am Ende die ganze Antwort.
    func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort
}

extension Denker {
    /// Ohne Strom steht alles erst am Ende fest. Claude bleibt mit Absicht dabei:
    /// Eine Antwort kann dort noch mittendrin zurückgezogen werden, und dann
    /// gelten auch die Aufrufe davor nicht mehr.
    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort {
        let a = try await antworten(nachrichten, werkzeuge: werkzeuge)
        a.rufe.forEach(sofort)
        return a
    }
}

public struct Modellfehler: LocalizedError, Equatable {
    public let text: String
    /// Antwortcode des Servers, wenn es einen gab.
    public let code: Int?
    public init(_ text: String, code: Int? = nil) {
        self.text = text
        self.code = code
    }
    public var errorDescription: String? { text }
}

/// Chat-Schnittstelle, wie DeepSeek, Mistral und lokale Server sie sprechen.
public struct ChatModell: Denker {
    public let adresse: String
    public let modell: String
    private let schluessel: String
    private let sitzung: URLSession

    public init(adresse: String, modell: String, schluessel: String, sitzung: URLSession = .shared) {
        self.adresse = adresse
        self.modell = modell
        self.schluessel = schluessel
        self.sitzung = sitzung
    }

    static func ziel(_ adresse: String, pfad: String = "/chat/completions") throws -> (url: URL, lokal: Bool) {
        var a = adresse.trimmingCharacters(in: .whitespaces)
        while a.hasSuffix("/") { a.removeLast() }
        guard let url = URL(string: a + pfad), let host = url.host() else { throw Modellfehler("Die Adresse des Modells stimmt nicht.") }
        let lokal = ["localhost", "127.0.0.1", "::1"].contains(host)
        guard url.scheme == "https" || lokal else { throw Modellfehler("Das Modell muss über https erreichbar sein.") }
        return (url, lokal)
    }

    func koerper(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], strom: Bool = false) -> JSONWert {
        var o: [String: JSONWert] = ["model": .text(modell), "messages": .liste(nachrichten), "max_tokens": 4000, "temperature": 0]
        if !werkzeuge.isEmpty { o["tools"] = .liste(werkzeuge) }
        if strom { o["stream"] = true }
        // Für einen Klick zählt die Antwortzeit. Nur DeepSeek kennt das Feld.
        if adresse.contains("deepseek.com") { o["thinking"] = ["type": "disabled"] }
        return .objekt(o)
    }

    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert]) async throws -> Modellantwort {
        try Self.lesen(await Leitung.senden(try anfrage(koerper(nachrichten, werkzeuge: werkzeuge)), sitzung))
    }

    public func antworten(_ nachrichten: [JSONWert], werkzeuge: [JSONWert], sofort: @Sendable (Werkzeugruf) -> Void) async throws -> Modellantwort {
        try await Leitung.strom(try anfrage(koerper(nachrichten, werkzeuge: werkzeuge, strom: true)), sitzung, ChatLeser(), sofort: sofort)
    }

    private func anfrage(_ koerper: JSONWert) throws -> URLRequest {
        let (url, lokal) = try Self.ziel(adresse)
        var anfrage = URLRequest(url: url, timeoutInterval: 90)
        anfrage.httpMethod = "POST"
        anfrage.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // An lokale Adressen geht der Schlüssel nie.
        if !lokal {
            guard !schluessel.isEmpty else { throw Modellfehler("Für das Modell fehlt der Schlüssel.") }
            anfrage.setValue("Bearer \(schluessel)", forHTTPHeaderField: "Authorization")
        }
        anfrage.httpBody = try koerper.daten()
        return anfrage
    }

    static func lesen(_ daten: Data) throws -> Modellantwort {
        guard let w = try? JSONWert.lesen(daten), let n = w["choices"]?.alsListe?.first?["message"] else {
            throw Modellfehler("Die Antwort des Modells ist nicht lesbar.")
        }
        let rufe = (n["tool_calls"]?.alsListe ?? []).compactMap { r -> Werkzeugruf? in
            guard let id = r["id"]?.alsText, let name = r["function"]?["name"]?.alsText else { return nil }
            let a = r["function"]?["arguments"]
            // Abgeschnittenes JSON bleibt `nil` und wird dem Modell als Fehler gemeldet.
            let argumente = a?.alsText.flatMap { try? JSONWert.lesen(Data($0.utf8)) } ?? (a?.alsText == nil ? a : nil)
            return Werkzeugruf(id: id, name: name, argumente: argumente)
        }
        let text = n["content"]?.alsText ?? ""
        var roh: [String: JSONWert] = ["role": "assistant", "content": .text(text)]
        if let t = n["tool_calls"], case .liste(let l) = t, !l.isEmpty { roh["tool_calls"] = t }
        return Modellantwort(text: text.trimmingCharacters(in: .whitespacesAndNewlines), rufe: rufe, roh: .objekt(roh))
    }
}

/// Schickt Anfragen und übersetzt Fehler. Wiederholt nur, was vorübergeht.
enum Leitung {
    static func senden(_ anfrage: URLRequest, _ sitzung: URLSession) async throws -> Data {
        var versuch = 0
        while true {
            versuch += 1
            let daten: Data
            let antwort: URLResponse
            do {
                (daten, antwort) = try await sitzung.data(for: anfrage)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                guard versuch < 3 else { throw Modellfehler("Ich erreiche das Modell nicht.") }
                try await Task.sleep(for: .milliseconds(400 * versuch))
                continue
            }
            let code = (antwort as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) { return daten }
            try await abwarten(code, daten, versuch)
        }
    }

    /// Wartet, wenn ein neuer Versuch lohnt; sonst sagt der Fehler, woran es liegt.
    static func abwarten(_ code: Int, _ daten: Data, _ versuch: Int) async throws {
        let w = try? JSONWert.lesen(daten)
        let kennung = w?["error"]?["code"]?.alsText ?? ""
        let grund = w?["error"]?["message"]?.alsText ?? w?["detail"]?.alsText ?? "Fehler \(code)"
        if let f = bekannt(kennung, grund) { throw Modellfehler(f, code: code) }
        if code == 429 || code >= 500, versuch < 3 {
            try await Task.sleep(for: .seconds(versuch))
            return
        }
        switch code {
        case 401, 403: throw Modellfehler("Das Modell nimmt den Schlüssel nicht an.", code: code)
        case 402: throw Modellfehler("Das Guthaben beim Modellanbieter ist aufgebraucht.", code: code)
        case 429: throw Modellfehler("Das Modell ist gerade überlastet.", code: code)
        default: throw Modellfehler("Das Modell lehnt die Anfrage ab: \(gekuerzt(grund, 160))", code: code)
        }
    }

    static func bekannt(_ kennung: String, _ grund: String) -> String? {
        switch kennung {
        case "insufficient_quota": "Das Guthaben beim Modellanbieter ist aufgebraucht."
        case "subscription_sharing_usage_limit_exceeded": "Dein ChatGPT-Kontingent für Ghost ist erreicht. In den ChatGPT-Einstellungen unter Nutzung kannst du es ansehen und ändern."
        case "subscription_sharing_user_not_eligible": "Mit diesem ChatGPT-Konto geht das nicht. Nimm ein anderes Konto oder einen API-Schlüssel."
        case "subscription_sharing_invalid_user": "Die Anmeldung bei ChatGPT gilt nicht mehr. Melde dich in den Einstellungen neu an."
        default: grund.contains("credit balance is too low") ? "Das Guthaben beim Modellanbieter ist aufgebraucht." : nil
        }
    }
}

/// Was beim Anbieter vorgezeigt wird: Schlüssel oder Token einer Anmeldung.
public enum Ausweis: Sendable, Equatable {
    case schluessel(String)
    case konto(String)

    var wert: String {
        switch self {
        case .schluessel(let s), .konto(let s): s
        }
    }
}

extension Einstellungen {
    /// Nur eine eigene Adresse ist frei wählbar, sonst ginge ein Schlüssel an den falschen Server.
    public var ziel: String { anbieter == .eigener ? adresse : anbieter.vorgabe.adresse }

    public func denker(_ ausweis: Ausweis, sitzung: URLSession = .shared) -> any Denker {
        switch anbieter {
        case .claude: ClaudeModell(adresse: ziel, modell: modell, ausweis: ausweis, sitzung: sitzung)
        case .openai: ResponsesModell(adresse: ziel, modell: modell, ausweis: ausweis, sitzung: sitzung)
        case .deepseek, .mistral, .eigener: ChatModell(adresse: ziel, modell: modell, schluessel: ausweis.wert, sitzung: sitzung)
        }
    }

    /// Die Modelle, die der Anbieter diesem Zugang anbietet.
    public func modelle(_ ausweis: Ausweis, sitzung: URLSession = .shared) async throws -> [String] {
        let (url, lokal) = try ChatModell.ziel(ziel, pfad: anbieter == .claude ? "/models?limit=100" : "/models")
        var a = URLRequest(url: url, timeoutInterval: 20)
        if anbieter == .claude { ClaudeModell.ausweisen(&a, ausweis) } else if !lokal, !ausweis.wert.isEmpty {
            a.setValue("Bearer \(ausweis.wert)", forHTTPHeaderField: "Authorization")
        }
        return Self.modelle(in: try await Leitung.senden(a, sitzung))
    }

    static func modelle(in daten: Data) -> [String] {
        guard let w = try? JSONWert.lesen(daten) else { return [] }
        // Mit ChatGPT-Konto kommt eine andere Liste als mit Schlüssel.
        if let m = w["models"]?.alsListe { return m.filter { $0["visibility"]?.alsText == "list" }.compactMap { $0["slug"]?.alsText } }
        return (w["data"]?.alsListe ?? []).compactMap { $0["id"]?.alsText }
    }
}
