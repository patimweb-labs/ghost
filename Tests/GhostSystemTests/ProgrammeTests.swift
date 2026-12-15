import Foundation
import Testing
@testable import GhostSystem

@Test("Programme werden unter ihrem deutschen Namen gefunden", .enabled(if: Locale.preferredLanguages.first?.hasPrefix("de") == true))
func deutscheNamen() {
    #expect(Programme.finden("Systemeinstellungen")?.buendel == "com.apple.systempreferences")
    #expect(Programme.finden("Rechner")?.buendel == "com.apple.calculator")
}

@Test("Quelltext geht nur im Editor auf, Programme nie")
func quelltextNurImEditor() throws {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: ordner) }
    for n in ["a.py", "b.sh", "c.pkg", "d.webloc"] { try Data().write(to: ordner.appendingPathComponent(n)) }
    func geht(_ n: String, _ editor: Bool) -> Bool { (try? Programme.ziel(ordner.path + "/" + n, imEditor: editor)) != nil }
    #expect(geht("a.py", true) && geht("b.sh", true))
    #expect(!geht("a.py", false) && !geht("b.sh", false))
    #expect(!geht("c.pkg", true) && !geht("d.webloc", true))
}

@Test("Der Dateiinhalt kommt nur aus Editoren, nie aus versteckten Dateien oder Schlüsseln")
func quelltextBeimOeffnen() throws {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: ordner) }
    for n in ["a.py", ".env", "b.pem"] { try Data("x = 1".utf8).write(to: ordner.appendingPathComponent(n)) }
    #expect(Programme.quelltext(ordner.path + "/a.py", in: "com.microsoft.VSCode") == "x = 1")
    #expect(Programme.quelltext(ordner.path + "/a.py", in: "com.apple.Safari") == nil)
    #expect(Programme.quelltext(ordner.path + "/.env", in: "com.microsoft.VSCode") == nil)
    #expect(Programme.quelltext(ordner.path + "/b.pem", in: "com.microsoft.VSCode") == nil)
}
