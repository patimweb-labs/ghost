import AppKit
import GhostKern

/// Was man auf dem Bildschirm davon sieht. Koordinaten: Bildschirmpunkte,
/// Ursprung oben links am Hauptbildschirm (wie cua und Quartz).
public protocol Buehne: Sendable {
    /// Kehrt zurück, wenn der Zeiger angekommen ist.
    func fahren(nach: CGPoint, rahmen: CGRect?) async
    func klicken() async
    func hinweis(_ text: String) async
}

/// Sehen und Handeln über den cua-Treiber, immer in genau einem Fenster.
public actor CuaHaende: Haende {
    private let treiber: CuaTreiber
    private let buehne: any Buehne
    private let sicherheit: Sicherheit
    private let darfBedienen: Bool

    private var pid: pid_t = 0
    private var fenster = 0
    private var stand = ""
    private var rahmen: [Int: CGRect] = [:]
    private var beschriftung: [Int: String] = [:]
    private var lage = CGRect.zero
    private var bildmass = CGSize.zero
    private var filter: String?
    private var feld = Blickfeld(fenster: .zero, elemente: [])
    /// Nach einer Handlung braucht das Fenster einen Moment.
    private var unruhig = false
    /// Eine Adresse wurde geöffnet: erst laden lassen, dann lesen.
    private var laedt: URL?
    /// Wo das zuletzt angesteuerte Element liegt.
    private var zeigerziel = CGPoint.zero
    private var bekannteFenster: [Int: pid_t] = [:]
    private var bekannteLagen: [Int: CGRect] = [:]

    private let wissen: Programmwissen

    public init(treiber: CuaTreiber, buehne: any Buehne, sicherheit: Sicherheit, darfBedienen: Bool, wissen: Programmwissen = Programmwissen()) {
        self.treiber = treiber
        self.buehne = buehne
        self.sicherheit = sicherheit
        self.darfBedienen = darfBedienen
        self.wissen = wissen
    }

    private var titel = ""
    public func ort() -> String {
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        let wo = titel.isEmpty || titel == app ? app : "\(app), „\(titel.components(separatedBy: " | ").prefix(2).joined(separator: ", "))“"
        // Wer etwas abschickt, soll hören, was.
        guard Sicherheit.istNachrichtenprogramm(buendel, zusaetzlich: sicherheit.nachfragen), let t = Self.imFeld(pid) else { return wo }
        return "\(wo), im Feld steht „\(gekuerzt(t, 160))“"
    }

    private struct Marke {
        let rolle: String
        let name: String
        let text: String
        let rahmen: CGRect?
        let geheim: Bool
    }

    private static func marke(_ pid: pid_t) -> Marke? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func lies(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var w: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &w) == .success ? w : nil
        }
        guard let roh = lies(app, kAXFocusedUIElementAttribute), CFGetTypeID(roh) == AXUIElementGetTypeID() else { return nil }
        let e = unsafeDowncast(roh, to: AXUIElement.self)
        let rolle = lies(e, kAXRoleAttribute) as? String ?? ""
        // Passwörter gehen niemanden etwas an.
        let geheim = lies(e, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
        var rahmen: CGRect?
        if let o = lies(e, kAXPositionAttribute), let g = lies(e, kAXSizeAttribute), CFGetTypeID(o) == AXValueGetTypeID(), CFGetTypeID(g) == AXValueGetTypeID() {
            var ort = CGPoint.zero, mass = CGSize.zero
            if AXValueGetValue(unsafeDowncast(o, to: AXValue.self), .cgPoint, &ort), AXValueGetValue(unsafeDowncast(g, to: AXValue.self), .cgSize, &mass) {
                rahmen = CGRect(origin: ort, size: mass)
            }
        }
        let name = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].compactMap { lies(e, $0) as? String }.first { !$0.isEmpty } ?? ""
        return Marke(
            rolle: rolle, name: name, text: geheim ? "" : (lies(e, kAXValueAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), rahmen: rahmen,
            geheim: geheim)
    }

    private static func schreibbar(_ rolle: String) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(rolle) }

    private static func imFeld(_ pid: pid_t) -> String? { marke(pid).flatMap { $0.text.isEmpty ? nil : $0.text } }

    private func fokus() -> String {
        guard let m = Self.marke(pid) else { return "" }
        guard Self.schreibbar(m.rolle) else { return "in keinem Textfeld" }
        let name = m.name.isEmpty ? "Textfeld" : "„\(gekuerzt(m.name, 60))“"
        return "\(name), Inhalt: \(m.text.isEmpty ? "leer" : "„\(gekuerzt(m.text, 200))“")"
    }

    /// Klickt ins Feld und prüft, ob die Schreibmarke wirklich dort steht. Ein
    /// offenes Menü schluckt gern den ersten Klick.
    private func insFeld(_ f: [String: JSONWert], _ ort: CGPoint) async throws {
        for versuch in 0..<2 {
            _ = try await handeln("click", f)
            for _ in 0..<5 {
                try await Task.sleep(for: .milliseconds(80))
                guard let m = Self.marke(pid), let r = m.rahmen else { continue }
                if Self.schreibbar(m.rolle), r.insetBy(dx: -12, dy: -12).contains(ort) { return }
            }
            if versuch == 1 {
                throw Werkzeugfehler("Das Feld nimmt die Schreibmarke nicht an, sie steht: \(fokus()). Es wurde nichts getippt. Schließ offene Vorschläge oder Menüs, oder klick genauer in das Feld.")
            }
        }
    }

    private var buendel: String? { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }

    // MARK: Text

    private static func attribut(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var w: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &w) == .success ? w : nil
    }

    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let w = attribut(e, name), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(w, to: AXUIElement.self)
    }

    /// Das Feld mit der Schreibmarke oder das Textfeld an der Stelle eines Elements.
    private func textfeld(_ n: Int?) throws -> (AXUIElement, String) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        var e: AXUIElement?
        if let n {
            guard let r = rahmen[n] else { throw Werkzeugfehler("Ein Element mit der Nummer \(n) gibt es im aktuellen Stand nicht.") }
            let a = feld.ausschnitt(n).intersection(r)
            let p = a.isNull || a.isEmpty ? CGPoint(x: r.midX, y: r.midY) : CGPoint(x: a.midX, y: a.midY)
            AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &e)
        } else {
            e = Self.element(app, kAXFocusedUIElementAttribute)
        }
        var kandidat = e
        for _ in 0..<8 {
            guard let k = kandidat else { break }
            if Self.schreibbar(Self.attribut(k, kAXRoleAttribute) as? String ?? "") {
                guard Self.attribut(k, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { throw Werkzeugfehler("Passwortfelder lese ich nicht.") }
                if let t = Self.attribut(k, kAXValueAttribute) as? String { return (k, t) }
            }
            kandidat = Self.element(k, kAXParentAttribute)
        }
        throw Werkzeugfehler("Dort ist kein lesbares Textfeld. Klick hinein oder nimm, was in der Elementliste und im Bild steht.")
    }

    /// Manche Editoren verraten ihren Text nur über die Zwischenablage. Danach
    /// ist nichts mehr markiert, sonst ersetzte der nächste Buchstabe alles.
    private func abschreiben() async throws -> String? {
        try freigabe()
        let leihe = Zwischenablage.leihen("", html: false)
        defer { Zwischenablage.zurueck(leihe, auchNach: 1) }
        _ = try await handeln("hotkey", mitModus(["keys": ["cmd", "a"]]))
        _ = try await handeln("hotkey", mitModus(["keys": ["cmd", "c"]]))
        var t: String?
        for _ in 0..<15 where t == nil {
            try? await Task.sleep(for: .milliseconds(40))
            t = Zwischenablage.kopiert(seit: leihe)
        }
        _ = try await handeln("press_key", mitModus(["key": "right"]))
        return t
    }

    private func lesen(_ n: Int?, ab: Int) throws -> String {
        guard let (e, text) = try? textfeld(n) else {
            if n == nil, Self.marke(pid)?.geheim == true { throw Werkzeugfehler("Passwortfelder lese ich nicht.") }
            let t = feld.lesetext(n)
            guard !t.isEmpty else { throw Werkzeugfehler("Dort steht kein lesbarer Text. Nimm, was im Bild zu sehen ist.") }
            return Textstelle.ausschnitt(t, ab: ab)
        }
        let markiert = Self.attribut(e, kAXSelectedTextAttribute) as? String ?? ""
        return (markiert.isEmpty ? "" : "Markiert ist „\(gekuerzt(markiert, 300))“.\n") + Textstelle.ausschnitt(text, ab: ab)
    }

    private func markieren(_ gesucht: String, vor: String, nach: String, _ marke: GhostKern.Marke) throws -> String {
        let (e, text) = try textfeld(nil)
        let r = try Textstelle.finden(gesucht, in: text, vor: vor, nach: nach, marke: marke)
        var bereich = CFRange(location: r.location, length: r.length)
        guard let w = AXValueCreate(.cfRange, &bereich), AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, w) == .success,
            let ist = Self.attribut(e, kAXSelectedTextRangeAttribute), CFGetTypeID(ist) == AXValueGetTypeID()
        else { throw Werkzeugfehler("Dieses Feld lässt sich so nicht markieren. Nimm die Suche des Programms oder Klick und Umschalt mit Pfeiltasten.") }
        var jetzt = CFRange()
        // Manche Programme nehmen den Wunsch an und tun nichts.
        guard AXValueGetValue(unsafeDowncast(ist, to: AXValue.self), .cfRange, &jetzt), jetzt.location == r.location, jetzt.length == r.length else {
            throw Werkzeugfehler("Die Markierung hat nicht gewirkt. Nimm die Suche des Programms.")
        }
        return marke == .text ? "Markiert." : "Die Schreibmarke steht dort."
    }

    // MARK: Sehen

    private struct Fenster {
        let id: Int
        let pid: pid_t
        let app: String
        let titel: String
        let lage: CGRect
        let ebene: Int
    }

    private func alleFenster() async throws -> [Fenster] {
        let r = try await treiber.rufen("list_windows", ["on_screen_only": true])
        let eigene = getpid()
        return (r.daten["windows"]?.alsListe ?? []).compactMap { w in
            guard let id = w["window_id"]?.alsGanz, let p = w["pid"]?.alsGanz, pid_t(p) != eigene,
                w["kind"]?.alsText != "window_sharing_indicator", let b = w["bounds"]
            else { return nil }
            let lage = CGRect(
                x: b["x"]?.alsZahl ?? 0, y: b["y"]?.alsZahl ?? 0, width: b["width"]?.alsZahl ?? 0, height: b["height"]?.alsZahl ?? 0)
            guard lage.width > 40, lage.height > 40 else { return nil }
            return Fenster(
                id: id, pid: pid_t(p), app: w["app_name"]?.alsText ?? "", titel: w["title"]?.alsText ?? "", lage: lage,
                ebene: w["z_index"]?.alsGanz ?? -1)
        }.sorted { $0.ebene > $1.ebene }
    }

    /// Das oberste Fenster des Programms, an dem wir arbeiten; am Anfang das
    /// Programm, das vorn liegt.
    private func fensterWaehlen() async throws -> [Fenster] {
        if pid == 0 || NSRunningApplication(processIdentifier: pid) == nil {
            let vorn = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            pid = vorn == getpid() ? 0 : vorn
        }
        for versuch in 0..<14 {
            let alle = try await alleFenster()
            if let f = hauptfenster(alle.filter { $0.pid == pid }) ?? (versuch >= 2 && pid == 0 ? alle.first : nil) {
                pid = f.pid
                fenster = f.id
                titel = f.titel
                lage = f.lage
                kennen(alle)
                return alle
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        fenster = 0
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Das Programm"
        let andere = (try? await alleFenster()) ?? []
        kennen(andere)
        throw Werkzeugfehler("\(name) hat kein offenes Fenster.\n" + liste(andere).joined(separator: "\n"))
    }

    private func kennen(_ alle: [Fenster]) {
        bekannteFenster = Dictionary(alle.map { ($0.id, $0.pid) }, uniquingKeysWith: { a, _ in a })
        bekannteLagen = Dictionary(alle.map { ($0.id, $0.lage) }, uniquingKeysWith: { a, _ in a })
    }

    /// Holt Programm und Fenster nach vorn. Direkt über macOS dauert das
    /// Millisekunden; der Treiber braucht über eine Sekunde und ist nur der Ausweg.
    private func nachVorn() async throws {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var roh: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &roh) == .success, let alle = roh as? [AXUIElement],
            let f = alle.first(where: { Self.rahmen($0).map { Self.gleich($0, lage) } ?? false })
        {
            AXUIElementSetAttributeValue(f, kAXMainAttribute as CFString, kCFBooleanTrue)
            // Manche Fenster melden hier einen Fehler und kommen trotzdem; es zählt, was danach vorn ist.
            AXUIElementPerformAction(f, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            for _ in 0..<25 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let r = try await treiber.rufen("bring_to_front", basis)
        if r.fehler { throw Werkzeugfehler(gekuerzt(r.text, 300)) }
    }

    private static func gleich(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4 && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
    }

    static func rahmen(_ e: AXUIElement) -> CGRect? {
        var o: CFTypeRef?, g: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &o)
        AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &g)
        var ort = CGPoint.zero, mass = CGSize.zero
        guard let o, let g, CFGetTypeID(o) == AXValueGetTypeID(), CFGetTypeID(g) == AXValueGetTypeID(),
            AXValueGetValue(unsafeDowncast(o, to: AXValue.self), .cgPoint, &ort), AXValueGetValue(unsafeDowncast(g, to: AXValue.self), .cgSize, &mass)
        else { return nil }
        return CGRect(origin: ort, size: mass)
    }

    /// Programme legen Hilfsfenster über ihre eigenen. Maßgeblich ist, was laut
    /// macOS den Fokus hat; sonst das oberste mit Titel.
    private func hauptfenster(_ eigene: [Fenster]) -> Fenster? {
        guard eigene.count > 1 else { return eigene.first }
        if let r = Self.fokusrahmen(pid),
            let f = eigene.first(where: {
                abs($0.lage.minX - r.minX) < 4 && abs($0.lage.minY - r.minY) < 4 && abs($0.lage.width - r.width) < 4 && abs($0.lage.height - r.height) < 4
            })
        {
            return f
        }
        return eigene.first { !$0.titel.isEmpty } ?? eigene.first
    }

    private static func fokusrahmen(_ pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func lies(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var w: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &w) == .success ? w : nil
        }
        guard let roh = lies(app, kAXFocusedWindowAttribute), CFGetTypeID(roh) == AXUIElementGetTypeID() else { return nil }
        let f = unsafeDowncast(roh, to: AXUIElement.self)
        guard let o = lies(f, kAXPositionAttribute), let g = lies(f, kAXSizeAttribute), CFGetTypeID(o) == AXValueGetTypeID(), CFGetTypeID(g) == AXValueGetTypeID()
        else { return nil }
        var ort = CGPoint.zero, mass = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(o, to: AXValue.self), .cgPoint, &ort), AXValueGetValue(unsafeDowncast(g, to: AXValue.self), .cgSize, &mass) else { return nil }
        return CGRect(origin: ort, size: mass)
    }

    private func liste(_ alle: [Fenster]) -> [String] {
        alle.filter { !sicherheit.gesperrt(NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier) }
            .prefix(15).map { "- \($0.id): \($0.app)\($0.titel.isEmpty ? "" : " – \(gekuerzt($0.titel, 80))")\(Self.bildschirm($0.lage) == Self.bildschirm(lage) ? "" : " (auf einem anderen Bildschirm)")" }
    }

    private static func bildschirm(_ r: CGRect) -> CGDirectDisplayID {
        var d: CGDirectDisplayID = 0
        var n: UInt32 = 0
        CGGetDisplaysWithPoint(CGPoint(x: r.midX, y: r.midY), 1, &d, &n)
        return n > 0 ? d : CGMainDisplayID()
    }

    /// Neu anfangen: wieder bei dem Programm, das vorn liegt.
    public func vonVorn() {
        pid = 0
        filter = nil
    }

    public func schauen() async throws -> Blick {
        try Task.checkCancellation()
        let alle = try await fensterWaehlen()
        guard !sicherheit.gesperrt(buendel) else {
            stand = ""
            rahmen = [:]
            beschriftung = [:]
            fenster = 0
            throw Werkzeugfehler("Dieses Programm ist gesperrt. Ich darf es weder ansehen noch bedienen.\n" + liste(alle).joined(separator: "\n"))
        }
        let gesucht = filter
        filter = nil
        if unruhig {
            unruhig = false
            try await ruheAbwarten()
        }
        let d = try await aufnehmen(gesucht)
        let (text, gekuerzt) = feld.liste(d.daten["tree_markdown"]?.alsText ?? "", alles: gesucht != nil)
        return Blick(
            app: d.daten["app_name"]?.alsText ?? "", titel: d.daten["window_title"]?.alsText ?? "", elemente: Self.entruempelt(text),
            gekuerzt: gekuerzt || d.daten["truncated"]?.alsWahr ?? false, fenster: liste(alle), bild: d.bild, breite: Int(bildmass.width),
            hoehe: Int(bildmass.height), fokus: fokus(), buendel: buendel, wissen: wissen.text(buendel))
    }

    private struct Aufnahme {
        let daten: JSONWert
        let bild: Data?
    }

    /// Liest das ganze Fenster, auch was nicht im Bild ist.
    private func aufnehmen(_ gesucht: String? = nil) async throws -> Aufnahme {
        try Task.checkCancellation()
        var a: [String: JSONWert] = [
            "pid": .ganz(Int(pid)), "window_id": .ganz(fenster), "tree_format": "both", "max_elements": 4000, "timeout_ms": 3000,
            "screenshot_format": "jpeg", "screenshot_quality": 75, "max_dimension": 1440,
        ]
        if let gesucht { a["query"] = .text(gesucht) }
        let r = try await treiber.rufen("get_window_state", a)
        if r.fehler { throw Werkzeugfehler(gekuerzt(r.text, 300)) }
        let d = r.daten
        stand = d["snapshot_id"]?.alsText ?? ""
        bildmass = CGSize(width: d["screenshot_width"]?.alsZahl ?? 0, height: d["screenshot_height"]?.alsZahl ?? 0)
        rahmen = [:]
        beschriftung = [:]
        var elemente: [Element] = []
        for e in d["elements"]?.alsListe ?? [] {
            guard let n = e["element_index"]?.alsGanz else { continue }
            let text = [e["label"], e["value"]].compactMap { $0?.alsText }.first { !$0.isEmpty } ?? ""
            beschriftung[n] = text
            if let f = e["frame"], let x = f["x"]?.alsZahl, let y = f["y"]?.alsZahl, let w = f["w"]?.alsZahl, let h = f["h"]?.alsZahl {
                rahmen[n] = CGRect(x: x, y: y, width: w, height: h)
            }
            elemente.append(
                Element(
                    nummer: n, rolle: e["role"]?.alsText ?? "", text: text, rahmen: rahmen[n], eltern: e["parent_index"]?.alsGanz,
                    drueckbar: e["actions"]?.alsListe?.contains { $0.alsText == "AXPress" } ?? false))
        }
        feld = Blickfeld(fenster: lage, elemente: elemente)
        return Aufnahme(daten: d, bild: r.bild)
    }

    /// Wartet, bis sich im Fenster nichts mehr regt. Verglichen werden kleine
    /// Bilder: die Elementliste großer Seiten zu lesen dauert fast eine Sekunde.
    private func ruheAbwarten() async throws {
        if let ziel = laedt {
            laedt = nil
            let anfang = Date()
            while Date().timeIntervalSince(anfang) < 8 {
                // Kurz nach dem Öffnen steht noch die alte Seite da und gilt als geladen.
                // Nach einer Weiterleitung passt die Adresse nie, deshalb nur eine Weile darauf bestehen.
                let (fertig, adresse) = Self.webseite(pid)
                let dort = adresse.map { $0.host() == ziel.host() && Self.pfad($0) == Self.pfad(ziel) } ?? false
                if fertig, dort || Date().timeIntervalSince(anfang) > 2.5 { break }
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        var vorher: Bildabdruck?
        let frist = Date() + 1.2
        while Date() < frist {
            let jetzt = try await vorschau()
            if let vorher, !jetzt.anders(als: vorher, ab: 3) { return }
            vorher = jetzt
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    private func vorschau() async throws -> Bildabdruck {
        try Task.checkCancellation()
        let r = try await treiber.rufen(
            "get_window_state",
            basis.merging(["include_accessibility_tree": false, "display_only": true, "screenshot_format": "jpeg", "screenshot_quality": 50, "max_dimension": 480]) { a, _ in a })
        return Bildabdruck(r.bild)
    }

    private static func pfad(_ u: URL) -> String { u.path().hasSuffix("/") ? String(u.path().dropLast()) : u.path() }

    /// Adresse der Seite und ob der Browser sie als fertig meldet. Wer dazu nichts sagt, gilt als fertig.
    private static func webseite(_ pid: pid_t) -> (fertig: Bool, adresse: URL?) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func lies(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var w: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &w) == .success ? w : nil
        }
        guard let roh = lies(app, kAXFocusedWindowAttribute), CFGetTypeID(roh) == AXUIElementGetTypeID() else { return (false, nil) }
        var reihe = [unsafeDowncast(roh, to: AXUIElement.self)]
        var i = 0
        while i < reihe.count, i < 150 {
            let e = reihe[i]
            i += 1
            if lies(e, kAXRoleAttribute) as? String == "AXWebArea" {
                let adresse = lies(e, kAXURLAttribute) as? URL
                if let fertig = lies(e, "AXLoaded") as? Bool { return (fertig, adresse) }
                return (!(lies(e, "AXElementBusy") as? Bool ?? false), adresse)
            }
            reihe += lies(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return (true, nil)
    }

    /// Was das Modell nicht braucht, kostet nur Zeit.
    static func entruempelt(_ baum: String) -> String {
        baum.replacingOccurrences(of: #" ?(custom_)?actions=\[[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #" \[\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "] AX", with: "] ").replacingOccurrences(of: "- AX", with: "- ")
            .replacingOccurrences(of: #" \(menus collapsed:.*\)"#, with: "", options: .regularExpression)
    }

    // MARK: Handeln

    public func heikel(_ a: Aktion) -> Bool {
        var text: String?
        if case .klicken(.element(let n), _, _, _) = a { text = beschriftung[n] }
        return Sicherheit.heikel(a, beschriftung: text, buendel: buendel, nachfragen: sicherheit.nachfragen)
    }

    /// Prüft Schalter und Sperrliste. Vor jeder Handlung, auch den kurzen.
    private func freigabe() throws {
        guard darfBedienen else { throw Modellfehler("Ich darf Maus und Tastatur noch nicht benutzen. Schalte das in der Einrichtung frei.") }
        guard !sicherheit.gesperrt(buendel) else { throw Werkzeugfehler("Dieses Programm ist gesperrt.") }
    }

    public func ausfuehren(_ a: Aktion) async throws -> String {
        try Task.checkCancellation()
        if case .oeffnen = a {
            guard darfBedienen else { try freigabe(); return "" }
        } else if a.bedient {
            try freigabe()
            guard fenster != 0 else { throw Werkzeugfehler("Es ist kein Fenster offen. Öffne zuerst ein Programm.") }
        }
        if a.bedient { unruhig = true }
        switch a {
        case .oeffnen(let app, let adresse):
            let (p, name) = try await Programme.oeffnen(app: app, adresse: adresse, sicherheit: sicherheit)
            pid = p
            fenster = 0
            laedt = adresse.flatMap { try? Programme.ziel($0) }.flatMap { $0.isFileURL ? nil : $0 }
            try await Task.sleep(for: .milliseconds(200))
            let quelltext = adresse.flatMap { Programme.quelltext($0, in: NSRunningApplication(processIdentifier: p)?.bundleIdentifier) }
            return "\(name) ist offen." + (quelltext.map { " Inhalt der Datei auf der Platte, " + Textstelle.ausschnitt($0, ab: 0) } ?? "")

        case .klicken(let z, let art, _, _):
            var f = try await hin(z)
            await buehne.klicken()
            let werkzeug = switch art {
            case .links: "click"
            case .rechts: "right_click"
            case .doppelt: "double_click"
            }
            f["window_id"] = .ganz(fenster)
            return try await handeln(werkzeug, f)

        case .schreiben(let text, let z, let ersetzen, let absenden, _, _):
            // Ohne Feld zählt, was die Tastatur im vorderen Fenster auslöst.
            var f = mitModus([:])
            var ort = CGPoint.zero
            if let z {
                f = try await hin(z)
                if let x = f["x"]?.alsZahl, let y = f["y"]?.alsZahl { ort = try punkt(.punkt(x: x, y: y)) }
                await buehne.klicken()
            }
            var ergebnis: String
            if ersetzen, z != nil {
                // Anklicken, alles markieren, überschreiben: geht überall, auch im Web.
                if f["x"] != nil { try await insFeld(f, ort) } else { _ = try await handeln("click", f) }
                _ = try await handeln("hotkey", mitModus(["keys": ["cmd", "a"]]))
                ergebnis = try await handeln("type_text", mitModus(["text": .text(text)]))
            } else {
                if f["x"] != nil {
                    try await insFeld(f, ort)
                    f = mitModus([:])
                }
                f["text"] = .text(text)
                // Ohne Textfeld (Rechner, Spiele) zählt jede Taste einzeln.
                if z == nil, text.count <= 200 { f["delay_ms"] = 12 }
                do {
                    ergebnis = try await handeln("type_text", f)
                } catch let fehler as Werkzeugfehler where z != nil && fehler.text.contains("did not acquire keyboard focus") {
                    // Es kam noch keine Taste an. Mit einem echten Klick nimmt das Feld die Marke.
                    let p = try punkt(.punkt(x: imBild(zeigerziel).x, y: imBild(zeigerziel).y))
                    try await insFeld(echt(imBild(zeigerziel)), p)
                    ergebnis = try await handeln("type_text", mitModus(["text": .text(text)]))
                }
            }
            if absenden {
                try Task.checkCancellation()
                ergebnis += " " + (try await handeln("press_key", mitModus(["key": "return"])))
            }
            return ergebnis

        case .einfuegen(let text, let html, _):
            guard let m = Self.marke(pid) else { throw Werkzeugfehler("Es ist kein Feld aktiv. Klick zuerst hinein.") }
            guard !m.geheim else { throw Werkzeugfehler("In Passwortfelder füge ich nichts ein.") }
            let leihe = Zwischenablage.leihen(text, html: html)
            do {
                let e = try await handeln("hotkey", mitModus(["keys": ["cmd", "v"]]))
                // Das Programm holt sich den Inhalt erst nach dem Tastendruck.
                try? await Task.sleep(for: .milliseconds(350))
                Zwischenablage.zurueck(leihe)
                return e
            } catch {
                Zwischenablage.zurueck(leihe)
                throw error
            }

        case .markieren(let t, let vor, let nach, let marke):
            return try markieren(t, vor: vor, nach: nach, marke)

        case .lesen(let n, let ab):
            guard !sicherheit.gesperrt(buendel) else { throw Werkzeugfehler("Dieses Programm ist gesperrt.") }
            if n == nil, Programme.editoren.contains(buendel?.lowercased() ?? ""), let m = Self.marke(pid), !m.geheim, m.text.isEmpty, darfBedienen {
                if let t = try await abschreiben(), !t.isEmpty { return Textstelle.ausschnitt(t, ab: ab) + "\n(Die Schreibmarke steht jetzt am Ende.)" }
            }
            return try lesen(n, ab: ab)

        case .auswaehlen(let n, let wert):
            _ = try await hin(.element(n))
            guard beschriftung[n] != nil else { throw Werkzeugfehler("Die Nummern haben sich geändert, sieh im neuen Stand nach.") }
            var f: [String: JSONWert] = ["element_token": .text("\(stand):\(n)"), "pid": .ganz(Int(pid))]
            f["value"] = .text(wert)
            return try await handeln("set_value", f)

        case .taste(let k, _):
            return try await taste(k)

        case .scrollen(let r, let menge, let z, let bis):
            var ort = CGPoint(x: lage.midX, y: lage.midY)
            if let z {
                ort = try punkt(z)
                // Die Mitte einer langen Seite liegt weit außerhalb: es zählt der sichtbare Teil.
                if case .element(let n) = z {
                    let a = feld.ausschnitt(n)
                    ort = sichtbareMitte(n) ?? CGPoint(x: min(max(ort.x, a.minX), a.maxX), y: a.midY)
                }
            }
            let ziel = bis.map { t in
                Gesucht(
                    name: t, da: { $0.finde(t) != nil },
                    abstand: { f in (f.finde(t, r == .hoch ? .oben : .unten) ?? f.finde(t, r == .hoch ? .unten : .oben)).flatMap { f.abstand($0.nummer) } })
            }
            return try await rollen(r, menge: menge, ort: ort, ziel: ziel)

        case .ziehen(let von, let nach, _):
            let a = try punkt(von), b = try punkt(nach)
            await buehne.fahren(nach: a, rahmen: nil)
            await buehne.klicken()
            var f = basis
            let p = imBild(a), q = imBild(b)
            f["from_x"] = .zahl(p.x)
            f["from_y"] = .zahl(p.y)
            f["to_x"] = .zahl(q.x)
            f["to_y"] = .zahl(q.y)
            async let fahrt: Void = buehne.fahren(nach: b, rahmen: nil)
            let e = try await handeln("drag", f)
            await fahrt
            return e

        case .menue(let pfad, _):
            var f = basis
            f["path"] = .liste(pfad.map(JSONWert.text))
            do {
                return try await handeln("invoke_menu", f)
            } catch let fehler as Werkzeugfehler {
                // „Neu“ heißt im Menü oft „Neu …“. Nur die Punkte dürfen fehlen.
                guard let genau = Textstelle.mitPunkten(pfad, laut: fehler.text) else { throw fehler }
                let gemeint = Aktion.menue(genau, heikel: false)
                if heikel(gemeint), !heikel(a) { throw fehler }
                f["path"] = .liste(genau.map(JSONWert.text))
                return try await handeln("invoke_menu", f)
            }

        case .fenster(let id):
            guard let p = bekannteFenster[id] else { throw Werkzeugfehler("Ein Fenster mit der Nummer \(id) gibt es nicht.") }
            guard !sicherheit.gesperrt(NSRunningApplication(processIdentifier: p)?.bundleIdentifier) else {
                throw Werkzeugfehler("Dieses Programm ist gesperrt.")
            }
            guard darfBedienen else { try freigabe(); return "" }
            pid = p
            fenster = id
            unruhig = true
            lage = bekannteLagen[id] ?? lage
            try await nachVorn()
            return "Fenster gewechselt."

        case .suchen(let t):
            filter = t
            return "Die Treffer stehen im neuen Stand."

        case .zeigen(let z, let text):
            let r: CGRect? = if case .element(let n) = z { rahmen[n] } else { nil }
            await buehne.fahren(nach: try punkt(z), rahmen: r)
            await buehne.hinweis(text)
            return "Der Nutzer sieht den Hinweis."

        case .warten(let s):
            try await Task.sleep(for: .seconds(s))
            return "Gewartet."

        case .fragen:
            return ""
        }
    }

    private var basis: [String: JSONWert] { ["pid": .ganz(Int(pid)), "window_id": .ganz(fenster)] }

    /// Tasten und Mausrad kommen im vorderen Programm nur als echte Eingabe
    /// sicher an; liegt es hinten, stört „background“ niemanden.
    private func mitModus(_ felder: [String: JSONWert]) -> [String: JSONWert] {
        var f = basis.merging(felder) { _, neu in neu }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { f["delivery_mode"] = "foreground" }
        return f
    }

    private func punkt(_ z: Ziel) throws -> CGPoint {
        switch z {
        case .element(let n):
            guard beschriftung[n] != nil else { throw Werkzeugfehler("Ein Element mit der Nummer \(n) gibt es im aktuellen Stand nicht.") }
            let r = rahmen[n] ?? lage
            return CGPoint(x: r.midX, y: r.midY)
        case .punkt(let x, let y):
            guard bildmass.width > 0, x <= bildmass.width, y <= bildmass.height else { throw Werkzeugfehler("Der Punkt liegt außerhalb des Bildes.") }
            return CGPoint(x: lage.minX + x * lage.width / bildmass.width, y: lage.minY + y * lage.height / bildmass.height)
        }
    }

    private func imBild(_ p: CGPoint) -> CGPoint {
        guard lage.width > 0, lage.height > 0 else { return .zero }
        return CGPoint(x: (p.x - lage.minX) * bildmass.width / lage.width, y: (p.y - lage.minY) * bildmass.height / lage.height)
    }

    /// Mausrad, pixelgenau an dieser Stelle. Der Treiber rollt Raste für Raste,
    /// das dauert auf langen Seiten viele Sekunden.
    private func rad(_ r: Richtung, pixel: Double, ort: CGPoint) async throws {
        try freigabe()
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            try await nachVorn()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Werkzeugfehler("Das Fenster kommt nicht nach vorn.") }
        }
        var rest = min(pixel, 60_000)
        while rest > 0 {
            try Task.checkCancellation()
            let stueck = Int32(min(rest, 2000).rounded(.up))
            let v: Int32 = r == .runter ? -stueck : r == .hoch ? stueck : 0
            let h: Int32 = r == .rechts ? -stueck : r == .links ? stueck : 0
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0) else {
                throw Werkzeugfehler("Scrollen ging nicht.")
            }
            e.location = ort
            e.post(tap: .cghidEventTap)
            rest -= Double(stueck)
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Wonach gescrollt wird: ist es da, und wenn es schon in der Liste steht, wie weit weg?
    private struct Gesucht {
        let name: String
        let da: (Blickfeld) -> Bool
        let abstand: (Blickfeld) -> Double?
    }

    /// Scrollt, schaut nach und sagt, was wirklich passiert ist. Mit `ziel` so
    /// lange, bis das Gesuchte im Bild ist oder sich nichts mehr bewegt.
    private func rollen(_ r: Richtung, menge: Int, ort: CGPoint, ziel: Gesucht? = nil) async throws -> String {
        let ort = CGPoint(x: min(max(ort.x, lage.minX + 8), lage.maxX - 8), y: min(max(ort.y, lage.minY + 8), lage.maxY - 8))
        await buehne.fahren(nach: ort, rahmen: nil)
        var bildVorher = Bildabdruck((try await aufnehmen()).bild)
        if let ziel, ziel.da(feld) { return "Schon im Bild: „\(gekuerzt(feld.finde(ziel.name)?.text ?? ziel.name, 300))“" }
        let seite = (r == .links || r == .rechts ? lage.width : lage.height) * 0.6
        var still = 0, springen = true
        let frist = Date() + 40
        while true {
            let vorher = feld.abdruck
            var richtung = r, weit = ziel == nil ? Double(menge) * 80 : seite, gesprungen = false
            if springen, let d = ziel?.abstand(feld), abs(d) > 1 {
                richtung = d > 0 ? .runter : .hoch
                weit = abs(d)
                gesprungen = true
            }
            try await rad(richtung, pixel: weit, ort: ort)
            try await Task.sleep(for: .milliseconds(100))
            try await ruheAbwarten()
            let b = try await aufnehmen()
            let bild = Bildabdruck(b.bild)
            let bewegt = feld.abdruck != vorher || bild.anders(als: bildVorher)
            bildVorher = bild
            guard let ziel else {
                return bewegt ? "Gescrollt." : "Nichts hat sich bewegt: Hier ist das Ende erreicht, oder dieser Bereich lässt sich nicht scrollen."
            }
            if ziel.da(feld) { return "Gefunden, jetzt im Bild: „\(gekuerzt(feld.finde(ziel.name)?.text ?? ziel.name, 300))“" }
            // Sitzt das Ziel in einem anderen Rollbereich, hilft Springen hier nicht.
            if gesprungen, !bewegt { springen = false; continue }
            // Listen laden nach: erst zweimal Stillstand ist das Ende.
            still = bewegt ? 0 : still + 1
            if still >= 2 { return "„\(ziel.name)“ kam nicht vor. Das Ende dieses Bereichs ist erreicht." }
            if Date() > frist { return "„\(ziel.name)“ kam bisher nicht vor, das Ende ist noch nicht erreicht. Nimm wenn möglich eine Suche." }
        }
    }

    /// Liegt an dieser Stelle etwas anderes darüber, etwa eine feste Kopfzeile?
    private func verdeckt(_ n: Int) -> Bool {
        guard feld.imWeb(n), let r = rahmen[n], let p = sichtbareMitte(n) else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var treffer: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &treffer) == .success, var e = treffer else { return false }
        for _ in 0..<12 {
            var o: CFTypeRef?, g: CFTypeRef?, eltern: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &o)
            AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &g)
            var ort = CGPoint.zero, mass = CGSize.zero
            if let o, let g, CFGetTypeID(o) == AXValueGetTypeID(), CFGetTypeID(g) == AXValueGetTypeID(),
                AXValueGetValue(unsafeDowncast(o, to: AXValue.self), .cgPoint, &ort), AXValueGetValue(unsafeDowncast(g, to: AXValue.self), .cgSize, &mass)
            {
                let t = CGRect(origin: ort, size: mass)
                // Das Ziel selbst oder etwas darin.
                if r.insetBy(dx: -3, dy: -3).contains(t) { return false }
                if abs(t.minX - r.minX) < 4, abs(t.minY - r.minY) < 4, abs(t.width - r.width) < 4, abs(t.height - r.height) < 4 { return false }
            }
            guard AXUIElementCopyAttributeValue(e, kAXParentAttribute as CFString, &eltern) == .success, let eltern, CFGetTypeID(eltern) == AXUIElementGetTypeID()
            else { break }
            e = unsafeDowncast(eltern, to: AXUIElement.self)
        }
        return true
    }

    /// Rückt ein verdecktes Element unter einer Kopf- oder Fußzeile hervor.
    private func hervor(_ n: Int) async throws -> Int {
        var n = n
        for _ in 0..<3 {
            guard verdeckt(n), let e = feld.elemente[n], let r = e.rahmen else { return n }
            let a = feld.ausschnitt(n)
            let vorher = feld.abdruck
            // Etwas weiter zur Mitte ansetzen, dort liegt sicher die Liste selbst.
            try await rad(r.midY < a.midY ? .hoch : .runter, pixel: 160, ort: CGPoint(x: r.midX, y: a.midY))
            try await Task.sleep(for: .milliseconds(100))
            try await ruheAbwarten()
            _ = try await aufnehmen()
            guard
                let neu = feld.elemente.values.filter({ $0.rolle == e.rolle && $0.text == e.text && abs(($0.rahmen?.minX ?? 0) - r.minX) < 3 })
                    .min(by: { abs($0.nummer - n) < abs($1.nummer - n) })
            else { throw Werkzeugfehler("„\(gekuerzt(e.text, 40))“ ist verschwunden, sieh im neuen Stand nach.") }
            n = neu.nummer
            if feld.abdruck == vorher { break }
        }
        return n
    }

    /// Holt ein Element ins Bild und gibt seine neue Nummer zurück.
    private func insBild(_ n: Int) async throws -> Int {
        try await hervor(try await insFenster(n))
    }

    private func insFenster(_ n: Int) async throws -> Int {
        let l = feld.lage(n)
        guard l == .oben || l == .unten, let e = feld.elemente[n], let r = e.rahmen else { return n }
        func gleich(_ f: Blickfeld) -> Element? {
            f.elemente.values.filter { $0.rolle == e.rolle && $0.text == e.text && abs(($0.rahmen?.minX ?? 0) - r.minX) < 3 }
                .min { abs($0.nummer - n) < abs($1.nummer - n) }
        }
        let a = feld.ausschnitt(n)
        _ = try await rollen(
            l == .unten ? .runter : .hoch, menge: 5, ort: CGPoint(x: min(max(r.midX, a.minX + 8), a.maxX - 8), y: a.midY),
            ziel: Gesucht(
                name: gekuerzt(e.text, 40), da: { f in gleich(f).map { f.lage($0.nummer) == .sichtbar } ?? false },
                abstand: { f in gleich(f).flatMap { f.abstand($0.nummer) } }))
        guard let neu = gleich(feld), feld.lage(neu.nummer) == .sichtbar else {
            throw Werkzeugfehler("„\(gekuerzt(e.text, 40))“ ließ sich nicht ins Bild scrollen. Die Nummern haben sich geändert, sieh im neuen Stand nach.")
        }
        return neu.nummer
    }

    /// Fährt den Zeiger hin und gibt die Adresse fürs Werkzeug zurück.
    private func hin(_ z: Ziel) async throws -> [String: JSONWert] {
        switch z {
        case .element(let alt):
            _ = try punkt(z)
            let n = try await insBild(alt)
            let p = try punkt(.element(n))
            zeigerziel = sichtbareMitte(n) ?? p
            if let r = rahmen[n] { await buehne.fahren(nach: p, rahmen: r) }
            try Task.checkCancellation()
            // Webinhalte wie Teams nehmen nur echte Klicks an.
            if let e = feld.elemente[n], !e.drueckbar, e.rahmen != nil, feld.imWeb(n) { return echt(imBild(sichtbareMitte(n) ?? p)) }
            return ["element_token": .text("\(stand):\(n)"), "pid": .ganz(Int(pid))]
        case .punkt(let x, let y):
            await buehne.fahren(nach: try punkt(z), rahmen: nil)
            try Task.checkCancellation()
            return echt(CGPoint(x: x, y: y))
        }
    }

    private func echt(_ p: CGPoint) -> [String: JSONWert] {
        basis.merging(["x": .zahl(p.x), "y": .zahl(p.y), "delivery_mode": "foreground"]) { _, neu in neu }
    }

    private func sichtbareMitte(_ n: Int) -> CGPoint? {
        guard let r = rahmen[n] else { return nil }
        let s = r.intersection(feld.ausschnitt(n))
        return s.isNull || s.isEmpty ? nil : CGPoint(x: s.midX, y: s.midY)
    }

    private func handeln(_ werkzeug: String, _ felder: [String: JSONWert]) async throws -> String {
        try Task.checkCancellation()
        var felder = felder
        // Der Treiber wartet sonst nach jeder Aktion bis zu 300 ms; Ghost sieht ohnehin selbst nach.
        if Self.ohneWarten.contains(werkzeug) { felder["post_action_wait"] = "none" }
        var r = try await treiber.rufen(werkzeug, felder)
        let abgelehnt = r.daten["effect"]?.alsText == "refused" || r.text.contains("background_unavailable") || r.daten["code"]?.alsText == "background_unavailable"
            || (r.fehler && r.text.contains("background delivery will not"))
        // „Abgelehnt“ heißt: nichts wurde ausgelöst. Dann darf es noch einmal, diesmal im Vordergrund.
        if abgelehnt, felder["delivery_mode"] == nil, werkzeug != "set_value" {
            try Task.checkCancellation()
            var f = felder
            f["delivery_mode"] = "foreground"
            f["window_id"] = .ganz(fenster)
            r = try await treiber.rufen(werkzeug, f)
        }
        let text = gekuerzt(r.text.trimmingCharacters(in: .whitespacesAndNewlines), 400)
        if r.fehler || r.daten["effect"]?.alsText == "refused" { throw Werkzeugfehler(text.isEmpty ? "Das ging nicht." : text) }
        return Self.ergebnis(text)
    }

    /// „Nicht überprüft“ heißt bei cua nur: es gibt keine Rückmeldung. Ob es
    /// gewirkt hat, zeigt der nächste Stand.
    static func ergebnis(_ text: String) -> String {
        let t = text.replacingOccurrences(of: "Sent, effect not verified: ", with: "").replacingOccurrences(of: "AXButton \"\"", with: "Knopf")
            .replacingOccurrences(of: #" ?\((foreground|background)[^)]*\)\.?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*⏭️ Window changes not observed.*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #" — (web-content|driver could).*$"#, with: "", options: .regularExpression)
        return t.isEmpty ? "Ausgeführt." : "Ausgeführt. \(t)"
    }

    private static let ohneWarten: Set<String> = ["click", "right_click", "double_click", "type_text", "press_key", "hotkey", "set_value"]

    static let tastennamen = [
        "eingabe": "return", "enter": "return", "esc": "escape", "entf": "delete", "backspace": "delete", "löschen": "delete", "leertaste": "space",
        "leer": "space", "hoch": "up", "runter": "down", "links": "left", "rechts": "right", "bildauf": "pageup", "bildab": "pagedown",
        "command": "cmd", "befehl": "cmd", "umschalt": "shift", "wahl": "option", "opt": "option", "alt": "option", "control": "ctrl", "strg": "ctrl",
    ]

    static func tasten(_ kombi: String) -> [String] {
        kombi.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { tastennamen[$0] ?? $0 }
    }

    private func taste(_ kombi: String) async throws -> String {
        let t = Self.tasten(kombi)
        guard let einzige = t.last else { throw Werkzeugfehler("„\(kombi)“ ist keine Taste.") }
        if t.count == 1 { return try await handeln("press_key", mitModus(["key": .text(einzige)])) }
        return try await handeln("hotkey", mitModus(["keys": .liste(t.map(JSONWert.text))]))
    }

    // MARK: Kurzbefehle ohne Modell

    /// `false`: nicht eindeutig, das Modell soll ran.
    public func kurz(_ k: Kurzbefehl) async throws -> Bool {
        vonVorn()
        switch k {
        case .oeffnen(let name):
            guard Programme.gibtEs(name) else { return false }
            _ = try await ausfuehren(.oeffnen(app: name, adresse: nil))
        case .klicken(let ziel):
            filter = ziel.split(separator: " ").first.map(String.init)
            _ = try await schauen()
            let gesucht = woerter(ziel)
            let treffer = beschriftung.filter { woerter($0.value) == gesucht && rahmen[$0.key] != nil }
            guard treffer.count == 1, let n = treffer.first?.key else { return false }
            let a = Aktion.klicken(.element(n), .links, was: ziel, heikel: false)
            if heikel(a) { return false }  // das Modell geht den Weg mit Rückfrage
            _ = try await ausfuehren(a)
        case .scrollen(let runter, let weit):
            if weit {
                _ = try await fensterWaehlen()
                try freigabe()
                _ = try await taste(runter ? "cmd+down" : "cmd+up")
            } else {
                _ = try await schauen()
                _ = try await ausfuehren(.scrollen(runter ? .runter : .hoch, menge: 8, nil))
            }
        case .taste(let t):
            _ = try await fensterWaehlen()
            try freigabe()
            if heikel(.taste(t, heikel: false)) { return false }
            _ = try await taste(t)
        case .lautstaerke(let um):
            Lautstaerke.aendern(um)
        case .stumm(let an):
            Lautstaerke.stumm(an)
        case .diktat, .schlafen:
            break
        }
        return true
    }

    /// Diktat: Text dorthin, wo die Schreibmarke steht.
    public func diktieren(_ text: String) async throws {
        pid = 0
        _ = try await fensterWaehlen()
        try freigabe()
        _ = try await handeln("type_text", mitModus(["text": .text(text)]))
    }
}

enum Lautstaerke {
    static func aendern(_ um: Int) { skript("set volume output volume ((output volume of (get volume settings)) + (\(um)))") }
    static func stumm(_ an: Bool) { skript("set volume output muted \(an)") }

    private static func skript(_ text: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", text]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

/// Grobes Graubild, um zu merken, ob sich etwas bewegt hat — auch in
/// Programmen, deren Elementliste nichts hergibt.
struct Bildabdruck {
    private let werte: [UInt8]
    private static let seite = 48

    init(_ daten: Data?) {
        let n = Self.seite
        var puffer = [UInt8](repeating: 0, count: n * n)
        if let daten, let bild = NSBitmapImageRep(data: daten)?.cgImage {
            puffer.withUnsafeMutableBytes { p in
                let c = CGContext(
                    data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
                c?.interpolationQuality = .medium
                c?.draw(bild, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
        }
        werte = puffer
    }

    func anders(als b: Bildabdruck, ab felder: Int = 20) -> Bool {
        zip(werte, b.werte).filter { abs(Int($0) - Int($1)) > 10 }.count > felder
    }
}
