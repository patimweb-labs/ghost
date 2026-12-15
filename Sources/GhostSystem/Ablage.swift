import AppKit
import ApplicationServices
import AVFoundation
import GhostKern
import Security

public enum Rechte {
    public static var bedienungshilfen: Bool { AXIsProcessTrusted() }
    public static var bildschirm: Bool { CGPreflightScreenCaptureAccess() }
    public static var mikrofon: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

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
    private static let suche: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.weppelmann.ghost", kSecAttrAccount as String: "modell-schluessel",
    ]

    public static func lesen(_ anbieter: Anbieter) -> String? {
        if let name = anbieter.piName {
            let datei = URL(fileURLWithPath: NSHomeDirectory() + "/.pi/agent/auth.json")
            return (try? Data(contentsOf: datei)).flatMap { piSchluessel(name, in: $0) }
        }
        var s = suche
        s[kSecReturnData as String] = true
        var fund: CFTypeRef?
        guard SecItemCopyMatching(s as CFDictionary, &fund) == errSecSuccess, let d = fund as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func sichern(_ wert: String) -> Bool {
        SecItemDelete(suche as CFDictionary)
        guard !wert.isEmpty else { return true }
        var s = suche
        s[kSecValueData as String] = Data(wert.utf8)
        return SecItemAdd(s as CFDictionary, nil) == errSecSuccess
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
