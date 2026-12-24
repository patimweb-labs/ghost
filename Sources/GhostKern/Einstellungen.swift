import Foundation

/// Womit sich Ghost beim Anbieter ausweist.
public enum Zugang: String, Codable, Sendable, CaseIterable {
    /// Anmeldung im Browser: ChatGPT-Abo oder Claude Console.
    case konto
    /// Eigener API-Schlüssel im Schlüsselbund.
    case schluessel
    /// Schlüssel aus der Anmeldung des pi-Agenten, wird nie kopiert.
    case pi
}

public enum Anbieter: String, Codable, Sendable, CaseIterable {
    case deepseek, claude, openai, mistral, eigener

    public var titel: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .claude: "Claude"
        case .openai: "OpenAI"
        case .mistral: "Mistral"
        case .eigener: "Eigene Adresse oder lokales Modell"
        }
    }

    /// Der erste Zugang ist die Vorgabe. DeepSeek und Mistral bieten fremden
    /// Programmen keine Anmeldung per Konto an.
    public var zugaenge: [Zugang] {
        switch self {
        case .deepseek, .mistral: [.pi, .schluessel]
        case .claude, .openai: [.konto, .schluessel]
        case .eigener: [.schluessel]
        }
    }

    public func titel(_ z: Zugang) -> String {
        switch (self, z) {
        case (.openai, .konto): "ChatGPT-Konto"
        case (.claude, .konto): "Claude-Console-Konto"
        case (_, .konto): "Konto"
        case (_, .schluessel): "API-Schlüssel"
        case (_, .pi): "Anmeldung von pi"
        }
    }

    public var schluesselseite: String? {
        switch self {
        case .deepseek: "https://platform.deepseek.com/api_keys"
        case .claude: "https://platform.claude.com/keys/api-keys"
        case .openai: "https://platform.openai.com/api-keys"
        case .mistral: "https://console.mistral.ai/api-keys"
        case .eigener: nil
        }
    }

    public var vorgabe: (adresse: String, modell: String) {
        switch self {
        case .deepseek: ("https://api.deepseek.com/v1", "deepseek-flash")
        case .claude: ("https://api.anthropic.com/v1", "claude-opus-5-5")
        case .openai: ("https://api.openai.com/v1", "gpt-6.2-sol")
        case .mistral: ("https://api.mistral.ai/v1", "mistral-large-latest")
        case .eigener: ("http://localhost:11434/v1", "")
        }
    }
}

/// Wie flott Ghosts Zeiger fährt. Das Modell denkt davon nicht schneller.
public enum Handtempo: String, Codable, Sendable, CaseIterable {
    case ruhig, normal, schnell

    public var faktor: Double {
        switch self {
        case .ruhig: 2
        case .normal: 1
        case .schnell: 0.3
        }
    }
}

public enum Themenwahl: String, Codable, Sendable, CaseIterable {
    case system, hell, dunkel, mono
}

/// Womit man statt des Weckworts ruft: kurz antippen.
public enum Sprechtaste: String, Codable, Sendable, CaseIterable {
    case rechteBefehl, rechteWahl, keine

    public var titel: String {
        switch self {
        case .rechteBefehl: "Rechte Befehlstaste ⌘"
        case .rechteWahl: "Rechte Wahltaste ⌥"
        case .keine: "Keine"
        }
    }
}

public struct Einstellungen: Codable, Sendable, Equatable {
    public var anbieter: Anbieter = .deepseek
    public var zugang: Zugang = .pi
    public var adresse: String = Anbieter.deepseek.vorgabe.adresse
    public var modell: String = Anbieter.deepseek.vorgabe.modell
    /// Maus und Tastatur. Ab Werk aus, der Nutzer schaltet es bei der Einrichtung ein.
    public var bedienen = false
    public var weckwort = "Ghost"
    public var gelernt: [String] = []
    public var spricht = true
    public var stimme: String?
    public var thema: Themenwahl = .system
    public var hoechstensSchritte = 40
    /// Kennung des Mikrofons; leer heißt: was in macOS eingestellt ist.
    public var mikrofon: String?
    /// So viele Sekunden hört Ghost nach dem Rufen und nach einer Antwort weiter zu.
    public var geduld = 7.0
    /// So viele Sekunden Stille beenden einen Satz.
    public var sprechpause = 0.75
    public var sprechtaste: Sprechtaste = .rechteBefehl
    public var tempo = 0.54
    public var toene = true
    public var leuchtrahmen = true
    public var handtempo: Handtempo = .normal
    /// In der Sprechpause schon hinsehen und überlegen.
    public var vorarbeiten = true
    /// Was Ghost über den Nutzer wissen soll. Geht mit jedem Auftrag ans Modell.
    public var hinweise = ""
    /// Weitere Programme, in denen Ghost vor dem Absenden fragt.
    public var nachfragen: [String] = []

    public static let geduldGrenzen = 3.0...20.0
    public static let pausenGrenzen = 0.4...2.0
    public static let tempoGrenzen = 0.4...0.7
    public static let schrittGrenzen = 10...100
    public var sperrliste = [
        "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop", "de.weppelmann.ghost",
    ]

    public init() {}

    /// Fehlende Felder bekommen die Vorgabe: alte Dateien bleiben lesbar.
    public init(from decoder: any Decoder) throws {
        let v = Einstellungen()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func l<T: Decodable>(_ k: CodingKeys, _ vorgabe: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } ?? vorgabe }
        anbieter = l(.anbieter, v.anbieter)
        zugang = l(.zugang, v.zugang)
        if !anbieter.zugaenge.contains(zugang) { zugang = anbieter.zugaenge.first ?? .schluessel }
        adresse = l(.adresse, v.adresse)
        modell = l(.modell, v.modell)
        bedienen = l(.bedienen, v.bedienen)
        weckwort = l(.weckwort, v.weckwort)
        gelernt = l(.gelernt, v.gelernt)
        spricht = l(.spricht, v.spricht)
        stimme = l(.stimme, v.stimme)
        thema = l(.thema, v.thema)
        hoechstensSchritte = l(.hoechstensSchritte, v.hoechstensSchritte)
        sperrliste = l(.sperrliste, v.sperrliste)
        mikrofon = l(.mikrofon, v.mikrofon)
        geduld = Self.begrenzt(l(.geduld, v.geduld), Self.geduldGrenzen)
        sprechpause = Self.begrenzt(l(.sprechpause, v.sprechpause), Self.pausenGrenzen)
        sprechtaste = l(.sprechtaste, v.sprechtaste)
        tempo = Self.begrenzt(l(.tempo, v.tempo), Self.tempoGrenzen)
        toene = l(.toene, v.toene)
        leuchtrahmen = l(.leuchtrahmen, v.leuchtrahmen)
        handtempo = l(.handtempo, v.handtempo)
        vorarbeiten = l(.vorarbeiten, v.vorarbeiten)
        hinweise = l(.hinweise, v.hinweise)
        nachfragen = l(.nachfragen, v.nachfragen)
        hoechstensSchritte = Self.begrenzt(hoechstensSchritte, Self.schrittGrenzen)
    }
}

extension Einstellungen {
    static func begrenzt<T: Comparable>(_ w: T, _ g: ClosedRange<T>) -> T { min(max(w, g.lowerBound), g.upperBound) }
}

/// Liest den Schlüssel eines Anbieters aus der Anmeldedatei des pi-Agenten.
public func piSchluessel(_ name: String, in daten: Data) -> String? {
    guard let w = try? JSONWert.lesen(daten), w[name]?["type"]?.alsText == "api_key" else { return nil }
    return w[name]?["key"]?.alsText.flatMap { $0.isEmpty ? nil : $0 }
}
