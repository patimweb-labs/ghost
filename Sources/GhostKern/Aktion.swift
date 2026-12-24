import CoreGraphics
import Foundation

/// Worauf eine Handlung zielt: die Nummer aus der Elementliste, eine Beschriftung
/// oder ein Punkt im Fensterbild.
public enum Ziel: Sendable, Equatable {
    case element(Int)
    /// Wird erst beim Ausführen gesucht. So lassen sich Schritte planen, deren
    /// Ziel es noch gar nicht gibt.
    case name(String)
    case punkt(x: Double, y: Double)
}

public enum Klickart: String, Sendable, Equatable {
    case links, rechts, doppelt
    /// Mit gehaltener Befehls- oder Umschalttaste: mehreres auswählen.
    case dazu, bereich
}
public enum Richtung: String, Sendable, Equatable { case runter, hoch, links, rechts }

/// Ein Schritt, wie ihn das Modell verlangt.
public enum Aktion: Sendable, Equatable {
    case oeffnen(app: String?, adresse: String?)
    case klicken(Ziel, Klickart, was: String, heikel: Bool)
    case schreiben(String, Ziel?, ersetzen: Bool, absenden: Bool, was: String, heikel: Bool)
    /// Über die Zwischenablage: am Stück, ohne dass ein Editor dazwischenfunkt.
    case einfuegen(String, html: Bool, heikel: Bool)
    case markieren(String, vor: String, nach: String, Marke)
    /// Der ganze Text eines Felds, auch was nicht im Bild ist.
    case lesen(element: Int?, ab: Int)
    case auswaehlen(Ziel, wert: String)
    case taste(String, heikel: Bool)
    case scrollen(Richtung, menge: Int, Ziel?, bis: String? = nil)
    case ziehen(von: Ziel, nach: Ziel, was: String)
    case menue([String], heikel: Bool)
    case fenster(Int)
    case suchen(String)
    case zeigen(Ziel, text: String)
    /// Über den Bildschirm, nur für die Augen des Nutzers.
    case anzeichnen(Zeichen, Ziel?, punkte: [CGPoint], text: String?)
    case wegwischen
    /// Mit gedrückter Maustaste im Programm selbst.
    case malen([Strich], was: String, heikel: Bool = false)
    /// Mit `bis`: höchstens so lange, bis der Text im Bild ist.
    case warten(Double, bis: String? = nil)
    case fragen(String)

    /// Braucht die Aktion Maus oder Tastatur?
    public var bedient: Bool {
        switch self {
        case .suchen, .lesen, .zeigen, .anzeichnen, .wegwischen, .warten, .fragen, .fenster: false
        default: true
        }
    }

    /// Sieht der Nutzer, dass sich etwas tut? Ein Fensterwechsel bedient nichts, zählt hier aber.
    public var bewegt: Bool {
        if case .fenster = self { return true }
        return bedient
    }

    /// Für Leiste und Verlauf.
    public var kurz: String {
        switch self {
        case .oeffnen(let app, let adresse): "Öffne \([app, adresse].compactMap { $0 }.joined(separator: ": "))"
        case .klicken(_, let art, let was, _):
            switch art {
            case .links: "Klicke auf \(was)"
            case .rechts: "Rechtsklick auf \(was)"
            case .doppelt: "Doppelklick auf \(was)"
            case .dazu: "Wähle \(was) dazu"
            case .bereich: "Wähle alles bis \(was)"
            }
        case .schreiben(let t, _, _, _, _, _): "Schreibe „\(einzeilig(t))“"
        case .einfuegen(let t, _, _): "Füge ein „\(einzeilig(t))“"
        case .markieren(let t, _, _, _): "Markiere „\(einzeilig(t))“"
        case .lesen: "Lies den Text"
        case .auswaehlen(_, let wert): "Wähle „\(wert)“"
        case .taste(let k, _): "Drücke \(k)"
        case .scrollen(let r, _, _, let bis): "Scrolle \(r == .links || r == .rechts ? "nach \(r.rawValue)" : r.rawValue)\(bis.map { " bis „\($0)“" } ?? "")"
        case .ziehen(_, _, let was): "Ziehe \(was)"
        case .menue(let p, _): "Menü \(p.joined(separator: " › "))"
        case .fenster: "Wechsle das Fenster"
        case .suchen(let t): "Suche „\(t)“"
        case .zeigen(_, let t): "Zeige \(t)"
        case .anzeichnen(_, _, _, let t): "Zeichne an\(t.map { ": \(einzeilig($0))" } ?? "")"
        case .wegwischen: "Wische die Zeichnung weg"
        case .malen(_, let was, _): "Male \(was)"
        case .warten(_, let bis): bis.map { "Warte auf „\($0)“" } ?? "Warte"
        case .fragen: "Frage nach"
        }
    }
}

public func gekuerzt(_ t: String, _ n: Int) -> String {
    t.count <= n ? t : t.prefix(n - 1) + "…"
}

/// Für Leiste und Vorlesen: Code bleibt sonst über mehrere Zeilen stehen.
private func einzeilig(_ t: String) -> String { gekuerzt(t.split(whereSeparator: \.isWhitespace).joined(separator: " "), 40) }

public struct Werkzeugfehler: Error, Equatable {
    public let text: String
    public init(_ text: String) { self.text = text }
}

extension Aktion {
    /// Liest einen Werkzeugaufruf. Fehler sind Sätze, aus denen das Modell lernt.
    public static func lesen(_ name: String, _ a: JSONWert) throws -> Aktion {
        func text(_ f: String) -> String? { a[f]?.alsText.flatMap { $0.isEmpty ? nil : $0 } }
        func pflicht(_ f: String) throws -> String {
            guard let t = text(f) else { throw Werkzeugfehler("„\(f)“ fehlt.") }
            return t
        }
        func ziel(_ e: String = "element", _ x: String = "x", _ y: String = "y", name: String? = "ziel") throws -> Ziel? {
            if let n = a[e]?.alsGanz {
                guard n >= 0 else { throw Werkzeugfehler("„\(e)“ ist keine gültige Nummer.") }
                return .element(n)
            }
            if let name, let t = text(name)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return .name(t) }
            if let px = a[x]?.alsZahl, let py = a[y]?.alsZahl {
                guard px.isFinite, py.isFinite, px >= 0, py >= 0 else { throw Werkzeugfehler("Der Punkt liegt außerhalb des Bildes.") }
                return .punkt(x: px, y: py)
            }
            return nil
        }
        func zielPflicht(_ e: String = "element", _ x: String = "x", _ y: String = "y", name: String? = "ziel") throws -> Ziel {
            guard let z = try ziel(e, x, y, name: name) else { throw Werkzeugfehler("Gib \(name.map { "„\($0)“, " } ?? "")„\(e)“ oder „\(x)“ und „\(y)“ an.") }
            return z
        }
        func punkte(_ w: JSONWert?) throws -> [CGPoint] {
            let p = try (w?.alsListe ?? []).map { e -> CGPoint in
                guard let l = e.alsListe, l.count == 2, let x = l[0].alsZahl, let y = l[1].alsZahl, x.isFinite, y.isFinite, x >= 0, y >= 0 else {
                    throw Werkzeugfehler("Punkte sind Paare [x, y] in Pixeln des Fensterbilds.")
                }
                return CGPoint(x: x, y: y)
            }
            guard p.count <= Strich.hoechstensPunkte else { throw Werkzeugfehler("Höchstens \(Strich.hoechstensPunkte) Punkte je Strich.") }
            return p
        }
        let heikel = a["heikel"]?.alsWahr ?? false
        switch name {
        case "oeffnen":
            guard text("app") != nil || text("adresse") != nil else { throw Werkzeugfehler("Gib „app“ oder „adresse“ an.") }
            return .oeffnen(app: text("app"), adresse: text("adresse"))
        case "klicken":
            let z = try zielPflicht()
            var ersatz = "die Stelle"
            if case .name(let n) = z { ersatz = n }
            return .klicken(z, text("art").flatMap { Klickart(rawValue: $0) } ?? .links, was: text("was") ?? ersatz, heikel: heikel)
        case "schreiben":
            return .schreiben(
                try pflicht("text"), try ziel(), ersetzen: a["ersetzen"]?.alsWahr ?? false, absenden: a["absenden"]?.alsWahr ?? false,
                was: text("was") ?? "Textfeld", heikel: heikel)
        case "einfuegen":
            return .einfuegen(try pflicht("text"), html: text("format") == "html", heikel: heikel)
        case "markieren":
            return .markieren(
                try pflicht("text"), vor: text("vor") ?? "", nach: text("nach") ?? "", text("marke").flatMap { Marke(rawValue: $0) } ?? .text)
        case "lesen":
            return .lesen(element: a["element"]?.alsGanz, ab: max(a["ab"]?.alsGanz ?? 0, 0))
        case "auswaehlen":
            guard let z = try ziel() else { throw Werkzeugfehler("„element“ fehlt.") }
            if case .punkt = z { throw Werkzeugfehler("„element“ fehlt.") }
            return .auswaehlen(z, wert: try pflicht("wert"))
        case "taste":
            return .taste(try pflicht("kombi"), heikel: heikel)
        case "scrollen":
            guard let r = text("richtung").flatMap({ Richtung(rawValue: $0) }) else {
                throw Werkzeugfehler("„richtung“ muss runter, hoch, links oder rechts sein.")
            }
            return .scrollen(r, menge: min(max(a["menge"]?.alsGanz ?? 5, 1), 40), try ziel(), bis: text("bis"))
        case "ziehen":
            return .ziehen(
                von: try zielPflicht("von_element", "von_x", "von_y", name: nil), nach: try zielPflicht("nach_element", "nach_x", "nach_y", name: nil),
                was: text("was") ?? "Element")
        case "menue":
            let pfad = a["pfad"]?.alsListe?.compactMap(\.alsText) ?? []
            guard !pfad.isEmpty else { throw Werkzeugfehler("„pfad“ fehlt.") }
            return .menue(pfad, heikel: heikel)
        case "fenster":
            guard let n = a["id"]?.alsGanz else { throw Werkzeugfehler("„id“ fehlt.") }
            return .fenster(n)
        case "suchen":
            return .suchen(try pflicht("text"))
        case "zeigen":
            return .zeigen(try zielPflicht(), text: try pflicht("text"))
        case "anzeichnen":
            guard let art = text("art") else { throw Werkzeugfehler("„art“ fehlt.") }
            if art == "leeren" { return .wegwischen }
            guard let z = Zeichen(rawValue: art) else { throw Werkzeugfehler("Diese „art“ gibt es nicht.") }
            if z == .stift {
                let p = try punkte(a["punkte"])
                guard p.count >= 2 else { throw Werkzeugfehler("Für den Stift brauche ich mindestens zwei „punkte“.") }
                return .anzeichnen(z, nil, punkte: p, text: text("text"))
            }
            if z == .notiz { _ = try pflicht("text") }
            return .anzeichnen(z, try zielPflicht(), punkte: [], text: text("text"))
        case "malen":
            let striche = try (a["striche"]?.alsListe ?? []).map { s -> Strich in
                guard let form = Strich.Form(rawValue: s["form"]?.alsText ?? "linie") else { throw Werkzeugfehler("„form“ muss linie, kurve, rechteck oder ellipse sein.") }
                let p = try punkte(s["punkte"])
                guard form == .linie ? !p.isEmpty : p.count >= 2 else { throw Werkzeugfehler("Ein Strich hat zu wenige „punkte“.") }
                if form == .rechteck || form == .ellipse, p.count != 2 { throw Werkzeugfehler("Rechteck und Ellipse brauchen genau zwei gegenüberliegende Ecken.") }
                return Strich(form, p)
            }
            guard !striche.isEmpty else { throw Werkzeugfehler("„striche“ fehlt.") }
            guard striche.count <= Strich.hoechstensStriche else { throw Werkzeugfehler("Höchstens \(Strich.hoechstensStriche) Striche auf einmal. Mal den Rest danach.") }
            return .malen(striche, was: text("was") ?? "ein Bild", heikel: heikel)
        case "warten":
            let bis = text("bis")
            return .warten(min(max(a["sekunden"]?.alsZahl ?? (bis == nil ? 1 : 10), 0.1), bis == nil ? 10 : 20), bis: bis)
        case "fragen":
            return .fragen(try pflicht("frage"))
        default:
            throw Werkzeugfehler("Das Werkzeug „\(name)“ gibt es nicht.")
        }
    }

    /// Die Werkzeugliste für das Modell.
    public static let katalog: [JSONWert] = {
        let text: JSONWert = ["type": "string"]
        let ganz: JSONWert = ["type": "integer"]
        let zahl: JSONWert = ["type": "number"]
        let wahr: JSONWert = ["type": "boolean"]
        let punktliste: JSONWert = ["type": "array", "items": ["type": "array", "items": zahl], "description": "Paare [x, y] in Pixeln des Fensterbilds"]
        func wahl(_ w: [String]) -> JSONWert { ["type": "string", "enum": .liste(w.map(JSONWert.text))] }
        func w(_ name: String, _ zweck: String, _ felder: [String: JSONWert], _ pflicht: [String]) -> JSONWert {
            [
                "type": "function",
                "function": [
                    "name": .text(name), "description": .text(zweck),
                    "parameters": ["type": "object", "properties": .objekt(felder), "required": .liste(pflicht.map(JSONWert.text))],
                ],
            ]
        }
        return [
            w("oeffnen", "Öffnet ein Programm, eine Webadresse (https://…) oder eine Datei und holt es nach vorn. Mit app und adresse: öffnet die Adresse in diesem Programm. Für Websuchen gleich die Adresse der Suche öffnen.",
              ["app": text, "adresse": text], []),
            w("klicken", "Klickt auf ein Element (Nummer aus der Liste), auf ziel (genaue Beschriftung von etwas, das erst noch erscheint; Ghost wartet darauf) oder auf einen Punkt im Fensterbild (Pixel, nur wenn das Ziel nicht in der Liste steht).",
              ["element": ganz, "ziel": text, "x": zahl, "y": zahl, "art": ["type": "string", "enum": ["links", "rechts", "doppelt", "dazu", "bereich"], "description": "dazu: zur Auswahl hinzufügen (mit Befehlstaste). bereich: alles bis hier auswählen (mit Umschalttaste)."], "was": ["type": "string", "description": "Was dort ist, in wenigen Worten"], "heikel": wahr], ["was"]),
            w("schreiben", "Schreibt Text in ein Feld (element, ziel mit der Beschriftung des Felds, oder x/y) oder, ohne Ziel, dorthin, wo die Schreibmarke steht. ersetzen: alten Inhalt überschreiben. absenden: danach Eingabetaste.",
              ["text": text, "element": ganz, "ziel": text, "x": zahl, "y": zahl, "ersetzen": wahr, "absenden": wahr, "was": text, "heikel": wahr], ["text"]),
            w("einfuegen", "Fügt Text an der Schreibmarke ein und ersetzt, was markiert ist. Für Code, Mehrzeiliges und Langes, dort besser als „schreiben“. Mit format html kommt formatierter Text an, etwa in Word, Pages oder Mail. Die Zwischenablage des Nutzers bleibt erhalten.",
              ["text": text, "format": wahl(["text", "html"]), "heikel": wahr], ["text"]),
            w("markieren", "Markiert eine Textstelle im Feld mit der Schreibmarke oder setzt die Marke davor oder dahinter. Danach ersetzt „schreiben“ oder „einfuegen“ genau diese Stelle. vor und nach: der Wortlaut direkt daneben, falls die Stelle mehrfach vorkommt.",
              ["text": text, "vor": text, "nach": text, "marke": wahl(["text", "davor", "dahinter"])], ["text"]),
            w("lesen", "Liest den ganzen Text eines Felds, Dokuments, Terminals oder einer Webseite, auch was nicht im Bild ist. Ohne element das Feld mit der Schreibmarke, sonst das ganze Fenster. Langes kommt in Stücken, weiter mit ab.",
              ["element": ganz, "ab": ganz], []),
            w("auswaehlen", "Setzt ein Auswahlmenü, einen Schalter oder Regler auf einen Wert.", ["element": ganz, "ziel": text, "wert": text], ["wert"]),
            w("taste", "Drückt eine Taste oder Kombination, z. B. return, escape, tab, cmd+l, cmd+shift+n, down.", ["kombi": text, "heikel": wahr], ["kombi"]),
            w("scrollen", "Scrollt den Bereich unter element oder x/y; ohne Angabe die Fenstermitte. Hat ein Fenster mehrere Bereiche (Seitenleiste, Liste, Inhalt), gib immer ein sichtbares Element im richtigen Bereich an. Mit bis scrollt es in einem Zug, bis dieser Text im Bild ist. Das Ergebnis sagt, ob sich etwas bewegt hat oder das Ende erreicht ist.",
              ["richtung": wahl(["runter", "hoch", "links", "rechts"]), "menge": ["type": "integer", "description": "Rasten, 5 ist etwa eine halbe Seite"], "bis": ["type": "string", "description": "Gesuchter Text, z. B. ein Name"], "element": ganz, "x": zahl, "y": zahl], ["richtung"]),
            w("ziehen", "Zieht von einem Punkt oder Element zu einem anderen.",
              ["von_element": ganz, "von_x": zahl, "von_y": zahl, "nach_element": ganz, "nach_x": zahl, "nach_y": zahl, "was": text], ["was"]),
            w("menue", "Wählt einen Eintrag der Menüleiste, z. B. [\"Ablage\", \"Neues Fenster\"]. Oft der sicherste Weg.",
              ["pfad": ["type": "array", "items": text], "heikel": wahr], ["pfad"]),
            w("fenster", "Wechselt zu einem anderen offenen Fenster aus der Fensterliste.", ["id": ganz], ["id"]),
            w("suchen", "Sucht Text in allen Elementen des Fensters, wenn die Liste gekürzt ist. Mehrere Begriffe mit | trennen.", ["text": text], ["text"]),
            w("zeigen", "Zeigt dem Nutzer eine Stelle mit dem Zeiger und einem kurzen Hinweis, ohne zu klicken. Für „wo ist …?“ und Erklärungen.",
              ["element": ganz, "x": zahl, "y": zahl, "text": text], ["text"]),
            w("anzeichnen", "Zeichnet für den Nutzer über den Bildschirm, ohne im Programm etwas zu ändern: kreis, rahmen, unterstrich oder pfeil an element, ziel oder x/y, notiz (nur Text) oder stift (freie Linie durch punkte). text steht daneben. Mehrere Aufrufe bleiben nebeneinander stehen; leeren wischt alles weg. Zum Erklären und Zeigen.",
              ["art": wahl(Zeichen.allCases.map(\.rawValue) + ["leeren"]), "element": ganz, "ziel": text, "x": zahl, "y": zahl, "punkte": punktliste, "text": text], ["art"]),
            w("malen", "Malt mit gedrückter Maustaste im Programm selbst, etwa in einem Malprogramm, oder auf einem Whiteboard. Keine Unterschriften, außer der Nutzer verlangt es; dann heikel. Wähle vorher Werkzeug und Farbe. linie: gerade Stücke durch alle punkte. kurve: weich durch alle punkte. rechteck und ellipse: zwei gegenüberliegende Ecken. Koordinaten sind Pixel des Fensterbilds. Alle Striche eines Motivs in einem Aufruf.",
              ["striche": ["type": "array", "items": ["type": "object", "properties": ["form": wahl(Strich.Form.allCases.map(\.rawValue)), "punkte": punktliste], "required": ["form", "punkte"]]],
               "was": ["type": "string", "description": "Was entsteht, in wenigen Worten"], "heikel": wahr], ["striche", "was"]),
            w("warten", "Wartet eine feste Zeit oder besser mit bis: höchstens so lange, bis dieser Text im Fenster steht. Kommt er nicht, werden die Schritte danach nicht ausgeführt.",
              ["sekunden": zahl, "bis": text], []),
            w("fragen", "Stellt dem Nutzer eine kurze Rückfrage und gibt seine gesprochene Antwort zurück. Nur wenn es ohne nicht geht.", ["frage": text], ["frage"]),
        ]
    }()
}
