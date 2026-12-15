import Foundation
import GhostKern
import Testing
@testable import GhostSystem

@Test("Das Protokoll behält nur die letzten Messungen")
func protokollBegrenzt() throws {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    let datei = ordner.appendingPathComponent("messung.jsonl")
    for _ in 0..<5 {
        var m = Messung(gesprochen: Date())
        m.beenden(.fertig)
        try Messprotokoll.anhaengen(m, datei: datei, hoechstens: 3)
    }
    let zeilen = try String(contentsOf: datei, encoding: .utf8).split(separator: "\n")
    #expect(zeilen.count == 3)
    #expect(zeilen.allSatisfy { $0.contains("\"ausgang\":\"fertig\"") })
}
