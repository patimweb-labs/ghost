import Foundation

/// Kurze Bedienhinweise je Programm. Das Modell bekommt sie, sobald das Programm
/// zum ersten Mal vorn ist, und nur dann.
///
/// Eine Datei beginnt mit `Für:` und den Bündel-IDs, danach folgt der Text.
public struct Programmwissen: Sendable, Equatable {
    private var texte: [String: String] = [:]

    /// Spätere Dateien ersetzen frühere: So überschreibt der Nutzer, was Ghost mitbringt.
    public init(_ dateien: [String] = []) {
        for d in dateien {
            let teile = d.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard let kopf = teile.first, kopf.hasPrefix("Für:") else { continue }
            let text = (teile.count > 1 ? String(teile[1]) : "").trimmingCharacters(in: .whitespacesAndNewlines)
            for id in kopf.dropFirst(4).split(separator: ",") {
                texte[id.trimmingCharacters(in: .whitespaces).lowercased()] = gekuerzt(text, 2000)
            }
        }
    }

    /// Eine leere Datei schaltet den mitgelieferten Hinweis ab.
    public func text(_ buendel: String?) -> String {
        buendel.flatMap { texte[$0.lowercased()] } ?? ""
    }
}
