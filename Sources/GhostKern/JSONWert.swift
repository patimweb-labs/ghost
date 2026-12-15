import Foundation

/// JSON als Summentyp: für Werkzeug-Argumente, Modell-Nachrichten und den
/// cua-Treiber. Zahlen bleiben ganz, wenn sie ganz sind (Fenster-IDs!).
public enum JSONWert: Sendable, Equatable {
    case nichts
    case wahr(Bool)
    case ganz(Int)
    case zahl(Double)
    case text(String)
    case liste([JSONWert])
    case objekt([String: JSONWert])

    public subscript(_ name: String) -> JSONWert? {
        if case .objekt(let o) = self { return o[name] }
        return nil
    }

    public var alsText: String? {
        if case .text(let t) = self { return t }
        return nil
    }

    /// Modelle schreiben Zahlen gern in Anführungszeichen.
    public var alsZahl: Double? {
        switch self {
        case .ganz(let i): Double(i)
        case .zahl(let d): d
        case .text(let t): Double(t.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    public var alsGanz: Int? {
        if case .ganz(let i) = self { return i }
        guard let d = alsZahl, d.isFinite, abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    public var alsWahr: Bool? {
        switch self {
        case .wahr(let b): b
        case .text(let t): ["true": true, "false": false][t.lowercased()]
        default: nil
        }
    }

    public var alsListe: [JSONWert]? {
        if case .liste(let l) = self { return l }
        return nil
    }

    public static func lesen(_ daten: Data) throws -> JSONWert {
        try JSONDecoder().decode(JSONWert.self, from: daten)
    }

    /// Stabil sortiert, damit gleiche Anfragen gleiche Bytes haben (Zwischenspeicher
    /// der Anbieter).
    public func daten() throws -> Data {
        let kodierer = JSONEncoder()
        kodierer.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try kodierer.encode(self)
    }
}

extension JSONWert: Codable {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .nichts
        } else if let b = try? c.decode(Bool.self) {
            self = .wahr(b)
        } else if let i = try? c.decode(Int.self) {
            self = .ganz(i)
        } else if let d = try? c.decode(Double.self) {
            self = .zahl(d)
        } else if let t = try? c.decode(String.self) {
            self = .text(t)
        } else if let l = try? c.decode([JSONWert].self) {
            self = .liste(l)
        } else {
            self = .objekt(try c.decode([String: JSONWert].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .nichts: try c.encodeNil()
        case .wahr(let b): try c.encode(b)
        case .ganz(let i): try c.encode(i)
        case .zahl(let d): try c.encode(d)
        case .text(let t): try c.encode(t)
        case .liste(let l): try c.encode(l)
        case .objekt(let o): try c.encode(o)
        }
    }
}

extension JSONWert: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    public init(stringLiteral value: String) { self = .text(value) }
    public init(integerLiteral value: Int) { self = .ganz(value) }
    public init(booleanLiteral value: Bool) { self = .wahr(value) }
    public init(floatLiteral value: Double) { self = .zahl(value) }
    public init(arrayLiteral elements: JSONWert...) { self = .liste(elements) }
    public init(dictionaryLiteral elements: (String, JSONWert)...) {
        self = .objekt(Dictionary(elements, uniquingKeysWith: { _, neu in neu }))
    }
}
