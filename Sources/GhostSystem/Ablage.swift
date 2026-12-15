import AppKit
import ApplicationServices
import AVFoundation
import GhostKern
import Security

public enum Rechte {
    public static var bedienungshilfen: Bool { AXIsProcessTrusted() }
    public static var bildschirm: Bool { CGPreflightScreenCaptureAccess() }
    public static var mikrofon: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Bei gesperrtem Mac tut Ghost nichts, sonst könnte jeder im Raum ihn rufen.
    public static var gesperrt: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    public static func mikrofonErbitten() async -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { return await AVCaptureDevice.requestAccess(for: .audio) }
        if !mikrofon { oeffnen("Privacy_Microphone") }
        return mikrofon
    }

    public static func bedienungshilfenErbitten() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        oeffnen("Privacy_Accessibility")
    }

    public static func bildschirmErbitten() {
        if !CGRequestScreenCaptureAccess() { oeffnen("Privacy_ScreenCapture") }
    }

    private static func oeffnen(_ bereich: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(bereich)") { NSWorkspace.shared.open(u) }
    }
}

/// Der eigene Schlüssel steht nur im Schlüsselbund. Der von pi wird bei Bedarf
/// aus dessen Anmeldung gelesen und nirgends kopiert.
public enum Schluessel {
    private static func suche(_ fach: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.weppelmann.ghost", kSecAttrAccount as String: fach]
    }

    private static func fach(_ a: Anbieter) -> String { a == .eigener ? "modell-schluessel" : "schluessel-\(a.rawValue)" }

    public static func lesen(_ anbieter: Anbieter, _ zugang: Zugang) -> String? {
        guard zugang == .pi else { return laden(fach(anbieter)) }
        let datei = URL(fileURLWithPath: NSHomeDirectory() + "/.pi/agent/auth.json")
        return (try? Data(contentsOf: datei)).flatMap { piSchluessel(anbieter.rawValue, in: $0) }
    }

    public static func sichern(_ wert: String, _ anbieter: Anbieter) -> Bool { ablegen(wert, fach(anbieter)) }

    static func laden(_ fach: String) -> String? {
        var s = suche(fach)
        s[kSecReturnData as String] = true
        var fund: CFTypeRef?
        guard SecItemCopyMatching(s as CFDictionary, &fund) == errSecSuccess, let d = fund as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func ablegen(_ wert: String, _ fach: String) -> Bool {
        SecItemDelete(suche(fach) as CFDictionary)
        guard !wert.isEmpty else { return true }
        var s = suche(fach)
        s[kSecValueData as String] = Data(wert.utf8)
        return SecItemAdd(s as CFDictionary, nil) == errSecSuccess
    }

    /// Holt, was der gewählte Zugang gerade vorzeigen kann.
    public static func ausweis(_ e: Einstellungen) async throws -> Ausweis {
        switch (e.anbieter, e.zugang) {
        case (.openai, .konto): return .konto(try await ChatGPT.shared.token())
        case (.claude, .konto): return .konto(try await ClaudeKonto.token())
        default: return .schluessel(lesen(e.anbieter, e.zugang) ?? "")
        }
    }
}

public enum Einstellungsdatei {
    private static let datei = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Ghost/ghost.json")

    public static func lesen() -> Einstellungen {
        (try? Data(contentsOf: datei)).flatMap { try? JSONDecoder().decode(Einstellungen.self, from: $0) } ?? Einstellungen()
    }

    public static func sichern(_ e: Einstellungen) throws {
        try FileManager.default.createDirectory(at: datei.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(e).write(to: datei, options: .atomic)
    }
}

/// Bedienhinweise: was Ghost mitbringt, dann was der Nutzer selbst abgelegt hat.
public enum Wissensablage {
    public static let eigene = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Ghost/programme")

    public static func lesen() -> Programmwissen {
        let im = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/programme")
        let mit = FileManager.default.fileExists(atPath: im.path) ? im : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("programme")
        return Programmwissen([mit, eigene].flatMap(dateien))
    }

    static func dateien(_ ordner: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

/// Die letzten Messungen, eine je Zeile. Bleibt auf dem Mac und enthält nur Zeiten und Zähler.
public enum Messprotokoll {
    private static let datei = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Ghost/messung.jsonl")

    public static func anhaengen(_ m: Messung, datei: URL? = nil, hoechstens: Int = 200) throws {
        let ziel = datei ?? self.datei
        let k = JSONEncoder()
        k.dateEncodingStrategy = .iso8601withFractionalSeconds
        k.outputFormatting = .sortedKeys
        let neu = String(decoding: try k.encode(m), as: UTF8.self)
        let alt = (try? String(contentsOf: ziel, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        try FileManager.default.createDirectory(at: ziel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ((alt + [neu]).suffix(hoechstens).joined(separator: "\n") + "\n").write(to: ziel, atomically: true, encoding: .utf8)
    }
}

extension JSONEncoder.DateEncodingStrategy {
    fileprivate static var iso8601withFractionalSeconds: Self {
        .custom { d, e in
            var c = e.singleValueContainer()
            try c.encode(d.formatted(.iso8601.year().month().day().timeZone(separator: .omitted).time(includingFractionalSeconds: true)))
        }
    }
}
