import CryptoKit
import Foundation

/// „Sign in with ChatGPT“ für quelloffene Programme: Autorisierung mit PKCE
/// über den Systembrowser und eine Rückadresse auf diesem Rechner.
public struct Anmeldeversuch: Sendable {
    public static let aussteller = "https://auth.openai.com"
    public static let tokenziel = "https://auth.openai.com/api/accounts/oauth/token"
    public static let ressource = "https://api.openai.com/v1"
    public static let planrecht = "chatgpt.tokens.use.direct"
    static let neuling = "dynamic_agent_client"

    public let state: String
    public let nonce: String
    public let pruefer: String
    public let rueckadresse: String
    /// Leer beim ersten Mal; die Kennung kommt dann mit dem Rückruf.
    public let kennung: String?

    public init(port: UInt16, kennung: String?, zufall: () -> String = Anmeldeversuch.zufall) {
        state = zufall()
        nonce = zufall()
        pruefer = zufall()
        rueckadresse = "http://127.0.0.1:\(port)/auth/callback"
        self.kennung = kennung
    }

    public static func zufall() -> String {
        base64url(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func ausBase64url(_ t: String) -> Data? {
        var s = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    public func adresse(rechner: String, idToken: String?, mail: String?) -> URL? {
        var w = [
            ("client_id", kennung ?? Self.neuling), ("ext_agent_host_id", rechner), ("response_type", "code"), ("redirect_uri", rueckadresse),
            ("scope", "openid profile email offline_access resource.invoke \(Self.planrecht)"), ("resource", Self.ressource), ("state", state),
            ("nonce", nonce), ("code_challenge_method", "S256"), ("code_challenge", Self.base64url(Data(SHA256.hash(data: Data(pruefer.utf8))))),
        ]
        if kennung == nil { w.append(("agent_name_hint", "Ghost")) } else {
            if let idToken { w.append(("id_token_hint", idToken)) }
            if let mail { w.append(("login_hint", mail)) }
        }
        return URL(string: "\(Self.aussteller)/api/accounts/authorize?" + formular(w))
    }

    /// Prüft den Rückruf und liefert Code und Kennung.
    public func rueckruf(_ pfad: String) throws -> (code: String, kennung: String) {
        guard let c = URLComponents(string: pfad), c.path == "/auth/callback" else { throw Modellfehler("Die Anmeldung kam nicht richtig zurück.") }
        func w(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        guard w("state") == state else { throw Modellfehler("Die Anmeldung gehört nicht zu diesem Versuch.") }
        if let f = w("error") { throw Modellfehler(f == "access_denied" ? "Du hast die Anmeldung abgelehnt." : "ChatGPT meldet einen Fehler: \(gekuerzt(f, 80))") }
        guard let code = w("code"), let k = w("client_id") ?? kennung, k != Self.neuling else { throw Modellfehler("Die Anmeldung ist unvollständig.") }
        if let kennung, kennung != k { throw Modellfehler("Die Anmeldung gehört zu einem anderen Konto.") }
        return (code, k)
    }

    /// Prüft den Inhalt des ID-Tokens. Die Unterschrift prüft, wer es lädt.
    public static func pruefen(_ anspruch: JSONWert, kennung: String, nonce: String?, jetzt: Date) -> Bool {
        let fuer = anspruch["aud"]?.alsListe?.compactMap(\.alsText) ?? [anspruch["aud"]?.alsText].compactMap { $0 }
        return anspruch["iss"]?.alsText == aussteller && fuer.contains(kennung) && (anspruch["exp"]?.alsZahl ?? 0) > jetzt.timeIntervalSince1970
            && (nonce == nil || anspruch["nonce"]?.alsText == nonce) && anspruch["sub"]?.alsText?.isEmpty == false
    }
}

/// `application/x-www-form-urlencoded`, auch für Abfragen.
public func formular(_ w: [(String, String)]) -> String {
    let frei = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return w.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: frei) ?? "")" }.joined(separator: "&")
}
