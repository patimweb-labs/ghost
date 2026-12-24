import Foundation

/// Tastennamen, wie Modelle und Menschen sie schreiben, auf einen Nenner gebracht.
/// Ausführen und Prüfen lesen hier dasselbe: Sonst rutscht „Befehl+Rückschritt“ an der Rückfrage vorbei.
public enum Tasten {
    static let namen = [
        "eingabe": "return", "enter": "return", "esc": "escape", "entf": "delete", "backspace": "delete", "rückschritt": "delete", "löschen": "delete",
        "leertaste": "space", "leer": "space", "hoch": "up", "runter": "down", "links": "left", "rechts": "right", "bildauf": "pageup", "bildab": "pagedown",
        "command": "cmd", "befehl": "cmd", "meta": "cmd", "umschalt": "shift", "wahl": "option", "opt": "option", "alt": "option", "control": "ctrl", "strg": "ctrl",
    ]

    public static func lesen(_ kombi: String) -> [String] {
        kombi.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { namen[$0] ?? $0 }
    }
}
