import AVFoundation
import CoreAudio
import GhostKern
import Speech

/// Erkennt Sprache auf dem Mac, mit Apples Modell, fest auf Deutsch. Nichts
/// verlässt das Gerät.
public actor Erkenner {
    public static let sprache = Locale(identifier: "de-DE")

    public init() {}

    private static func modul() -> SpeechTranscriber {
        SpeechTranscriber(locale: sprache, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    }

    /// Lädt beim ersten Mal das Sprachmodell von Apple.
    public func vorbereiten(_ fortschritt: @escaping @Sendable (Double) -> Void) async throws {
        guard SpeechTranscriber.isAvailable else { throw Modellfehler("Dieser Mac kann Sprache nicht selbst erkennen.") }
        if let laden = try await AssetInventory.assetInstallationRequest(supporting: [Self.modul()]) {
            let melder = Task {
                while !Task.isCancelled {
                    fortschritt(laden.progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            defer { melder.cancel() }
            try await laden.downloadAndInstall()
        }
        // Einmal leer laufen lassen, damit der erste Satz nicht warten muss.
        _ = try? await erkennen([Float](repeating: 0, count: 16_000))
    }

    public func erkennen(_ proben: [Float]) async throws -> String {
        let m = Self.modul()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m]), let puffer = Self.puffer(proben, format) else {
            throw Modellfehler("Das Audio passt nicht zur Erkennung.")
        }
        let a = SpeechAnalyzer(modules: [m])
        let text = Task {
            var t = ""
            for try await r in m.results where r.isFinal { t += String(r.text.characters) }
            return t
        }
        let (strom, zufuhr) = AsyncStream<AnalyzerInput>.makeStream()
        zufuhr.yield(AnalyzerInput(buffer: puffer))
        zufuhr.finish()
        do {
            if let ende = try await a.analyzeSequence(strom) {
                try await a.finalizeAndFinish(through: ende)
            } else {
                await a.cancelAndFinishNow()
            }
        } catch {
            text.cancel()
            throw error
        }
        return try await text.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func puffer(_ proben: [Float], _ ziel: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let quelle = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Sprachgrenze.rate), channels: 1, interleaved: false),
            let roh = AVAudioPCMBuffer(pcmFormat: quelle, frameCapacity: AVAudioFrameCount(max(proben.count, 1))), let kanal = roh.floatChannelData?[0]
        else { return nil }
        roh.frameLength = AVAudioFrameCount(proben.count)
        proben.withUnsafeBufferPointer { p in
            if let b = p.baseAddress { kanal.update(from: b, count: proben.count) }
        }
        return Umwandler(von: quelle, nach: ziel)?.umwandeln(roh, ende: true)
    }
}

/// Rechnet Audio in ein anderes Format um.
final class Umwandler {
    private let innen: AVAudioConverter
    private let ziel: AVAudioFormat
    private let verhaeltnis: Double

    init?(von: AVAudioFormat, nach: AVAudioFormat) {
        guard let k = AVAudioConverter(from: von, to: nach) else { return nil }
        innen = k
        ziel = nach
        verhaeltnis = nach.sampleRate / von.sampleRate
    }

    func umwandeln(_ b: AVAudioPCMBuffer, ende: Bool = false) -> AVAudioPCMBuffer? {
        guard let aus = AVAudioPCMBuffer(pcmFormat: ziel, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * verhaeltnis) + 1024) else { return nil }
        var gegeben = false
        var fehler: NSError?
        let status = innen.convert(to: aus, error: &fehler) { _, s in
            if gegeben {
                s.pointee = ende ? .endOfStream : .noDataNow
                return nil
            }
            gegeben = true
            s.pointee = .haveData
            return b
        }
        return status == .error ? nil : aus
    }
}

/// Das Mikrofon als Strom von 16-kHz-Proben. Übersteht den Wechsel des
/// Eingabegeräts (Kopfhörer rein oder raus).
public final class Mikrofon: @unchecked Sendable {
    private let schlange = DispatchQueue(label: "ghost.mikrofon")
    private var maschine: AVAudioEngine?
    private var beobachter: (any NSObjectProtocol)?
    private let an: @Sendable ([Float]) -> Void
    private let gestoert: @Sendable () -> Void
    private let geraet: String?

    /// Alle Mikrofone; die Kennung bleibt über Neustarts gleich.
    public static func geraete() -> [(id: String, name: String)] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
            .map { ($0.uniqueID, $0.localizedName) }
    }

    private static func nummer(_ kennung: String) -> AudioDeviceID? {
        var adresse = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid = kennung as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var groesse = UInt32(MemoryLayout<AudioDeviceID>.size)
        let s = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &adresse, UInt32(MemoryLayout<CFString>.size), $0, &groesse, &id)
        }
        return s == noErr && id != kAudioObjectUnknown ? id : nil
    }

    public init(geraet: String? = nil, gestoert: @escaping @Sendable () -> Void, _ an: @escaping @Sendable ([Float]) -> Void) {
        self.an = an
        self.gestoert = gestoert
        self.geraet = geraet
    }

    public func starten() { schlange.async { self.neu(versuche: 5) } }

    public func stoppen() { schlange.async { self.ab() } }

    private func ab() {
        if let b = beobachter { NotificationCenter.default.removeObserver(b) }
        beobachter = nil
        maschine?.inputNode.removeTap(onBus: 0)
        maschine?.stop()
        maschine = nil
    }

    private func neu(versuche: Int) {
        ab()
        let m = AVAudioEngine()
        // Ist das gewählte Mikrofon abgezogen, gilt das von macOS.
        if let geraet, var id = Self.nummer(geraet), let einheit = m.inputNode.audioUnit {
            AudioUnitSetProperty(
                einheit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = m.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let ziel = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Sprachgrenze.rate), channels: 1, interleaved: false),
            let u = Umwandler(von: format, nach: ziel)
        else { return nochmal(versuche) }
        m.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [an] b, _ in
            guard let aus = u.umwandeln(b), let k = aus.floatChannelData?[0], aus.frameLength > 0 else { return }
            an(Array(UnsafeBufferPointer(start: k, count: Int(aus.frameLength))))
        }
        beobachter = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: m, queue: nil) { [weak self] _ in
            self?.schlange.asyncAfter(deadline: .now() + 0.3) { self?.neu(versuche: 5) }
        }
        maschine = m
        do {
            m.prepare()
            try m.start()
        } catch {
            nochmal(versuche)
        }
    }

    private func nochmal(_ versuche: Int) {
        guard versuche > 0 else { return gestoert() }
        schlange.asyncAfter(deadline: .now() + 1) { self.neu(versuche: versuche - 1) }
    }
}

public enum Aufnahme {
    /// 16-kHz-Mono-Datei als Proben, für Versuche ohne Mikrofon.
    public static func lesen(_ pfad: String) throws -> [Float] {
        let d = try AVAudioFile(forReading: URL(fileURLWithPath: pfad), commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let b = AVAudioPCMBuffer(pcmFormat: d.processingFormat, frameCapacity: AVAudioFrameCount(d.length)) else { return [] }
        try d.read(into: b)
        guard let k = b.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: k, count: Int(b.frameLength)))
    }
}
