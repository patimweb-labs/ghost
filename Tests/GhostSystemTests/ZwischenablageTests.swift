import AppKit
import Testing
@testable import GhostSystem

/// Auf einer eigenen Ablage, nie auf der des Nutzers.
@Test("Die Zwischenablage kommt zurück, außer jemand hat inzwischen kopiert")
func ablageZurueck() {
    let p = NSPasteboard.withUniqueName()
    defer { p.releaseGlobally() }
    p.clearContents()
    p.setString("meins", forType: .string)
    let l = Zwischenablage.leihen("<p>a &amp; b</p>", html: true, p)
    #expect(p.string(forType: .string) == "a & b")
    #expect(p.string(forType: .html) == "<p>a &amp; b</p>")
    Zwischenablage.zurueck(l, auchNach: 0, p)
    #expect(p.string(forType: .string) == "meins")

    let gelesen = Zwischenablage.leihen("", html: false, p)
    #expect(Zwischenablage.kopiert(seit: gelesen, p) == nil)
    p.clearContents()
    p.setString("aus dem Editor", forType: .string)
    #expect(Zwischenablage.kopiert(seit: gelesen, p) == "aus dem Editor")
    Zwischenablage.zurueck(gelesen, auchNach: 1, p)
    #expect(p.string(forType: .string) == "meins")

    let zweite = Zwischenablage.leihen("x", html: false, p)
    p.clearContents()
    p.setString("neu kopiert", forType: .string)
    Zwischenablage.zurueck(zweite, auchNach: 0, p)
    #expect(p.string(forType: .string) == "neu kopiert")
}
