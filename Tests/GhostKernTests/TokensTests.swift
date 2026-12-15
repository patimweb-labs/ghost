import Foundation
import Testing

@testable import GhostKern

@Test("Jede benutzte Farbe und jedes Maß gibt es in allen Themes", arguments: ["light", "dark", "mono"])
func tokensVollstaendig(_ thema: String) throws {
    let ordner = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../tokens").standardized
    let dateien = try ["primitives", "theme-\(thema)", "buehne"].map { try Data(contentsOf: ordner.appendingPathComponent("\($0).tokens.json")) }
    let t = try Tokens(dateien)
    for f in Farbe.allCases { #expect(t.farbe(f.rawValue) != nil, "\(f.rawValue) fehlt in \(thema)") }
    for m in Mass.allCases { #expect(t.mass(m.rawValue) != nil, "\(m.rawValue) fehlt") }
}

@Test func eigeneStimmeUnterbrichtNicht() {
    let w = Weckwort()
    #expect(unterbricht("Safari ist offen stopp", eigenes: "Safari ist offen.", weckwort: w))
    #expect(!unterbricht("Sag einfach stopp", eigenes: "Sag einfach stopp.", weckwort: w))
    #expect(unterbricht("Safari ist hey Ghost", eigenes: "Safari ist offen.", weckwort: w))
    #expect(!unterbricht("Safari ist offen", eigenes: "Safari ist offen.", weckwort: w))
}
