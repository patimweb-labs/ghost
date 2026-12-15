import AppKit
import GhostKern

/// Findet und öffnet Programme nach gesprochenem Namen.
public enum Programme {
    struct Eintrag: Sendable {
        let url: URL
        let buendel: String?
        let namen: [String]
    }

    /// Programme, die eine Datei nur zum Bearbeiten öffnen.
    static let editoren: Set<String> = [
        "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92", "com.apple.dt.xcode", "com.apple.textedit", "com.sublimetext.4",
    ]

    /// Der Text einer Datei, die eben in einem Editor aufging. Manche Editoren
    /// geben ihn sonst nicht her. Verstecktes und Schlüssel bleiben außen vor.
    static func quelltext(_ adresse: String, in buendel: String?) -> String? {
        guard editoren.contains(buendel?.lowercased() ?? ""), let url = try? ziel(adresse, imEditor: true), url.isFileURL,
              !url.lastPathComponent.hasPrefix("."), !["pem", "key", "p12", "env"].contains(url.pathExtension.lowercased()),
              let groesse = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, groesse < 200_000
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func sammeln() -> [Eintrag] {
        let fm = FileManager.default
        let orte = [
            "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications", "/System/Library/CoreServices",
        ]
        var liste: [Eintrag] = []
        for ort in orte {
            for datei in (try? fm.contentsOfDirectory(atPath: ort)) ?? [] where datei.hasSuffix(".app") {
                if ort.hasSuffix("CoreServices"), datei != "Finder.app" { continue }
                let url = URL(fileURLWithPath: ort).appendingPathComponent(datei)
                let b = Bundle(url: url)
                var namen = [String(datei.dropLast(4)), fm.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")]
                for k in ["CFBundleDisplayName", "CFBundleName"] {
                    if let n = b?.object(forInfoDictionaryKey: k) as? String { namen.append(n) }
                    if let n = b?.localizedInfoDictionary?[k] as? String { namen.append(n) }
                }
                namen += b.map(uebersetzt) ?? []
                liste.append(Eintrag(url: url, buendel: b?.bundleIdentifier, namen: Array(Set(namen))))
            }
        }
        return liste
    }

    /// Der Name in der Sprache des Nutzers. Das Bündel nennt ihn sonst in der
    /// Sprache, in der Ghost gerade läuft.
    private static func uebersetzt(_ b: Bundle) -> [String] {
        guard let sprache = Locale.preferredLanguages.first?.split(separator: "-").first.map(String.init) else { return [] }
        var tafel: [String: Any]?
        if let u = b.url(forResource: "InfoPlist", withExtension: "loctable") {
            tafel = NSDictionary(contentsOf: u)?[sprache] as? [String: Any]
        } else if let p = b.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: sprache) {
            tafel = NSDictionary(contentsOfFile: p) as? [String: Any]
        }
        return ["CFBundleDisplayName", "CFBundleName"].compactMap { tafel?[$0] as? String }
    }

    /// Gesprochene Namen, die auf dem Mac anders heißen.
    private static let rufnamen = [
        "browser": "", "einstellungen": "systemeinstellungen", "chrome": "google chrome", "word": "microsoft word", "excel": "microsoft excel",
        "teams": "microsoft teams", "outlook": "microsoft outlook", "powerpoint": "microsoft powerpoint", "brave": "brave browser",
        "vs code": "visual studio code", "code": "visual studio code", "musik": "musik", "rechner": "rechner", "taschenrechner": "rechner",
    ]

    static func finden(_ name: String) -> Eintrag? {
        var ziel = woerter(name).joined(separator: " ")
        if ziel == "browser", let https = URL(string: "https://example.com"), let b = NSWorkspace.shared.urlForApplication(toOpen: https) {
            return Eintrag(url: b, buendel: Bundle(url: b)?.bundleIdentifier, namen: [])
        }
        let alle = sammeln()
        func suche(_ z: String) -> Eintrag? {
            guard !z.isEmpty else { return nil }
            let eng = z.replacingOccurrences(of: " ", with: "")
            func norm(_ n: String) -> String { woerter(n).joined() }
            return alle.first { $0.namen.contains { norm($0) == eng } }
                ?? alle.first { $0.buendel?.lowercased() == name.lowercased() }
                ?? (eng.count >= 4 ? alle.first { $0.namen.contains { norm($0).hasPrefix(eng) } } : nil)
        }
        if let e = suche(ziel) { return e }
        ziel = rufnamen[ziel] ?? ""
        return suche(ziel)
    }

    public static func gibtEs(_ name: String) -> Bool { finden(name) != nil }

    /// Öffnet und holt nach vorn. Gibt die Prozessnummer und den Namen zurück.
    static func oeffnen(app: String?, adresse: String?, sicherheit: Sicherheit) async throws -> (pid: pid_t, name: String) {
        let konfiguration = NSWorkspace.OpenConfiguration()
        konfiguration.activates = true
        var eintrag: Eintrag?
        if let app {
            guard let e = finden(app) else { throw Werkzeugfehler("Ein Programm namens „\(app)“ ist nicht installiert.") }
            guard !sicherheit.gesperrt(e.buendel) else { throw Werkzeugfehler("„\(app)“ ist gesperrt.") }
            eintrag = e
        }
        let offen: NSRunningApplication
        do {
            if let adresse {
                let url = try ziel(adresse, imEditor: editoren.contains(eintrag?.buendel?.lowercased() ?? ""))
                if let e = eintrag {
                    offen = try await NSWorkspace.shared.open([url], withApplicationAt: e.url, configuration: konfiguration)
                } else {
                    offen = try await NSWorkspace.shared.open(url, configuration: konfiguration)
                }
            } else if let e = eintrag {
                offen = try await NSWorkspace.shared.openApplication(at: e.url, configuration: konfiguration)
            } else {
                throw Werkzeugfehler("Nichts zum Öffnen angegeben.")
            }
        } catch let f as Werkzeugfehler {
            throw f
        } catch {
            throw Werkzeugfehler("Das ließ sich nicht öffnen: \(error.localizedDescription)")
        }
        return (offen.processIdentifier, offen.localizedName ?? app ?? "Programm")
    }

    /// Webadressen und Dokumente ja, Ausführbares nein — sonst könnte eine
    /// Webseite Ghost überreden, ein Skript zu starten.
    ///
    /// Ein Editor zeigt Quelltext nur an, dort darf er auch ausführbar sein.
    static func ziel(_ adresse: String, imEditor: Bool = false) throws -> URL {
        let a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: a), let s = url.scheme?.lowercased(), s != "file" {
            guard ["http", "https", "mailto"].contains(s) else { throw Werkzeugfehler("Adressen mit „\(s):“ öffne ich nicht.") }
            return url
        }
        if a.hasPrefix("/") || a.hasPrefix("~") || a.hasPrefix("file:") {
            let pfad = a.hasPrefix("file:") ? (URL(string: a)?.path ?? "") : (a as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: pfad).resolvingSymlinksInPath()
            var ordner: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &ordner) else { throw Werkzeugfehler("„\(a)“ gibt es nicht.") }
            let verboten: Set<String> = ["app", "command", "terminal", "tool", "sh", "zsh", "scpt", "applescript", "workflow", "shortcut", "pkg", "mpkg", "dmg", "jar", "py", "webloc", "inetloc", "fileloc"]
            let quelltext: Set<String> = ["py", "sh", "zsh", "command", "js", "rb", "pl", ""]
            if imEditor, !ordner.boolValue, quelltext.contains(url.pathExtension.lowercased()) || !verboten.contains(url.pathExtension.lowercased()) { return url }
            if verboten.contains(url.pathExtension.lowercased()) || (!ordner.boolValue && FileManager.default.isExecutableFile(atPath: url.path)) {
                throw Werkzeugfehler("Ausführbare Dateien öffne ich nicht. Programme bitte mit „app“.")
            }
            return url
        }
        guard let url = URL(string: "https://" + a), url.host()?.contains(".") == true else { throw Werkzeugfehler("„\(a)“ ist keine Adresse.") }
        return url
    }
}
