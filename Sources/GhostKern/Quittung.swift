import Foundation

/// Was der Treiber über die Wirkung einer Handlung sagen kann. „Abgeschickt“ ist
/// nicht „gewirkt“: Wer das verwechselt, klickt doppelt oder baut auf Sand.
public enum Quittung: Sendable, Equatable {
    case bestaetigt, offen, teilweise, wirkungslos, abgelehnt

    public init(effekt: String?, fehler: Bool = false) {
        switch effekt {
        case "refused": self = .abgelehnt
        case "partial": self = .teilweise
        case "confirmed": self = fehler ? .abgelehnt : .bestaetigt
        case "suspected_noop": self = fehler ? .abgelehnt : .wirkungslos
        default: self = fehler ? .abgelehnt : .offen
        }
    }

    /// Für das Modell.
    public var satz: String {
        switch self {
        case .bestaetigt: "Hat gewirkt."
        case .offen: "Abgeschickt, Wirkung noch unbestätigt."
        case .teilweise: "Nur zum Teil angekommen. Sieh nach und bring das zuerst in Ordnung, statt alles zu wiederholen."
        case .wirkungslos: "Hat vermutlich nichts bewirkt. Sieh erst nach, bevor du es noch einmal versuchst."
        case .abgelehnt: "Das ging nicht."
        }
    }
}
