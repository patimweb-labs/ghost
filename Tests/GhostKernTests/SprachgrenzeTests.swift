import Foundation
import Testing
@testable import GhostKern

private func sinusProben(_ rahmenzahl: Int, amplitude: Float = 0.1) -> [Float] {
    (0..<(rahmenzahl * Sprachgrenze.rahmen)).map { i in
        Float(sin(2 * Double.pi * 440 * Double(i) / Double(Sprachgrenze.rate))) * amplitude
    }
}

private func stilleProben(_ rahmenzahl: Int) -> [Float] {
    [Float](repeating: 0, count: rahmenzahl * Sprachgrenze.rahmen)
}

private func rauschProben(_ rahmenzahl: Int, amplitude: Float = 0.004) -> [Float] {
    var zustand: UInt32 = 12345
    return (0..<(rahmenzahl * Sprachgrenze.rahmen)).map { _ in
        zustand = 1664525 &* zustand &+ 1013904223
        let zahl = Float(zustand >> 8) / Float(1 << 24) * 2 - 1
        return zahl * amplitude
    }
}

@Test("Sinus löst Beginn, Zwischenstand und Ende aus")
func sinusErkennung() {
    var grenze = Sprachgrenze()
    let erst = grenze.hoere(sinusProben(30))
    let dann = grenze.hoere(stilleProben(30))
    let ereignisse = erst + dann
    let arten = ereignisse.map { e -> String in
        switch e {
        case .beginn: "beginn"
        case .zwischen: "zwischen"
        case .pause: "pause"
        case .ende: "ende"
        case .verworfen: "verworfen"
        }
    }
    #expect(arten.first == "beginn")
    #expect(arten.contains("zwischen"))
    #expect(arten.last == "ende")
    #expect(!arten.contains("verworfen"))
    #expect(!grenze.spricht)
    if case .ende(let audio)? = ereignisse.last {
        #expect(!audio.isEmpty)
    } else {
        Issue.record("Es gab kein Ende.")
    }
}

@Test("Kurzes Knacken wird verworfen")
func kurzesKnacken() {
    var grenze = Sprachgrenze()
    let erst = grenze.hoere(sinusProben(3))
    let dann = grenze.hoere(stilleProben(30))
    let ereignisse = erst + dann
    #expect(ereignisse.contains(.beginn))
    #expect(ereignisse.contains(.verworfen))
    let hatEnde = ereignisse.contains { e in
        if case .ende = e { return true }
        return false
    }
    #expect(!hatEnde)
    #expect(!grenze.spricht)
}

@Test("Gleichmäßiges leises Rauschen löst nichts aus")
func leisesRauschen() {
    var grenze = Sprachgrenze()
    let ereignisse = grenze.hoere(rauschProben(200))
    #expect(ereignisse.isEmpty)
    #expect(!grenze.spricht)
}

@Test("Stille allein löst nichts aus")
func stilleAllein() {
    var grenze = Sprachgrenze()
    let ereignisse = grenze.hoere(stilleProben(100))
    #expect(ereignisse.isEmpty)
    #expect(!grenze.spricht)
}

@Test("Leeren verwirft eine angefangene Äußerung")
func leerenVerwirft() {
    var grenze = Sprachgrenze()
    let anfang = grenze.hoere(sinusProben(5))
    #expect(anfang.contains(.beginn))
    grenze.leeren()
    let danach = grenze.hoere(stilleProben(30))
    #expect(danach.isEmpty)
    #expect(!grenze.spricht)
}
