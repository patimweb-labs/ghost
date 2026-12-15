import AppKit
import GhostKern
import GhostSystem
import Observation
import ServiceManagement

/// Alle Daten der App und die Ausführung der Wirkungen. Was wann passiert,
/// entscheidet `Ablauf`.
@MainActor @Observable
final class GhostApp {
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
    private(set) var schluesselDa = false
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
        ablauf = Ablauf(weckwort: Weckwort(name: e.weckwort, gelernt: e.gelernt))
        treiber = CuaTreiber.finden().map(CuaTreiber.init(programm:))
        schluesselDa = Schluessel.lesen(e.anbieter) != nil
        sprecher.aenderung = { [weak self] an in self?.sprichtSelbst(an) }
        rechtePruefen()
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
            if einstellungen.spricht { sprecher.sagen(t, stimme: einstellungen.stimme) }
        case .schweigen: sprecher.schweigen()
        case .ton(let t): NSSound(named: [.gehoert: "Tink", .fertig: "Pop", .fehler: "Basso"][t] ?? "Pop")?.play()
        }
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
        ereignis(.uhr(sprichtNutzer: hoerer?.spricht ?? false))
        ticks += 1
        if ticks % 4 == 0 { rechtePruefen() }
    }

    // MARK: Arbeiten

    private func haende() -> CuaHaende? {
        treiber.map {
            CuaHaende(
                treiber: $0, buehne: regie, sicherheit: Sicherheit(sperrliste: einstellungen.sperrliste), darfBedienen: einstellungen.bedienen)
        }
    }

    private func beauftragen(_ auftrag: String) {
        anhalten()
        meldung = nil
        laufNummer += 1
        let nummer = laufNummer
        guard let haende = haende() else { return ereignis(.gescheitert("Die Steuerung fehlt in diesem Bündel.")) }
        guard rechte.bedienung, rechte.bildschirm else {
            return ereignis(.gescheitert("Mir fehlen noch Freigaben. Öffne die Einrichtung im Ghost-Menü."))
        }
        let e = einstellungen
        let schluessel = Schluessel.lesen(e.anbieter) ?? ""
        let modell = ChatModell(adresse: e.adresse, modell: e.modell, schluessel: schluessel)
        if Date().timeIntervalSince(verlaufStand) > 300 { verlauf = [] }
        let bisher = verlauf
        let datum = Date().formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: Erkenner.sprache))
        regie.auf()
        lauf = Task {
            let agent = Agent(denker: modell, haende: haende, gegenueber: self, hoechstens: e.hoechstensSchritte)
            do {
                let antwort = try await agent.laufen(auftrag, verlauf: bisher, datum: datum)
                guard nummer == laufNummer else { return }
                verlauf = (verlauf + [
                    ["role": "user", "content": .text("Auftrag: \(auftrag)")], ["role": "assistant", "content": .text(antwort)],
                ]).suffix(8)
                verlaufStand = Date()
                regie.ab()
                ereignis(.fertig(antwort))
            } catch {
                guard nummer == laufNummer, !Task.isCancelled else { return }
                regie.ab()
                ereignis(.gescheitert(error is CancellationError ? "Abgebrochen." : Self.satz(error)))
            }
        }
    }

    private static func satz(_ e: any Error) -> String {
        (e as? Modellfehler)?.text ?? (e as? Werkzeugfehler)?.text ?? "Das ging schief: \(e.localizedDescription)"
    }

    private func anhalten() {
        laufNummer += 1
        lauf?.cancel()
        lauf = nil
        nachgereichtes = []
        warteErlaubnis?.resume(returning: false)
        warteErlaubnis = nil
        warteAuskunft?.resume(returning: "")
        warteAuskunft = nil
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
                    NSSound(named: "Pop")?.play()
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
        let m = Mikrofon(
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
            case .satz(let t, _, _): print("gehört: \(t)")
            }
            fflush(stdout)
        }

        /// Spielt Aufnahmen in Echtzeit dort ein, wo sonst das Mikrofon liefert.
        func hoerenAusDateien(_ dateien: [String]) async {
            do { try await erkenner.vorbereiten { _ in } } catch { return print(error) }
            let h = Hoerer(erkenner: erkenner) { [weak self] m in
                guard let self else { return }
                if case .satz(let t, _, let selbst) = m { print("gehört: \(t)\(selbst ? " (selbst)" : "")") }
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
        case .satz(let t, let beginn, let selbst):
            zwischentext = ""
            if selbst { return }
            if uebungen > 0 { return ueben(t) }
            ereignis(.gehoert(t, beginn: beginn))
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
        NSSound(named: "Tink")?.play()
    }

    // MARK: Einrichtung

    private func uebernehmen(alt: Einstellungen) {
        guard einstellungen != alt else { return }
        do { try Einstellungsdatei.sichern(einstellungen) } catch { melden("Die Einstellungen ließen sich nicht sichern.") }
        ablauf.weckwort = Weckwort(name: einstellungen.weckwort, gelernt: einstellungen.gelernt)
        if einstellungen.anbieter != alt.anbieter { schluesselDa = Schluessel.lesen(einstellungen.anbieter) != nil }
        if !einstellungen.bedienen, alt.bedienen, ablauf.laeuft { ereignis(.stopp) }
    }

    func anbieterWaehlen(_ a: Anbieter) {
        var e = einstellungen
        e.anbieter = a
        (e.adresse, e.modell) = a.vorgabe
        einstellungen = e
    }

    func schluesselSichern(_ s: String) {
        if !Schluessel.sichern(s.trimmingCharacters(in: .whitespacesAndNewlines)) { melden("Der Schlüsselbund nimmt den Schlüssel nicht an.") }
        schluesselDa = Schluessel.lesen(einstellungen.anbieter) != nil
    }

    /// Prüft den Zugang mit einer Textfrage, ohne Bildschirm.
    func modellPruefen() async -> String {
        let m = ChatModell(adresse: einstellungen.adresse, modell: einstellungen.modell, schluessel: Schluessel.lesen(einstellungen.anbieter) ?? "")
        let start = Date()
        do {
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

    var eingerichtet: Bool { rechte.mikrofon && rechte.bedienung && rechte.bildschirm && einstellungen.bedienen && (schluesselDa || einstellungen.anbieter == .eigener) }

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
}

/// Vom Mikrofonstrom zu erkannten Sätzen. Zwischenstände werden ausgelassen,
/// wenn die Erkennung noch rechnet; fertige Sätze nie.
@MainActor
final class Hoerer {
    enum Meldung {
        case pegel(Float)
        case zwischen(String, selbst: Bool)
        case satz(String, beginn: Date, selbst: Bool)
    }

    nonisolated let zufuhr: AsyncStream<[Float]>.Continuation
    private(set) var spricht = false
    /// Ghost redet gerade. Danach wird alles Mitgehörte verworfen.
    var selbst = false {
        didSet { if oldValue, !selbst { grenze.leeren(); spricht = false; nummer += 1 } }
    }
    private var grenze = Sprachgrenze()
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
            case .ende(let audio):
                // Eine neue Äußerung darf die fertige nicht verdrängen: der Reihe nach.
                spricht = false
                let b = beginn, s = begannSelbst, davor = folge
                folge = Task {
                    await davor?.value
                    let t = (try? await erkenner.erkennen(audio)) ?? ""
                    melden(.satz(t, beginn: b, selbst: s))
                }
            }
        }
        pegelZaehler += 1
        if pegelZaehler % 2 == 0 { melden(.pegel(grenze.pegel)) }
    }
}
