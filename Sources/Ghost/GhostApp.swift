import AppKit
import GhostKern
import GhostSystem
import Observation
import ServiceManagement

/// Alle Daten der App und die Ausführung der Wirkungen. Was wann passiert,
/// entscheidet `Ablauf`.
@MainActor @Observable
final class GhostApp {
    enum Bereich: String, CaseIterable {
        case allgemein, hoeren, antworten, modell, sicherheit, freigaben

        var titel: String {
            switch self {
            case .allgemein: "Allgemein"
            case .hoeren: "Hören"
            case .antworten: "Antworten"
            case .modell: "Modell"
            case .sicherheit: "Sicherheit"
            case .freigaben: "Freigaben"
            }
        }

        var symbol: String {
            switch self {
            case .allgemein: "gearshape"
            case .hoeren: "mic"
            case .antworten: "speaker.wave.2"
            case .modell: "cpu"
            case .sicherheit: "lock.shield"
            case .freigaben: "checkmark.seal"
            }
        }
    }
    /// Der aufgeschlagene Bereich der Einstellungen.
    var bereich = Bereich.allgemein
    /// Was zuletzt verstanden wurde, zum Prüfen in den Einstellungen.
    private(set) var zuletztGehoert = ""

    enum Ohr: Equatable { case aus, laedt(Double), bereit, fehler(String) }

    private(set) var ablauf: Ablauf
    var einstellungen: Einstellungen {
        didSet { uebernehmen(alt: oldValue) }
    }
    private(set) var ohr: Ohr = .aus
    private(set) var pegel: Float = 0
    private(set) var zwischentext = ""
    private(set) var schritt = ""
    private(set) var meldung: String?
    private(set) var rechte = (mikrofon: false, bedienung: false, bildschirm: false)
    /// Wer angemeldet ist oder dass ein Schlüssel da ist; `nil` heißt: kein Zugang.
    private(set) var zugangDa: String?
    private(set) var modelle: [String] = []
    private(set) var meldetAn = false
    /// So viele Proben des Weckworts fehlen noch.
    private(set) var uebungen = 0

    @ObservationIgnored let regie = Buehnenregie()
    @ObservationIgnored private let sprecher = Sprecher()
    @ObservationIgnored private let erkenner = Erkenner()
    @ObservationIgnored private var mikrofon: Mikrofon?
    @ObservationIgnored private var hoerer: Hoerer?
    @ObservationIgnored private let treiber: CuaTreiber?
    @ObservationIgnored private var lauf: Task<Void, Never>?
    @ObservationIgnored private var laufNummer = 0
    @ObservationIgnored private var nachgereichtes: [String] = []
    /// Läuft mit dem Auftrag mit; danach steht hier der letzte.
    @ObservationIgnored private(set) var messung: Messung?
    @ObservationIgnored private var eingriff = Eingriff()
    @ObservationIgnored private var vorarbeit: (auftrag: String, haende: CuaHaende, start: Date, task: Task<Vorarbeit, any Error>)?
    /// Wann der Satz zu Ende gesprochen war, der gerade verarbeitet wird.
    @ObservationIgnored private var satzende: Date?
    @ObservationIgnored private var warteErlaubnis: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var warteAuskunft: CheckedContinuation<String, Never>?
    @ObservationIgnored private var verlauf: [JSONWert] = []
    @ObservationIgnored private var verlaufStand = Date.distantPast
    @ObservationIgnored private var meldungAus: Task<Void, Never>?
    @ObservationIgnored private var diktatfolge: Task<Void, Never>?
    @ObservationIgnored private var uhr: Timer?
    @ObservationIgnored private var ticks = 0
    /// Für `--auftrag` auf der Kommandozeile.
    @ObservationIgnored var beobachter: ((String) -> Void)?

    init() {
        let e = Einstellungsdatei.lesen()
        einstellungen = e
        var a = Ablauf(weckwort: Weckwort(name: e.weckwort, gelernt: e.gelernt))
        a.geduld = e.geduld
        ablauf = a
        treiber = CuaTreiber.finden().map(CuaTreiber.init(programm:))
                sprecher.aenderung = { [weak self] an in self?.sprichtSelbst(an) }
        rechtePruefen()
        zugangPruefen()
        uhr = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: Ablauf

    func ereignis(_ e: Ereignis) {
        for w in ablauf.schritt(e) { wirken(w) }
        switch ablauf.zustand {
        case .arbeitet, .fragt: break
        default: schritt = ""
        }
    }

    private func wirken(_ w: Wirkung) {
        switch w {
        case .beauftragen(let t): beauftragen(t)
        case .nachreichen(let t): nachgereichtes.append(t)
        case .anhalten: anhalten()
        case .erlaubnis(let ja):
            warteErlaubnis?.resume(returning: ja)
            warteErlaubnis = nil
        case .auskunft(let t):
            warteAuskunft?.resume(returning: t)
            warteAuskunft = nil
        case .kurzbefehl(let k): kurz(k)
        case .diktieren(let t): diktieren(t)
        case .sagen(let t):
            melden(t)
            beobachter?(t)
            if einstellungen.spricht { sprecher.sagen(t, stimme: einstellungen.stimme, tempo: einstellungen.tempo) }
        case .schweigen: sprecher.schweigen()
        case .ton(let t): ton([.gehoert: "Tink", .fertig: "Pop", .fehler: "Basso"][t] ?? "Pop")
        }
    }

    private func ton(_ name: String) { if einstellungen.toene { NSSound(named: name)?.play() } }

    func stimmeProben() {
        sprecher.sagen("So klinge ich. Sag einfach, was ich tun soll.", stimme: einstellungen.stimme, tempo: einstellungen.tempo)
    }

    private func melden(_ t: String) {
        meldung = t
        meldungAus?.cancel()
        meldungAus = Task {
            try? await Task.sleep(for: .seconds(6 + Double(t.count) / 14))
            if !Task.isCancelled { meldung = nil }
        }
    }

    private func tick() {
        if ablauf.laeuft, Rechte.gesperrt { ereignis(.stopp) }
        ereignis(.uhr(sprichtNutzer: hoerer?.spricht ?? false))
        ticks += 1
        if ticks % 4 == 0 { rechtePruefen() }
    }

    // MARK: Arbeiten

    private func haende() -> CuaHaende? {
        Rechte.gesperrt ? nil : treiber.map {
            CuaHaende(
                treiber: $0, buehne: regie, sicherheit: Sicherheit(sperrliste: einstellungen.sperrliste, nachfragen: einstellungen.nachfragen), darfBedienen: einstellungen.bedienen, wissen: Wissensablage.lesen())
        }
    }

    func zugegriffen(_ a: Eingriff.Art) {
        eingriff.merken(a)
        // Nach einem Klick oder Scrollen zeigt die Zeichnung womöglich auf etwas anderes.
        if a == .klick { regie.wischen() }
    }

    /// Nach einer kurzen Pause im Satz: schon hinsehen und überlegen. Kommt noch
    /// etwas nach, wird das weggeworfen. Bewegt wird dabei nichts.
    private func vorarbeiten(_ gehoert: String) {
        let e = einstellungen
        guard e.vorarbeiten, e.bedienen, let auftrag = ablauf.vorab(gehoert), !Rechte.gesperrt, rechte.bedienung, rechte.bildschirm else { return }
        if let v = vorarbeit, woerter(v.auftrag) == woerter(auftrag) { return }
        guard let haende = haende() else { return }
        vorarbeit?.task.cancel()
        let bisher = Date().timeIntervalSince(verlaufStand) > 300 ? [] : verlauf
        let datum = Self.datum()
        vorarbeit = (auftrag, haende, Date(), Task {
            let agent = Agent(denker: e.denker(try await Schluessel.ausweis(e)), haende: haende, gegenueber: self, hoechstens: e.hoechstensSchritte)
            return try await agent.vorarbeiten(auftrag, verlauf: bisher, datum: datum, hinweise: e.hinweise)
        })
    }

    private static func datum() -> String { Date().formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: Erkenner.sprache)) }

    private func beauftragen(_ auftrag: String) {
        anhalten()
        meldung = nil
        laufNummer += 1
        messung = nil
        let nummer = laufNummer
        guard !Rechte.gesperrt else { return ereignis(.gescheitert("Der Mac ist gesperrt.")) }
        // Passt die Vorarbeit, geht es mit denselben Händen weiter: Nur sie kennen die Nummern.
        let vorab = vorarbeit.flatMap { woerter($0.auftrag) == woerter(auftrag) && Date().timeIntervalSince($0.start) < 8 ? $0 : nil }
        if vorab == nil { vorarbeit?.task.cancel() }
        vorarbeit = nil
        guard let haende = vorab?.haende ?? haende() else {
            vorab?.task.cancel()
            return ereignis(.gescheitert("Die Steuerung fehlt in diesem Bündel."))
        }
        guard rechte.bedienung, rechte.bildschirm else {
            return ereignis(.gescheitert("Mir fehlen noch Freigaben. Öffne die Einstellungen im Ghost-Menü."))
        }
        let e = einstellungen
        if Date().timeIntervalSince(verlaufStand) > 300 { verlauf = [] }
        let bisher = verlauf
        let datum = Self.datum()
        regie.tempo = e.handtempo.faktor
        regie.auf(rahmen: e.leuchtrahmen)
        messung = Messung(gesprochen: satzende)
        lauf = Task {
            do {
                let agent = Agent(denker: e.denker(try await Schluessel.ausweis(e)), haende: haende, gegenueber: self, hoechstens: e.hoechstensSchritte)
                let fertiges = await withTaskCancellationHandler { try? await vorab?.task.value } onCancel: { vorab?.task.cancel() }
                try Task.checkCancellation()
                // Wer nach dem Hinsehen selbst geklickt hat, sieht jetzt etwas anderes.
                let frisch = vorab.map { !eingriff.veraendert(seit: $0.start) } ?? false
                let antwort = try await agent.laufen(auftrag, verlauf: bisher, datum: datum, hinweise: e.hinweise, vorarbeit: frisch ? fertiges : nil)
                guard nummer == laufNummer else { return }
                verlauf = (verlauf + [
                    ["role": "user", "content": .text("Auftrag: \(auftrag)")], ["role": "assistant", "content": .text(antwort)],
                ]).suffix(8)
                verlaufStand = Date()
                regie.ab()
                messungBeenden(.fertig)
                ereignis(.fertig(antwort))
            } catch {
                guard nummer == laufNummer, !Task.isCancelled else { return }
                regie.ab()
                messungBeenden(.gescheitert)
                ereignis(.gescheitert(error is CancellationError ? "Abgebrochen." : Self.satz(error)))
            }
        }
    }

    private static func satz(_ e: any Error) -> String {
        (e as? Modellfehler)?.text ?? (e as? Werkzeugfehler)?.text ?? "Das ging schief: \(e.localizedDescription)"
    }

    private func messungBeenden(_ a: Messung.Ausgang) {
        guard var m = messung, m.ausgang == .laeuft else { return }
        m.beenden(a)
        messung = m
        beobachter?("(\(m.zeile))")
        // Eine Messung, die sich nicht sichern lässt, darf den Auftrag nicht stören.
        try? Messprotokoll.anhaengen(m)
    }

    private func anhalten() {
        messungBeenden(.abgebrochen)
        laufNummer += 1
        lauf?.cancel()
        lauf = nil
        nachgereichtes = []
        warteErlaubnis?.resume(returning: false)
        warteErlaubnis = nil
        warteAuskunft?.resume(returning: "")
        warteAuskunft = nil
        regie.wischen()
        regie.ab()
    }

    private func kurz(_ k: Kurzbefehl) {
        laufNummer += 1
        let nummer = laufNummer
        lauf = Task {
            do {
                guard let haende = haende() else { return }
                let gut = try await haende.kurz(k)
                guard nummer == laufNummer else { return }
                regie.ab()
                if gut {
                    ton("Pop")
                } else {
                    ereignis(.ansModell(Self.wortlaut(k)))
                }
            } catch {
                guard nummer == laufNummer, !Task.isCancelled else { return }
                regie.ab()
                if error is Modellfehler { wirken(.sagen(Self.satz(error))) } else { ereignis(.ansModell(Self.wortlaut(k))) }
            }
        }
    }

    private static func wortlaut(_ k: Kurzbefehl) -> String {
        switch k {
        case .oeffnen(let t): "Öffne \(t)"
        case .klicken(let t): "Klicke auf \(t)"
        case .scrollen(let runter, let weit): "Scrolle \(weit ? "ganz " : "")nach \(runter ? "unten" : "oben")"
        case .taste(let t): "Drücke \(t)"
        default: ""
        }
    }

    private func diktieren(_ text: String) {
        let davor = diktatfolge
        diktatfolge = Task {
            await davor?.value
            do {
                try await haende()?.diktieren(text + " ")
            } catch {
                melden(Self.satz(error))
            }
        }
    }

    // MARK: Hören

    func hoerenStarten() async {
        guard mikrofon == nil else { return }
        guard await Rechte.mikrofonErbitten() else {
            ohr = .fehler("Das Mikrofon ist nicht freigegeben.")
            return
        }
        ohr = .laedt(0)
        do {
            try await erkenner.vorbereiten { p in Task { @MainActor in if case .laedt = self.ohr { self.ohr = .laedt(p) } } }
        } catch {
            ohr = .fehler(Self.satz(error))
            return
        }
        guard mikrofon == nil else { return }
        let h = Hoerer(erkenner: erkenner) { [weak self] m in
            #if DEBUG
                if CommandLine.arguments.contains("--mikrofon") { Self.mitschreiben(m) }
            #endif
            self?.gehoert(m)
        }
        hoerer = h
        h.pause = einstellungen.sprechpause
        let m = Mikrofon(
            geraet: einstellungen.mikrofon,
            gestoert: { Task { @MainActor in self.ohr = .fehler("Das Mikrofon liefert keinen Ton.") } },
            { [strom = h.zufuhr] in strom.yield($0) })
        mikrofon = m
        m.starten()
        ohr = .bereit
        ereignis(.wecken)
    }

    #if DEBUG
        private static var spitze: Float = 0
        private static var zahl = 0
        private static func mitschreiben(_ m: Hoerer.Meldung) {
            switch m {
            case .pegel(let p):
                spitze = max(spitze, p)
                zahl += 1
                if zahl % 12 == 0 {
                    print("Pegel \(spitze)")
                    spitze = 0
                }
            case .zwischen(let t, _): print("zwischen: \(t)")
            case .pause(let t, _): print("pause: \(t)")
            case .satz(let t, _, _, _): print("gehört: \(t)")
            }
            fflush(stdout)
        }

        /// Spielt Aufnahmen in Echtzeit dort ein, wo sonst das Mikrofon liefert.
        func hoerenAusDateien(_ dateien: [String]) async {
            do { try await erkenner.vorbereiten { _ in } } catch { return print(error) }
            let h = Hoerer(erkenner: erkenner) { [weak self] m in
                guard let self else { return }
                if case .satz(let t, _, _, let selbst) = m { print("gehört: \(t)\(selbst ? " (selbst)" : "")") }
                let vorher = ablauf.zustand
                gehoert(m)
                if ablauf.zustand != vorher { print("→ \(ablauf.zustand)"); fflush(stdout) }
            }
            hoerer = h
            ohr = .bereit
            ereignis(.wecken)
            for d in dateien {
                let stille = [Float](repeating: 0.0005, count: 16_000)
                var proben = Double(d).map { [Float](repeating: 0.0005, count: Int($0 * 16_000)) } ?? ((try? Aufnahme.lesen(d)) ?? []) + stille
                while !proben.isEmpty {
                    h.zufuhr.yield(Array(proben.prefix(1600)))
                    proben.removeFirst(min(1600, proben.count))
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            print("Ende: \(ablauf.zustand)")
        }
    #endif

    func hoerenBeenden() {
        mikrofon?.stoppen()
        mikrofon = nil
        hoerer?.beenden()
        hoerer = nil
        ohr = .aus
        pegel = 0
        ereignis(.schlafen)
    }

    private func gehoert(_ m: Hoerer.Meldung) {
        switch m {
        case .pegel(let p):
            if abs(p - pegel) > 0.002 { pegel = p }
        case .zwischen(let t, let selbst):
            if selbst {
                if unterbricht(t, eigenes: sprecher.text, weckwort: ablauf.weckwort) {
                    // Erst still sein, dann zuhören.
                    sprecher.schweigen()
                    if woerter(t).last.map({ ["stopp", "stop", "halt"].contains($0) }) == true { ereignis(.stopp) } else { ereignis(.sprechtaste) }
                }
                return
            }
            guard uebungen == 0 else { return }
            zwischentext = t
            ereignis(.zwischen(t))
        case .pause(let t, let selbst):
            if !selbst, uebungen == 0 { vorarbeiten(t) }
        case .satz(let t, let beginn, let ende, let selbst):
            zwischentext = ""
            if selbst { return }
            if !t.isEmpty { zuletztGehoert = t }
            if uebungen > 0 { return ueben(t) }
            satzende = ende
            ereignis(.gehoert(t, beginn: beginn))
            satzende = nil
        }
    }

    private func sprichtSelbst(_ an: Bool) { hoerer?.selbst = an }

    func uebenStarten() {
        einstellungen.gelernt = []
        uebungen = 3
    }

    private func ueben(_ t: String) {
        let w = woerter(t)
        // Ganze Sätze und Allerweltswörter taugen nicht als Weckwort.
        guard (1...4).contains(w.count), w.joined().count >= 4, w.count >= 2 || w.joined().count >= 5, Zuruf.lesen(t) == nil else { return }
        let neu = w.joined(separator: " ")
        if !einstellungen.gelernt.contains(neu) { einstellungen.gelernt.append(neu) }
        uebungen -= 1
        ton("Tink")
    }

    // MARK: Einrichtung

    private func uebernehmen(alt: Einstellungen) {
        guard einstellungen != alt else { return }
        do { try Einstellungsdatei.sichern(einstellungen) } catch { melden("Die Einstellungen ließen sich nicht sichern.") }
        ablauf.weckwort = Weckwort(name: einstellungen.weckwort, gelernt: einstellungen.gelernt)
        ablauf.geduld = einstellungen.geduld
        hoerer?.pause = einstellungen.sprechpause
        if einstellungen.mikrofon != alt.mikrofon, mikrofon != nil {
            hoerenBeenden()
            Task { await hoerenStarten() }
        }
        if einstellungen.anbieter != alt.anbieter || einstellungen.zugang != alt.zugang { zugangPruefen() }
        if !einstellungen.bedienen, alt.bedienen, ablauf.laeuft { ereignis(.stopp) }
    }

    /// Alles auf Anfang, außer dem, was man mühsam eingerichtet hat.
    func zuruecksetzen() {
        var e = Einstellungen()
        (e.anbieter, e.zugang, e.adresse, e.modell) = (einstellungen.anbieter, einstellungen.zugang, einstellungen.adresse, einstellungen.modell)
        (e.weckwort, e.gelernt, e.hinweise) = (einstellungen.weckwort, einstellungen.gelernt, einstellungen.hinweise)
        einstellungen = e
    }

    func anbieterWaehlen(_ a: Anbieter) {
        var e = einstellungen
        e.anbieter = a
        e.zugang = a.zugaenge.first ?? .schluessel
        (e.adresse, e.modell) = a.vorgabe
        einstellungen = e
    }

    /// Sieht nach, ob der gewählte Zugang steht, und lädt seine Modelle.
    func zugangPruefen() {
        zugangDa = nil
        modelle = []
        let e = einstellungen
        Task {
            let da: String?
            switch (e.anbieter, e.zugang) {
            case (.openai, .konto): da = await ChatGPT.shared.wer()
            case (.claude, .konto): da = (try? await ClaudeKonto.token()) == nil ? nil : "Angemeldet"
            default: da = Schluessel.lesen(e.anbieter, e.zugang) == nil ? nil : "Schlüssel ist gesichert"
            }
            guard e.anbieter == einstellungen.anbieter, e.zugang == einstellungen.zugang else { return }
            zugangDa = da
            guard da != nil || e.anbieter == .eigener, let a = try? await Schluessel.ausweis(e), let m = try? await e.modelle(a) else { return }
            if e.anbieter == einstellungen.anbieter, e.zugang == einstellungen.zugang { modelle = m }
        }
    }

    func schluesselSichern(_ s: String) -> String {
        let gut = Schluessel.sichern(s.trimmingCharacters(in: .whitespacesAndNewlines), einstellungen.anbieter)
        zugangPruefen()
        return gut ? "" : "Der Schlüsselbund nimmt den Schlüssel nicht an."
    }

    /// Öffnet den Browser; liefert eine Meldung für die Einstellungen.
    func anmelden() async -> String {
        guard !meldetAn else { return "" }
        meldetAn = true
        defer { meldetAn = false }
        let a = einstellungen.anbieter
        do {
            if a == .openai { try await ChatGPT.shared.anmelden() } else { try await ClaudeKonto.anmelden() }
            zugangPruefen()
            NSApp.activate()
            return a == .openai ? "Ghost nutzt jetzt dein ChatGPT-Abo." : "Angemeldet."
        } catch { return Self.satz(error) }
    }

    func anmeldenAbbrechen() { Task { await ChatGPT.shared.abbrechen() } }

    func abmelden(vergessen: Bool) async -> String {
        let gut = await ChatGPT.shared.abmelden(vergessen: vergessen)
        zugangPruefen()
        return gut ? "Abgemeldet." : "Hier abgemeldet, ChatGPT hat es aber nicht bestätigt. Trenne Ghost in den ChatGPT-Einstellungen."
    }

    /// Prüft den Zugang mit einer Textfrage, ohne Bildschirm.
    func modellPruefen() async -> String {
        let e = einstellungen
        do {
            let m = e.denker(try await Schluessel.ausweis(e))
            let start = Date()
            _ = try await m.antworten([["role": "user", "content": "Antworte nur mit: bereit"]], werkzeuge: [])
            return String(format: "Antwortet in %.1f Sekunden.", locale: Erkenner.sprache, Date().timeIntervalSince(start))
        } catch {
            return Self.satz(error)
        }
    }

    private func rechtePruefen() {
        let neu = (mikrofon: Rechte.mikrofon, bedienung: Rechte.bedienungshilfen, bildschirm: Rechte.bildschirm)
        guard neu != rechte else { return }
        rechte = neu
        // Der Dienst kennt nur die Rechte, die es bei seinem Start gab.
        if let treiber { Task { await treiber.beenden() } }
    }

    var eingerichtet: Bool { rechte.mikrofon && rechte.bedienung && rechte.bildschirm && einstellungen.bedienen && (zugangDa != nil || einstellungen.anbieter == .eigener) }

    var beimAnmelden: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
                melden("Das Starten beim Anmelden ließ sich nicht ändern.")
            }
        }
    }

    func beenden() {
        anhalten()
        mikrofon?.stoppen()
        treiber?.sofortBeenden()
    }

    // MARK: Anzeige

    var leiste: LeistenInhalt? {
        if uebungen > 0 { return LeistenInhalt(zeile: "Sag „Hey \(einstellungen.weckwort)“", hilfe: "Noch \(uebungen)-mal, mit kurzer Pause dazwischen.", hoert: true) }
        switch ablauf.zustand {
        case .hoert:
            if let meldung, zwischentext.isEmpty { return LeistenInhalt(zeile: meldung, hilfe: "Du kannst direkt weiterreden.", hoert: true, gross: true) }
            return LeistenInhalt(zeile: zwischentext.isEmpty ? "Ich höre …" : zwischentext, hoert: true, gross: true)
        case .arbeitet(let auftrag):
            return LeistenInhalt(zeile: schritt.isEmpty ? "Ich sehe nach …" : schritt, hilfe: auftrag, anhalten: true)
        case .fragt(let frage, let art, _, _):
            return LeistenInhalt(
                zeile: frage, hilfe: zwischentext.isEmpty ? "Sprich einfach deine Antwort." : zwischentext, hoert: true, anhalten: art == .offen,
                jaNein: art == .erlaubnis, gross: true)
        case .diktiert:
            return LeistenInhalt(zeile: zwischentext.isEmpty ? "Ich schreibe mit." : zwischentext, hilfe: meldung ?? "Sag „Diktat Ende“, wenn du fertig bist.", hoert: true, gross: true)
        case .bereit, .schlaeft:
            return meldung.map { LeistenInhalt(zeile: $0, gross: true) }
        }
    }

    var menuezeile: String {
        if case .fehler(let f) = ohr { return f }
        if case .laedt = ohr { return "Spracherkennung wird geladen …" }
        if !eingerichtet { return "Die Einrichtung ist noch nicht fertig." }
        switch ablauf.zustand {
        case .schlaeft: return ohr == .aus ? "Das Mikrofon ist aus." : "Schläft. Sag „Hey \(einstellungen.weckwort), wach auf“."
        case .bereit: return "Sag „Hey \(einstellungen.weckwort)“."
        case .hoert: return "Hört zu."
        case .arbeitet: return "Arbeitet."
        case .fragt: return "Wartet auf deine Antwort."
        case .diktiert: return "Schreibt mit."
        }
    }

    var symbol: String {
        switch ablauf.zustand {
        case .schlaeft: "moon.zzz"
        case .bereit: "waveform"
        case .hoert, .diktiert: "mic.fill"
        case .arbeitet: "cursorarrow.rays"
        case .fragt: "questionmark.bubble"
        }
    }
}

extension GhostApp: Gegenueber {
    func schritt(_ text: String) async {
        schritt = text
        beobachter?("· " + text)
    }

    func erlaubt(_ frage: String) async -> Bool {
        await withCheckedContinuation { c in
            guard case .arbeitet = ablauf.zustand, !Task.isCancelled else { return c.resume(returning: false) }
            warteErlaubnis = c
            ereignis(.frage(frage, .erlaubnis))
        }
    }

    func frage(_ text: String) async -> String {
        await withCheckedContinuation { c in
            guard case .arbeitet = ablauf.zustand, !Task.isCancelled else { return c.resume(returning: "") }
            warteAuskunft = c
            ereignis(.frage(text, .offen))
        }
    }

    func nachgereicht() async -> [String] {
        defer { nachgereichtes = [] }
        return nachgereichtes
    }

    func gemessen(_ p: Messpunkt) async { messung?.merken(p) }

    func platzLassen(vor a: Aktion, seit: Date) async -> Bool {
        guard a.bewegt else { return false }
        while !Task.isCancelled {
            let rest = eingriff.wartezeit(a)
            if rest <= 0 { break }
            schritt = "Du bist dran, ich warte."
            try? await Task.sleep(for: .seconds(rest))
        }
        return eingriff.veraendert(seit: seit)
    }
}

/// Vom Mikrofonstrom zu erkannten Sätzen. Zwischenstände werden ausgelassen,
/// wenn die Erkennung noch rechnet; fertige Sätze nie.
@MainActor
final class Hoerer {
    enum Meldung {
        case pegel(Float)
        case zwischen(String, selbst: Bool)
        /// Es ist kurz still, vielleicht war das alles.
        case pause(String, selbst: Bool)
        case satz(String, beginn: Date, ende: Date, selbst: Bool)
    }

    nonisolated let zufuhr: AsyncStream<[Float]>.Continuation
    private(set) var spricht = false
    /// Ghost redet gerade. Danach wird alles Mitgehörte verworfen.
    var selbst = false {
        didSet { if oldValue, !selbst { grenze.leeren(); spricht = false; nummer += 1 } }
    }
    private var grenze = Sprachgrenze()
    var pause: Double {
        get { grenze.stilleEnde }
        set { grenze.stilleEnde = newValue }
    }
    private var beginn = Date()
    private var begannSelbst = false
    private var nummer = 0
    private var rechnet = false
    private var verbraucher: Task<Void, Never>?
    private var folge: Task<Void, Never>?
    private var pegelZaehler = 0
    private let erkenner: Erkenner
    private let melden: (Meldung) -> Void

    init(erkenner: Erkenner, melden: @escaping (Meldung) -> Void) {
        self.erkenner = erkenner
        self.melden = melden
        let (strom, zufuhr) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(200))
        self.zufuhr = zufuhr
        verbraucher = Task { [weak self] in
            for await proben in strom { self?.verarbeiten(proben) }
        }
    }

    func beenden() {
        zufuhr.finish()
        verbraucher?.cancel()
    }

    private func verarbeiten(_ proben: [Float]) {
        for e in grenze.hoere(proben) {
            switch e {
            case .beginn:
                nummer += 1
                beginn = Date()
                begannSelbst = selbst
                spricht = true
            case .verworfen:
                spricht = false
                nummer += 1
                melden(.zwischen("", selbst: begannSelbst))
            case .zwischen(let audio):
                guard !rechnet else { continue }
                rechnet = true
                let n = nummer, s = begannSelbst
                Task {
                    let t = (try? await erkenner.erkennen(audio)) ?? ""
                    rechnet = false
                    if n == nummer, spricht, !t.isEmpty { melden(.zwischen(t, selbst: s)) }
                }
            case .pause(let audio):
                let n = nummer, s = begannSelbst
                Task {
                    let t = (try? await erkenner.erkennen(audio)) ?? ""
                    if n == nummer, !t.isEmpty { melden(.pause(t, selbst: s)) }
                }
            case .ende(let audio):
                // Eine neue Äußerung darf die fertige nicht verdrängen: der Reihe nach.
                spricht = false
                let b = beginn, s = begannSelbst, davor = folge
                // Die Sprechpause am Schluss gehört schon zum Warten.
                let schluss = Date() - pause
                folge = Task {
                    await davor?.value
                    let t = (try? await erkenner.erkennen(audio)) ?? ""
                    melden(.satz(t, beginn: b, ende: schluss, selbst: s))
                }
            }
        }
        pegelZaehler += 1
        if pegelZaehler % 2 == 0 { melden(.pegel(grenze.pegel)) }
    }
}
