import Foundation

public enum Anbieter: String, Codable, Sendable, CaseIterable {
    /// DeepSeek mit dem Schlüssel, den der pi-Agent schon hat.
    case deepseekAusPi
    case mistralAusPi
    case eigener

    public var titel: String {
        switch self {
        case .deepseekAusPi: "DeepSeek (Anmeldung von pi)"
        case .mistralAusPi: "Mistral (Anmeldung von pi)"
        case .eigener: "Eigene Adresse oder lokales Modell"
        }
    }

    public var piName: String? {
        switch self {
        case .deepseekAusPi: "deepseek"
        case .mistralAusPi: "mistral"
        case .eigener: nil
        }
    }

    public var vorgabe: (adresse: String, modell: String) {
        switch self {
        case .deepseekAusPi: ("https://api.deepseek.com/v1", "deepseek-flash")
        case .mistralAusPi: ("https://api.mistral.ai/v1", "mistral-large-latest")
        case .eigener: ("http://localhost:11434/v1", "")
        }
    }
}

public enum Themenwahl: String, Codable, Sendable, CaseIterable {
    case system, hell, dunkel, mono
}

public struct Einstellungen: Codable, Sendable, Equatable {
    public var anbieter: Anbieter = .deepseekAusPi
    public var adresse: String = Anbieter.deepseekAusPi.vorgabe.adresse
    public var modell: String = Anbieter.deepseekAusPi.vorgabe.modell
    /// Maus und Tastatur. Ab Werk aus, der Nutzer schaltet es bei der Einrichtung ein.
    public var bedienen = false
    public var weckwort = "Ghost"
    public var gelernt: [String] = []
    public var spricht = true
    public var stimme: String?
    public var thema: Themenwahl = .system
    public var hoechstensSchritte = 40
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
    }
}

/// Liest den Schlüssel eines Anbieters aus der Anmeldedatei des pi-Agenten.
public func piSchluessel(_ name: String, in daten: Data) -> String? {
    guard let w = try? JSONWert.lesen(daten), w[name]?["type"]?.alsText == "api_key" else { return nil }
    return w[name]?["key"]?.alsText.flatMap { $0.isEmpty ? nil : $0 }
}
