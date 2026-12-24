import Foundation

/// Fenster, die nur das Bild eines anderen Rechners zeigen. macOS kennt darin
/// weder Knöpfe noch Felder: Gelesen wird mit Texterkennung, bedient per Bildpunkt.
public enum Fernfenster {
    /// Windows am anderen Ende: dort gilt Strg statt Befehl.
    private static let windows = [
        "com.citrix.receiver.icaviewer", "com.microsoft.rdc", "com.vmware.horizon", "com.omnissa.horizon", "com.parallels.",
    ]
    private static let andere = ["com.apple.screensharing", "com.teamviewer.", "com.philandro.anydesk", "com.realvnc."]

    private static func passt(_ b: String?, _ anfaenge: [String]) -> Bool {
        guard let b = b?.lowercased() else { return false }
        return anfaenge.contains { b.hasPrefix($0) }
    }

    public static func windows(_ buendel: String?) -> Bool { passt(buendel, windows) }
    public static func ist(_ buendel: String?) -> Bool { passt(buendel, windows + andere) }

    /// Kommt wie die Bedienhinweise eines Programms zum Modell.
    public static func hinweis(_ buendel: String?) -> String {
        guard ist(buendel) else { return "" }
        return """
            Dieses Fenster zeigt einen anderen Rechner. Du siehst nur sein Bild; „Bildtext“ stammt aus einer Texterkennung und kann sich verlesen, besonders bei Ziffern.
            - \(windows(buendel) ? "Dort läuft meist Windows: strg statt cmd, zum Beispiel ctrl+a, ctrl+c. " : "")Nimm die Tastatur, wo es geht: tab zum nächsten Feld, return zum Bestätigen.
            - Ob Text im richtigen Feld steht, kann Ghost hier nicht prüfen. Schreib ein Feld, sieh nach, dann das nächste. Lies Beträge und Nummern vor dem Sichern noch einmal im Bild.
            - „menue“, „einfuegen“, „markieren“ und „auswaehlen“ gehen hier nicht.
            """
    }
}
