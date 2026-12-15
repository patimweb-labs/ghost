import AppKit
import Foundation
import GhostKern
import Network
import Security

/// Anmeldung mit dem ChatGPT-Konto. Alles liegt in einem Eintrag im Schlüsselbund.
public actor ChatGPT {
    public static let shared = ChatGPT()

    struct Konto: Codable {
        var kennung: String
        var person: String
        var mail: String?
        var idToken: String?
        var zugriff: String?
        var erneuern: String?
        var ablauf = Date.distantPast
        var darf = false
    }

    private static let fach = "chatgpt-konto"
    private var erneuert: Task<String, any Error>?
    private var horcher: Rueckruf?

    private var konto: Konto? {
        get { Schluessel.laden(Self.fach).flatMap { try? JSONDecoder().decode(Konto.self, from: Data($0.utf8)) } }
        set {
            let t = newValue.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
            _ = Schluessel.ablegen(t ?? "", Self.fach)
        }
    }

    /// Bleibt für diesen Mac gleich und verrät nichts über ihn.
    private static var rechner: String {
        if let r = UserDefaults.standard.string(forKey: "rechnerkennung") { return r }
        let r = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(r, forKey: "rechnerkennung")
        return r
    }

    /// Wer angemeldet ist; `nil`, wenn niemand.
    public func wer() -> String? {
        guard let k = konto, k.erneuern != nil, k.darf else { return nil }
        return k.mail ?? "ChatGPT-Konto"
    }

    public func anmelden() async throws {
        horcher?.schliessen()
        let h = Rueckruf()
        horcher = h
        defer {
            h.schliessen()
            if horcher === h { horcher = nil }
        }
        let alt = konto
        let v = Anmeldeversuch(port: try await h.starten(), kennung: alt?.kennung)
        guard let url = v.adresse(rechner: Self.rechner, idToken: alt?.idToken, mail: alt?.mail) else { throw Modellfehler("Die Anmeldeadresse ist ungültig.") }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
        let (code, kennung) = try v.rueckruf(try await h.warten(state: v.state))
        let w = try await Self.holen([
            ("grant_type", "authorization_code"), ("client_id", kennung), ("code", code), ("code_verifier", v.pruefer), ("redirect_uri", v.rueckadresse),
            ("resource", Anmeldeversuch.ressource),
        ])
        guard let id = w["id_token"]?.alsText, let a = try await Unterschrift.ansprueche(id), Anmeldeversuch.pruefen(a, kennung: kennung, nonce: v.nonce, jetzt: Date()),
            let person = a["sub"]?.alsText
        else { throw Modellfehler("Die Anmeldung bei ChatGPT ließ sich nicht bestätigen.") }
        if let alt, alt.person != person { throw Modellfehler("Das ist ein anderes Konto als bisher. Wähle erst „Konto vergessen“.") }
        var k = Konto(kennung: kennung, person: person, mail: a["email"]?.alsText, idToken: id)
        Self.eintragen(w, in: &k)
        konto = k
        guard k.darf else { throw Modellfehler("Du bist angemeldet, hast Ghost aber dein ChatGPT-Kontingent nicht erlaubt.") }
    }

    public func abbrechen() { horcher?.schliessen() }

    /// Ein Token, das noch mindestens zehn Minuten gilt.
    public func token() async throws -> String {
        guard let k = konto, let erneuern = k.erneuern, k.darf else { throw Modellfehler("Melde dich in den Einstellungen mit ChatGPT an.") }
        if let z = k.zugriff, k.ablauf.timeIntervalSinceNow > 600 { return z }
        // Das Erneuerungstoken gilt nur einmal, also nie zweimal zugleich.
        if let erneuert { return try await erneuert.value }
        let t = Task { () throws -> String in
            let w: JSONWert
            do {
                w = try await Self.holen([
                    ("grant_type", "refresh_token"), ("client_id", k.kennung), ("refresh_token", erneuern), ("resource", Anmeldeversuch.ressource),
                ])
            } catch let f as Modellfehler where f.code == 400 || f.code == 401 {
                var leer = k
                (leer.zugriff, leer.erneuern) = (nil, nil)
                self.konto = leer
                throw Modellfehler("Die Anmeldung bei ChatGPT ist abgelaufen. Melde dich in den Einstellungen neu an.")
            }
            var neu = k
            Self.eintragen(w, in: &neu)
            self.konto = neu
            guard let z = neu.zugriff else { throw Modellfehler("ChatGPT hat kein Token geliefert.") }
            return z
        }
        erneuert = t
        defer { erneuert = nil }
        return try await t.value
    }

    /// Meldet ab; `false`, wenn ChatGPT das Ende nicht bestätigt hat.
    public func abmelden(vergessen: Bool) async -> Bool {
        guard var k = konto else { return true }
        var bestaetigt = true
        if let r = k.erneuern {
            let ziel = (try? await Self.lesen("\(Anmeldeversuch.aussteller)/.well-known/openid-configuration"))?["revocation_endpoint"]?.alsText
            bestaetigt = false
            if let ziel, ziel.hasPrefix("https://auth.openai.com/") {
                bestaetigt = (try? await Self.senden(ziel, [("token", r), ("token_type_hint", "refresh_token"), ("client_id", k.kennung)])) != nil
            }
        }
        (k.zugriff, k.erneuern, k.idToken, k.ablauf) = (nil, nil, nil, .distantPast)
        konto = vergessen ? nil : k
        return bestaetigt
    }

    private static func eintragen(_ w: JSONWert, in k: inout Konto) {
        k.zugriff = w["access_token"]?.alsText
        if let r = w["refresh_token"]?.alsText { k.erneuern = r }
        k.ablauf = Date().addingTimeInterval(w["expires_in"]?.alsZahl ?? 0)
        if let s = w["scope"]?.alsText { k.darf = s.split(separator: " ").contains { $0 == Anmeldeversuch.planrecht } }
    }

    private static func holen(_ felder: [(String, String)]) async throws -> JSONWert {
        guard let w = try? JSONWert.lesen(try await senden(Anmeldeversuch.tokenziel, felder)) else { throw Modellfehler("Die Antwort von ChatGPT ist nicht lesbar.") }
        return w
    }

    private static func senden(_ ziel: String, _ felder: [(String, String)]) async throws -> Data {
        guard let url = URL(string: ziel) else { throw Modellfehler("Die Adresse von ChatGPT ist ungültig.") }
        var a = URLRequest(url: url, timeoutInterval: 30)
        a.httpMethod = "POST"
        a.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        a.httpBody = Data(formular(felder).utf8)
        guard let (d, r) = try? await URLSession.shared.data(for: a), let code = (r as? HTTPURLResponse)?.statusCode else { throw Modellfehler("Ich erreiche ChatGPT nicht.") }
        guard code == 200 else { throw Modellfehler("ChatGPT hat die Anmeldung nicht angenommen.", code: code) }
        return d
    }

    static func lesen(_ ziel: String) async throws -> JSONWert {
        guard let url = URL(string: ziel), let (d, _) = try? await URLSession.shared.data(from: url) else { throw Modellfehler("Ich erreiche ChatGPT nicht.") }
        return try JSONWert.lesen(d)
    }
}

/// Prüft die Unterschrift eines Tokens gegen die öffentlichen Schlüssel von OpenAI.
enum Unterschrift {
    static func ansprueche(_ token: String) async throws -> JSONWert? {
        let t = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard t.count == 3, let kopf = Anmeldeversuch.ausBase64url(t[0]).flatMap({ try? JSONWert.lesen($0) }), kopf["alg"]?.alsText == "RS256",
            let inhalt = Anmeldeversuch.ausBase64url(t[1]).flatMap({ try? JSONWert.lesen($0) }), let unterschrift = Anmeldeversuch.ausBase64url(t[2]),
            let wo = try await ChatGPT.lesen("\(Anmeldeversuch.aussteller)/.well-known/openid-configuration")["jwks_uri"]?.alsText, wo.hasPrefix("https://auth.openai.com/")
        else { return nil }
        let alle = try await ChatGPT.lesen(wo)["keys"]?.alsListe ?? []
        guard let k = alle.first(where: { $0["kid"] == kopf["kid"] && $0["kty"]?.alsText == "RSA" }), let n = k["n"]?.alsText.flatMap(Anmeldeversuch.ausBase64url),
            let e = k["e"]?.alsText.flatMap(Anmeldeversuch.ausBase64url)
        else { return nil }
        return gueltig(Data("\(t[0]).\(t[1])".utf8), unterschrift, n: n, e: e) ? inhalt : nil
    }

    static func gueltig(_ daten: Data, _ unterschrift: Data, n: Data, e: Data) -> Bool {
        let art = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let s = SecKeyCreateWithData(der(0x30, der(0x02, positiv(n)) + der(0x02, positiv(e))) as CFData, art, nil) else { return false }
        return SecKeyVerifySignature(s, .rsaSignatureMessagePKCS1v15SHA256, daten as CFData, unterschrift as CFData, nil)
    }

    private static func positiv(_ d: Data) -> Data { (d.first ?? 0) > 127 ? Data([0]) + d : d }

    private static func der(_ marke: UInt8, _ d: Data) -> Data {
        if d.count < 128 { return Data([marke, UInt8(d.count)]) + d }
        var l: [UInt8] = []
        var n = d.count
        while n > 0 {
            l.insert(UInt8(n & 255), at: 0)
            n >>= 8
        }
        return Data([marke, 0x80 | UInt8(l.count)] + l) + d
    }
}

/// Wartet auf 127.0.0.1 auf genau einen Rückruf des Browsers.
final class Rueckruf: @unchecked Sendable {
    // Alle Felder werden nur auf `reihe` angefasst.
    private let reihe = DispatchQueue(label: "ghost.rueckruf")
    private var horcher: NWListener?
    private var bereit: CheckedContinuation<UInt16, any Error>?
    private var wartet: CheckedContinuation<String, any Error>?
    private var ergebnis: Result<String, any Error>?
    private var state = ""

    func starten() async throws -> UInt16 {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let h = try NWListener(using: p)
        return try await withCheckedThrowingContinuation { c in
            reihe.async {
                self.horcher = h
                self.bereit = c
                h.stateUpdateHandler = { z in
                    switch z {
                    case .ready:
                        if let port = h.port?.rawValue { self.bereit?.resume(returning: port) } else { self.bereit?.resume(throwing: Modellfehler("Die Anmeldung lässt sich nicht starten.")) }
                        self.bereit = nil
                    case .failed, .cancelled:
                        self.bereit?.resume(throwing: Modellfehler("Die Anmeldung lässt sich nicht starten."))
                        self.bereit = nil
                    default: break
                    }
                }
                h.newConnectionHandler = { v in self.annehmen(v) }
                h.start(queue: self.reihe)
            }
        }
    }

    func warten(state: String) async throws -> String {
        try await withCheckedThrowingContinuation { c in
            reihe.async {
                self.state = state
                if let e = self.ergebnis { return c.resume(with: e) }
                self.wartet = c
                self.reihe.asyncAfter(deadline: .now() + 300) { self.fertig(.failure(Modellfehler("Die Anmeldung hat zu lange gedauert."))) }
            }
        }
    }

    func schliessen() {
        reihe.async {
            self.fertig(.failure(Modellfehler("Die Anmeldung wurde abgebrochen.")))
            self.horcher?.cancel()
            // Löst den Kreis aus Horcher und Rückruf.
            self.horcher?.newConnectionHandler = nil
            self.horcher = nil
        }
    }

    private func fertig(_ r: Result<String, any Error>) {
        guard ergebnis == nil else { return }
        ergebnis = r
        wartet?.resume(with: r)
        wartet = nil
    }

    private func annehmen(_ v: NWConnection) {
        v.start(queue: reihe)
        v.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] d, _, _, _ in
            guard let self else { return v.cancel() }
            let zeile = d.map { String(decoding: $0, as: UTF8.self) }?.split(separator: "\r\n").first?.split(separator: " ") ?? []
            let pfad = zeile.count >= 2 && zeile[0] == "GET" ? String(zeile[1]) : ""
            // Nur der eigene Versuch zählt; fremde Aufrufe beenden ihn nicht.
            let passt = pfad.hasPrefix("/auth/callback?") && URLComponents(string: pfad)?.queryItems?.first { $0.name == "state" }?.value == state && !state.isEmpty
            let text = passt ? "Du kannst dieses Fenster schlie&szlig;en und zu Ghost zur&uuml;ckkehren." : "Nicht gefunden."
            let seite = "<!doctype html><meta charset=utf-8><title>Ghost</title><p>\(text)</p>"
            let antwort = "HTTP/1.1 \(passt ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(seite.utf8.count)\r\nConnection: close\r\n\r\n\(seite)"
            v.send(content: Data(antwort.utf8), completion: .contentProcessed { _ in v.cancel() })
            if passt { fertig(.success(pfad)) }
        }
    }
}

/// Claude-Console-Konto über Anthropics eigenes Programm `ant`. Es verwahrt
/// die Anmeldung selbst; Ghost bekommt nur kurzlebige Tokens.
public enum ClaudeKonto {
    public static let einbau = "brew install anthropics/tap/ant"

    public static var programm: URL? {
        ["/opt/homebrew/bin/ant", "/usr/local/bin/ant", NSHomeDirectory() + "/go/bin/ant", NSHomeDirectory() + "/.local/bin/ant"]
            .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    public static func anmelden() async throws {
        guard let p = programm else { throw Modellfehler("Es fehlt das Programm ant von Anthropic.") }
        guard try await laufen(p, ["auth", "login"], hoechstens: 310) != nil else { throw Modellfehler("Die Anmeldung bei Claude hat nicht geklappt.") }
    }

    public static func token() async throws -> String {
        guard let p = programm else { throw Modellfehler("Es fehlt das Programm ant von Anthropic.") }
        let t = try await laufen(p, ["auth", "print-credentials", "--access-token"], hoechstens: 20)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Auch das Java-Programm Ant heißt so und schreibt dann einen Satz.
        guard t.count > 20, !t.contains(where: \.isWhitespace) else { throw Modellfehler("Melde dich in den Einstellungen bei Claude an.") }
        return t
    }

    /// Ausgabe des Programms, `nil` bei einem Fehler. Nichts davon wird protokolliert.
    private static func laufen(_ programm: URL, _ argumente: [String], hoechstens: Double) async throws -> String? {
        let p = Process()
        let aus = Pipe()
        p.executableURL = programm
        p.arguments = argumente
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = aus
        p.standardError = FileHandle.nullDevice
        try p.run()
        let frist = Task {
            try await Task.sleep(for: .seconds(hoechstens))
            p.terminate()
        }
        defer { frist.cancel() }
        let d = await Task.detached { aus.fileHandleForReading.readDataToEndOfFile() }.value
        await Task.detached { p.waitUntilExit() }.value
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
