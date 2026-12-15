import AVFoundation
import GhostKern

/// Ghosts Stimme. Hauptfaden, weil der Synthesizer das verlangt.
@MainActor
public final class Sprecher: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    /// Meldet Anfang und Ende, damit Ghost sich nicht selbst zuhört.
    public var aenderung: (Bool) -> Void = { _ in }
    public private(set) var spricht = false
    public private(set) var text = ""

    public override init() {
        super.init()
        synth.delegate = self
    }

    public static func stimmen() -> [(id: String, name: String)] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("de") }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
            .map { ($0.identifier, $0.name) }
    }

    public func sagen(_ t: String, stimme: String?, tempo: Double) {
        guard !t.isEmpty else { return }
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: t)
        u.voice = stimme.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? Self.stimmen().first.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
        u.rate = Float(tempo)
        text = t
        setzen(true)
        synth.speak(u)
    }

    public func schweigen() {
        guard spricht else { return }
        synth.stopSpeaking(at: .immediate)
        setzen(false)
    }

    private func setzen(_ an: Bool) {
        guard an != spricht else { return }
        spricht = an
        aenderung(an)
    }

    public nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let fertig = u.speechString
        Task { @MainActor in if self.text == fertig { self.setzen(false) } }
    }
}
