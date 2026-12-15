import Foundation

public struct Sicherheit: Sendable, Equatable {
    /// Bündel-IDs, die Ghost weder ansieht noch anfasst.
    public var sperrliste: [String]
    /// Hier wird vor jedem Absenden gefragt, zusätzlich zu den bekannten Nachrichtenprogrammen.
    public var nachfragen: [String]

    public init(sperrliste: [String], nachfragen: [String] = []) {
        self.sperrliste = sperrliste
        self.nachfragen = nachfragen
    }

    public func gesperrt(_ buendel: String?) -> Bool {
        guard let b = buendel?.lowercased() else { return false }
        return sperrliste.contains { $0.lowercased() == b }
    }

    private static let heikleStaemme = [
        "lösch", "delete", "entfern", "remove", "kauf", "buy", "purchase", "bezahl", "zahlungspflichtig", "bestell", "überweis", "papierkorb",
        "trash", "formatier", "erase", "zurücksetzen", "kündig", "deinstallier", "uninstall",
    ]
    private static let heikleWoerter: Set<String> = ["pay", "order", "reset", "ausschalten", "neustart", "shutdown", "abmelden"]

    /// Was hier abgeschickt wird, läuft als Befehl.
    private static let kommandozeilen: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "com.apple.scripteditor2",
    ]

    /// Was hier abgeschickt wird, lesen andere.
    private static let nachrichten: Set<String> = [
        "com.microsoft.teams2", "com.microsoft.teams", "com.microsoft.outlook", "com.apple.mail", "com.apple.mobilesms", "com.tinyspeck.slackmacgap",
        "net.whatsapp.whatsapp", "ru.keepcoder.telegram", "org.whispersystems.signal-desktop", "com.hnc.discord",
    ]
    public static func istNachrichtenprogramm(_ buendel: String?, zusaetzlich: [String] = []) -> Bool {
        guard let b = buendel?.lowercased() else { return false }
        return nachrichten.contains(b) || zusaetzlich.contains { $0.lowercased() == b }
    }
    private static func sendet(_ t: String?) -> Bool {
        guard let t else { return false }
        return !Set(woerter(t)).isDisjoint(with: ["senden", "absenden", "abschicken", "schicken", "send", "antworten", "posten"])
    }

    /// Muss der Nutzer vorher zustimmen? Das Modell sagt es selbst; die Wörter
    /// fangen ab, was es vergisst. `beschriftung` ist, was wirklich am Ziel steht.
    public static func heikel(_ a: Aktion, beschriftung: String?, buendel: String?, nachfragen: [String] = []) -> Bool {
        func wort(_ t: String?) -> Bool {
            // Im Rechner löscht „Löschen“ nur eine Ziffer.
            guard let t, buendel != "com.apple.calculator" else { return false }
            return woerter(t).contains { w in heikleWoerter.contains(w) || heikleStaemme.contains { w.hasPrefix($0) } }
        }
        let nachricht = istNachrichtenprogramm(buendel, zusaetzlich: nachfragen)
        /// Eingabe führt hier etwas aus, das sich nicht zurückholen lässt.
        let eingabeZaehlt = nachricht || kommandozeilen.contains(buendel?.lowercased() ?? "")
        switch a {
        case .klicken(_, _, let was, let h): return h || wort(was) || wort(beschriftung) || (nachricht && (sendet(was) || sendet(beschriftung)))
        case .menue(let pfad, let h): return h || wort(pfad.last)
        case .schreiben(let t, _, _, let absenden, _, let h): return h || (eingabeZaehlt && (absenden || t.contains(where: \.isNewline)))
        // Eingefügtes läuft im Terminal Zeile für Zeile los.
        case .einfuegen(let t, _, let h): return h || (eingabeZaehlt && t.contains(where: \.isNewline))
        case .taste(let k, let h):
            let t = Set(k.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) })
            let loescht = !t.isDisjoint(with: ["delete", "backspace", "entf"]) && !t.isDisjoint(with: ["cmd", "command"])
            let schicktAb = eingabeZaehlt && !t.isDisjoint(with: ["return", "enter", "eingabe"])
            return h || schicktAb || (loescht && buendel == "com.apple.finder") || t.isSuperset(of: ["cmd", "shift", "q"])
        case .ziehen(_, _, let was): return wort(was)
        default: return false
        }
    }
}
