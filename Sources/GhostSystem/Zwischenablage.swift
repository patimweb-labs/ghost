import AppKit

/// Leiht sich die Zwischenablage zum Einfügen und gibt sie so zurück, wie sie war.
enum Zwischenablage {
    struct Leihe {
        fileprivate let vorher: [[NSPasteboard.PasteboardType: Data]]
        fileprivate let stand: Int
    }

    /// Verwaltungsprogramme sollen sich den Zwischenstand nicht merken.
    private static let fluechtig = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    static func leihen(_ text: String, html: Bool, _ p: NSPasteboard = .general) -> Leihe {
        let vorher = (p.pasteboardItems ?? []).map { i in
            Dictionary(i.types.compactMap { t in i.data(forType: t).map { (t, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        let neu = NSPasteboardItem()
        neu.setString(html ? ohneMarken(text) : text, forType: .string)
        if html { neu.setString(text, forType: .html) }
        neu.setData(Data(), forType: fluechtig)
        p.clearContents()
        p.writeObjects([neu])
        return Leihe(vorher: vorher, stand: p.changeCount)
    }

    /// Hat inzwischen jemand anderes etwas kopiert, bleibt das stehen.
    /// `auchNach`: so viele Änderungen hat Ghost inzwischen selbst ausgelöst.
    static func zurueck(_ l: Leihe, auchNach eigene: Int = 0, _ p: NSPasteboard = .general) {
        guard p.changeCount <= l.stand + eigene else { return }
        p.clearContents()
        p.writeObjects(l.vorher.filter { !$0.isEmpty }.map { inhalt in
            let i = NSPasteboardItem()
            for (t, d) in inhalt { i.setData(d, forType: t) }
            return i
        })
    }

    /// Was seit dem Leihen kopiert wurde.
    static func kopiert(seit l: Leihe, _ p: NSPasteboard = .general) -> String? {
        p.changeCount > l.stand ? p.string(forType: .string) : nil
    }

    /// Für Programme, die mit HTML nichts anfangen.
    static func ohneMarken(_ html: String) -> String {
        html.replacingOccurrences(of: "(?i)<br ?/?>|</(p|div|h[1-6]|li|tr)>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
