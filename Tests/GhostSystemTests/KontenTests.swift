import Foundation
import GhostKern
import Security
import Testing

@testable import GhostSystem

@Test("Unterschrift eines Tokens wird mit n und e geprüft")
func unterschrift() throws {
    let art = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
    let privat = try #require(SecKeyCreateRandomKey(art, nil))
    let offen = try #require(SecKeyCopyPublicKey(privat).flatMap { SecKeyCopyExternalRepresentation($0, nil) } as Data?)
    // PKCS#1: SEQUENCE { INTEGER n (257 Byte mit führender Null), INTEGER e (3 Byte) }
    let n = offen.subdata(in: (offen.count - 5 - 256)..<(offen.count - 5))
    let e = offen.suffix(3)
    let daten = Data("kopf.inhalt".utf8)
    let s = try #require(SecKeyCreateSignature(privat, .rsaSignatureMessagePKCS1v15SHA256, daten as CFData, nil) as Data?)
    #expect(Unterschrift.gueltig(daten, s, n: n, e: Data(e)))
    #expect(!Unterschrift.gueltig(Data("kopf.anders".utf8), s, n: n, e: Data(e)))
}

@Test("Rückruf nimmt nur den eigenen Versuch an")
func rueckrufHorcher() async throws {
    let r = Rueckruf()
    let port = try await r.starten()
    async let pfad = r.warten(state: "richtig")
    try await Task.sleep(for: .milliseconds(100))
    func rufen(_ p: String) async throws -> Int? {
        let u = try #require(URL(string: "http://127.0.0.1:\(port)\(p)"))
        return (try await URLSession.shared.data(from: u).1 as? HTTPURLResponse)?.statusCode
    }
    #expect(try await rufen("/auth/callback?code=x&state=falsch") == 404)
    #expect(try await rufen("/favicon.ico") == 404)
    #expect(try await rufen("/auth/callback?code=c&state=richtig") == 200)
    #expect(try await pfad == "/auth/callback?code=c&state=richtig")
    r.schliessen()
}

@Test("Abbrechen beendet das Warten")
func rueckrufAbbruch() async throws {
    let r = Rueckruf()
    _ = try await r.starten()
    Task {
        try? await Task.sleep(for: .milliseconds(100))
        r.schliessen()
    }
    await #expect(throws: Modellfehler.self) { try await r.warten(state: "s") }
}
