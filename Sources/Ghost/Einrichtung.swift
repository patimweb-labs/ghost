import AppKit
import GhostKern
import GhostSystem
import SwiftUI
import UniformTypeIdentifiers

struct Einrichtung: View {
    @Bindable var app: GhostApp
    @Environment(\.thema) private var t
    @State private var schluessel = ""
    @State private var pruefung = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: .m(.a1)) {
                ForEach(GhostApp.Bereich.allCases, id: \.self) { b in
                    Reiter(titel: b.titel, symbol: b.symbol, gewaehlt: app.bereich == b, warnt: b == .freigaben && !app.eingerichtet) { app.bereich = b }
                }
                Spacer()
            }
            .padding(.m(.a3))
            .frame(width: .m(.leisteSeite))
            .background(t(.flaeche))
            Rectangle().fill(t(.linie)).frame(width: .m(.rand))
            ScrollView {
                VStack(alignment: .leading, spacing: .m(.a6)) {
                    Text(app.bereich.titel).font(.ghost(.schriftTitel, .semibold))
                    switch app.bereich {
                    case .allgemein: allgemein
                    case .hoeren: hoeren
                    case .antworten: antworten
                    case .modell: modell
                    case .sicherheit: sicherheit
                    case .freigaben: freigaben
                    }
                }
                .padding(.m(.a6))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.ghost(.schrift))
        .background(t(.grund))
        .frame(minWidth: .m(.einrichtungBreite), minHeight: .m(.einrichtungHoehe) / 2)
    }

    // MARK: Bausteine

    private func abschnitt<I: View>(_ titel: String = "", @ViewBuilder _ inhalt: () -> I) -> some View {
        VStack(alignment: .leading, spacing: .m(.a3)) {
            if !titel.isEmpty { Text(titel).font(.ghost(.schriftGross, .semibold)) }
            VStack(alignment: .leading, spacing: .m(.a4), content: inhalt)
                .padding(.m(.a4))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(t(.flaeche))
                .overlay { Rectangle().strokeBorder(t(.linie), lineWidth: .m(.rand)) }
        }
    }

    private func zeile<I: View>(_ titel: String, _ text: String = "", @ViewBuilder _ rechts: () -> I) -> some View {
        HStack(spacing: .m(.a4)) {
            VStack(alignment: .leading, spacing: .m(.ringStrich)) {
                Text(titel)
                if !text.isEmpty { leise(text) }
            }
            Spacer(minLength: 0)
            rechts()
        }
    }

    private func leise(_ text: String) -> some View {
        Text(text).font(.ghost(.schriftKlein)).foregroundStyle(t(.textLeise)).fixedSize(horizontal: false, vertical: true)
    }

    private func schalter(_ name: String, _ text: String = "", _ wert: Binding<Bool>) -> some View {
        zeile(name, text) { Toggle(name, isOn: wert).labelsHidden().toggleStyle(.switch).pointerStyle(.link) }
    }

    private func regler(_ name: String, _ text: String, _ wert: Binding<Double>, _ grenzen: ClosedRange<Double>, _ schritt: Double, _ anzeige: String) -> some View {
        zeile(name, text) {
            HStack(spacing: .m(.a2)) {
                Slider(value: wert, in: grenzen, step: schritt) { Text(name) }.labelsHidden().frame(width: .m(.feldBreite) * 0.6).pointerStyle(.link)
                Text(anzeige).monospacedDigit().foregroundStyle(t(.textLeise)).frame(width: .m(.feldBreite) * 0.3, alignment: .trailing)
            }
        }
    }

    private func auswahl<W: Hashable>(_ name: String, _ text: String = "", _ wert: Binding<W>, _ werte: [(W, String)]) -> some View {
        zeile(name, text) {
            Picker(name, selection: wert) { ForEach(werte, id: \.0) { Text($0.1).tag($0.0) } }
                .labelsHidden().frame(maxWidth: .m(.feldBreite) * 1.3, alignment: .trailing).fixedSize(horizontal: false, vertical: true).pointerStyle(.link)
        }
    }

    private static func sekunden(_ s: Double) -> String { s.formatted(.number.precision(.fractionLength(0...2)).locale(Erkenner.sprache)) + " s" }

    // MARK: Bereiche

    @ViewBuilder private var allgemein: some View {
        abschnitt {
            auswahl("Aussehen", "", $app.einstellungen.thema, Themenwahl.allCases.map { ($0, $0.rawValue.capitalized) })
            schalter("Leuchtrahmen", "Zeigt am Bildschirmrand, dass Ghost gerade arbeitet.", $app.einstellungen.leuchtrahmen)
            auswahl("Arbeitstempo", "Wie schnell der Zeiger fährt. Ruhig, wenn du zusehen willst.", $app.einstellungen.handtempo, Handtempo.allCases.map { ($0, $0.rawValue.capitalized) })
            schalter("Vorarbeiten", "Überlegt schon in der Sprechpause den ersten Schritt. Schneller, kostet aber ein paar Anfragen mehr.", $app.einstellungen.vorarbeiten)
            schalter("Töne", "Kurzes Signal beim Zuhören, wenn etwas fertig ist und bei Fehlern.", $app.einstellungen.toene)
            schalter("Beim Anmelden starten", "Dann brauchst du auch zum Starten keine Maus.", $app.beimAnmelden)
        }
        abschnitt("Was Ghost über dich wissen soll") {
            leise("Zum Beispiel: „Mit Tobi meine ich Tobias Muster. Webseiten immer in Safari öffnen.“ Das geht mit jedem Auftrag an das Modell, also keine Passwörter.")
            TextEditor(text: $app.einstellungen.hinweise)
                .font(.ghost(.schrift)).scrollContentBackground(.hidden).padding(.m(.a2)).frame(height: .m(.textHoehe))
                .background(t(.grund)).overlay { Rectangle().strokeBorder(t(.linieStark), lineWidth: .m(.rand)) }
        }
        abschnitt {
            zeile("Zurücksetzen", "Modell, Weckwort und dein Text oben bleiben. Maus und Tastatur sind danach aus.") {
                Knopf(titel: "Zurücksetzen") { app.zuruecksetzen() }
            }
        }
    }

    @ViewBuilder private var hoeren: some View {
        abschnitt("Mikrofon") {
            auswahl("Gerät", "", $app.einstellungen.mikrofon, [(nil, "Wie in macOS eingestellt")] + geraete)
            zeile("Pegel", app.zuletztGehoert.isEmpty ? "Sprich etwas, dann steht hier, was ankommt." : "Verstanden: „\(app.zuletztGehoert)“") {
                if app.ohr == .bereit {
                    ProgressView(value: min(1, Double(app.pegel) * 12)).frame(width: .m(.feldBreite) * 0.6)
                } else {
                    Knopf(titel: "Mikrofon einschalten") { Task { await app.hoerenStarten() } }
                }
            }
        }
        abschnitt("Weckwort") {
            zeile("Name", "Du rufst „Hey \(app.einstellungen.weckwort)“.") {
                TextField("Name", text: Binding(
                    get: { app.einstellungen.weckwort },
                    set: { neu in
                        var e = app.einstellungen
                        e.weckwort = neu
                        e.gelernt = []
                        app.einstellungen = e
                    })
                ).textFieldStyle(.roundedBorder).frame(width: .m(.feldBreite) * 0.6)
            }
            zeile("Einüben", app.einstellungen.gelernt.isEmpty
                ? "Sag es dreimal, dann erkennt Ghost deine Aussprache sicher." : "Gehört: \(app.einstellungen.gelernt.joined(separator: ", "))") {
                if app.uebungen > 0 { Text("Noch \(app.uebungen)-mal").foregroundStyle(t(.akzent)) } else if app.ohr == .bereit {
                    Knopf(titel: app.einstellungen.gelernt.isEmpty ? "Einüben" : "Neu einüben") { app.uebenStarten() }
                }
            }
            auswahl("Sprechtaste", "Kurz antippen statt zu rufen.", $app.einstellungen.sprechtaste, Sprechtaste.allCases.map { ($0, $0.titel) })
        }
        abschnitt("Geduld") {
            regler("Weiter zuhören", "So lange kannst du nach dem Rufen oder einer Antwort ohne Weckwort weiterreden.",
                $app.einstellungen.geduld, Einstellungen.geduldGrenzen, 1, Self.sekunden(app.einstellungen.geduld))
            regler("Sprechpause", "So lange Stille beendet einen Satz. Länger, wenn Ghost dir ins Wort fällt.",
                $app.einstellungen.sprechpause, Einstellungen.pausenGrenzen, 0.05, Self.sekunden(app.einstellungen.sprechpause))
        }
    }

    /// Ein gewähltes, aber abgezogenes Mikrofon bleibt sichtbar.
    private var geraete: [(String?, String)] {
        let da: [(String?, String)] = Mikrofon.geraete().map { ($0.id, $0.name) }
        guard let m = app.einstellungen.mikrofon, !da.contains(where: { $0.0 == m }) else { return da }
        return da + [(m, "Nicht angeschlossen")]
    }

    private var antworten: some View {
        abschnitt {
            schalter("Vorlesen", "Ghost sagt dir das Ergebnis. Sonst steht es nur in der Leiste.", $app.einstellungen.spricht)
            if app.einstellungen.spricht {
                auswahl("Stimme", "Schönere Stimmen lädst du in den Systemeinstellungen unter Bedienungshilfen.", $app.einstellungen.stimme,
                    [(nil, "Automatisch")] + Sprecher.stimmen().map { ($0.id, $0.name) })
                regler("Tempo", "", $app.einstellungen.tempo, Einstellungen.tempoGrenzen, 0.02,
                    "\(Int((app.einstellungen.tempo / 0.5 * 100).rounded())) %")
                Knopf(titel: "Probe hören") { app.stimmeProben() }
            }
        }
    }

    @ViewBuilder private var modell: some View {
        abschnitt {
            auswahl("Anbieter", "Bekommt deinen Auftrag, den Inhalt des aktiven Fensters und ein Bild davon.",
                Binding(get: { app.einstellungen.anbieter }, set: { app.anbieterWaehlen($0); pruefung = "" }), Anbieter.allCases.map { ($0, $0.titel) })
            if app.einstellungen.anbieter == .eigener {
                zeile("Adresse") { TextField("Adresse", text: $app.einstellungen.adresse).textFieldStyle(.roundedBorder).frame(width: .m(.feldBreite) * 1.3) }
            }
            if app.einstellungen.anbieter.zugaenge.count > 1 {
                auswahl("Zugang", "", $app.einstellungen.zugang, app.einstellungen.anbieter.zugaenge.map { ($0, app.einstellungen.anbieter.titel($0)) })
            }
            zugang
            zeile("Modell", "Muss Bilder und Werkzeugaufrufe können.") {
                TextField("Modell", text: $app.einstellungen.modell).textFieldStyle(.roundedBorder).frame(width: .m(.feldBreite))
                if !app.modelle.isEmpty {
                    Menu("Wählen") { ForEach(app.modelle, id: \.self) { m in Button(m) { app.einstellungen.modell = m } } }.fixedSize().pointerStyle(.link)
                }
            }
            zeile("Probe", pruefung) {
                Knopf(titel: "Zugang prüfen") {
                    pruefung = "Prüfe …"
                    Task { pruefung = await app.modellPruefen() }
                }
            }
        }
        abschnitt("Grenzen") {
            regler("Höchstens Schritte", "Danach bricht Ghost einen Auftrag ab und fragt dich.",
                Binding(get: { Double(app.einstellungen.hoechstensSchritte) }, set: { app.einstellungen.hoechstensSchritte = Int($0) }),
                Double(Einstellungen.schrittGrenzen.lowerBound)...Double(Einstellungen.schrittGrenzen.upperBound), 10, "\(app.einstellungen.hoechstensSchritte)")
        }
    }

    @ViewBuilder private var zugang: some View {
        let a = app.einstellungen.anbieter
        switch app.einstellungen.zugang {
        case .pi:
            if app.zugangDa == nil { Text("In pi ist dafür kein Schlüssel hinterlegt.").foregroundStyle(t(.warnung)) }
        case .schluessel:
            zeile("Schlüssel", a == .eigener ? "Liegt im Schlüsselbund. Für lokale Modelle nicht nötig." : "Liegt im Schlüsselbund.") {
                if let s = a.schluesselseite.flatMap(URL.init) { Link("Schlüssel holen", destination: s).foregroundStyle(t(.akzent)).pointerStyle(.link) }
                SecureField(app.zugangDa ?? "Schlüssel", text: $schluessel).textFieldStyle(.roundedBorder).frame(width: .m(.feldBreite) * 0.8)
                Knopf(titel: schluessel.isEmpty && app.zugangDa != nil ? "Löschen" : "Sichern") { pruefung = app.schluesselSichern(schluessel); schluessel = "" }
            }
        case .konto where a == .claude:
            if ClaudeKonto.programm == nil {
                zeile("Anmeldung", "Dafür braucht es einmalig Anthropics Programm ant: \(ClaudeKonto.einbau)") {
                    Knopf(titel: "Befehl kopieren") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ClaudeKonto.einbau, forType: .string)
                    }
                    Knopf(titel: "Erneut suchen") { app.zugangPruefen() }
                }
            } else {
                zeile("Anmeldung", app.zugangDa ?? "Im Browser, bei deinem Console-Konto.") {
                    Knopf(titel: app.meldetAn ? "Warte auf den Browser …" : app.zugangDa == nil ? "Bei Claude anmelden" : "Neu anmelden", art: app.zugangDa == nil ? .haupt : .neben) { anmelden() }
                }
            }
            leise("Abgerechnet wird über die Claude Console. Ein Pro- oder Max-Abo lässt Anthropic in fremden Programmen nicht zu.")
        case .konto:
            if let wer = app.zugangDa {
                zeile("Nutzt dein ChatGPT-Abo", wer) {
                    if let u = URL(string: "https://chatgpt.com/settings/usage") { Link("Nutzung verwalten", destination: u).foregroundStyle(t(.akzent)).pointerStyle(.link) }
                    Knopf(titel: "Abmelden") { Task { pruefung = await app.abmelden(vergessen: false) } }
                    Knopf(titel: "Konto vergessen") { Task { pruefung = await app.abmelden(vergessen: true) } }
                }
            } else {
                zeile("ChatGPT-Abo nutzen", "Geht mit Plus und Pro. Ghost sieht deine Chats nicht.") {
                    if app.meldetAn { Knopf(titel: "Abbrechen") { app.anmeldenAbbrechen() } } else { Knopf(titel: "Mit ChatGPT fortfahren", art: .haupt) { anmelden() } }
                }
            }
        }
    }

    private func anmelden() {
        pruefung = "Weiter geht es im Browser."
        Task { pruefung = await app.anmelden() }
    }

    @ViewBuilder private var sicherheit: some View {
        abschnitt {
            schalter("Maus und Tastatur benutzen", "Solange das aus ist, sieht Ghost nur zu und zeigt.", $app.einstellungen.bedienen)
            leise("Vor dem Löschen, Kaufen und Bezahlen fragt Ghost immer. Schweigen heißt nein.")
        }
        programme("Vor dem Absenden fragen", "Teams, Outlook, Mail, Slack, WhatsApp und ähnliche gehören fest dazu. Hier kannst du weitere ergänzen, etwa deinen Browser.", $app.einstellungen.nachfragen)
        programme("Gesperrte Programme", "Hier sieht und tut Ghost nichts.", $app.einstellungen.sperrliste)
    }

    private func programme(_ titel: String, _ text: String, _ liste: Binding<[String]>) -> some View {
        abschnitt(titel) {
            leise(text)
            ForEach(liste.wrappedValue, id: \.self) { b in
                Programmzeile(buendel: b) { liste.wrappedValue.removeAll { $0 == b } }
            }
            Menu("Programm hinzufügen") {
                ForEach(Self.laufende(ohne: liste.wrappedValue), id: \.id) { p in Button(p.name) { liste.wrappedValue.append(p.id) } }
                Divider()
                Button("Anderes Programm …") {
                    if let b = Self.programmWaehlen(), !liste.wrappedValue.contains(b) { liste.wrappedValue.append(b) }
                }
            }.fixedSize().pointerStyle(.link)
        }
    }

    private static func laufende(ohne: [String]) -> [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
            .filter { !ohne.contains($0.0) && $0.0 != Bundle.main.bundleIdentifier }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    private static func programmWaehlen() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = "Wählen"
        guard p.runModal() == .OK, let u = p.url else { return nil }
        return Bundle(url: u)?.bundleIdentifier
    }

    private func recht(_ titel: String, _ text: String, _ da: Bool, _ tun: @escaping () -> Void) -> some View {
        zeile(titel, text) {
            if da { Label("Erlaubt", systemImage: "checkmark").foregroundStyle(t(.gut)) } else { Knopf(titel: "Erlauben", art: .haupt, tun: tun) }
        }
    }

    @ViewBuilder private var freigaben: some View {
        abschnitt {
            Text(app.eingerichtet ? "Alles bereit. Sag „Hey \(app.einstellungen.weckwort)“ und was du möchtest." : "Das braucht Ghost, um den Mac mit der Stimme zu steuern.")
            recht("Mikrofon", "Ghost wartet auf dein Weckwort. Erkannt wird auf diesem Mac, aufgezeichnet wird nichts.", app.rechte.mikrofon) {
                Task { await app.hoerenStarten() }
            }
            recht("Bedienungshilfen", "Zum Lesen der Fenster, Klicken und Tippen.", app.rechte.bedienung, Rechte.bedienungshilfenErbitten)
            recht("Bildschirmaufnahme", "Für das Bild des Fensters. Wirkt erst nach einem Neustart von Ghost.", app.rechte.bildschirm, Rechte.bildschirmErbitten)
            schalter("Maus und Tastatur benutzen", "Ab Werk aus. Solange das aus ist, sieht Ghost nur zu und zeigt.", $app.einstellungen.bedienen)
            if !app.rechte.bildschirm || !app.rechte.bedienung { Knopf(titel: "Ghost neu starten", tun: neuStarten) }
        }
    }

    private func neuStarten() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

private struct Reiter: View {
    let titel: String
    let symbol: String
    let gewaehlt: Bool
    let warnt: Bool
    let tun: () -> Void
    @Environment(\.thema) private var t
    @State private var drauf = false

    var body: some View {
        Button(action: tun) {
            HStack(spacing: .m(.a2)) {
                Image(systemName: symbol).frame(width: .m(.symbol))
                Text(titel)
                Spacer(minLength: 0)
                if warnt { Rectangle().fill(t(.warnung)).frame(width: .m(.punkt), height: .m(.punkt)).accessibilityLabel("Noch nicht fertig") }
            }
            .padding(.horizontal, .m(.a2)).padding(.vertical, .m(.a2))
            .foregroundStyle(gewaehlt ? t(.akzent) : t(.text))
            .background(gewaehlt || drauf ? t(.schwebend) : .clear)
            .overlay(alignment: .leading) { if gewaehlt { Rectangle().fill(t(.akzent)).frame(width: .m(.kante)) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { drauf = $0 }
        .accessibilityAddTraits(gewaehlt ? .isSelected : [])
    }
}

/// Programm mit Symbol und Namen; ist es nicht installiert, bleibt die Kennung.
private struct Programmzeile: View {
    let buendel: String
    let entfernen: () -> Void

    var body: some View {
        let ort = NSWorkspace.shared.urlForApplication(withBundleIdentifier: buendel)
        HStack(spacing: .m(.a2)) {
            Image(nsImage: ort.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application))
                .resizable().frame(width: .m(.symbol), height: .m(.symbol))
            Text(ort.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? buendel)
            Spacer(minLength: 0)
            Knopf(titel: "Entfernen", tun: entfernen)
        }
    }
}

struct Schreibfeld: View {
    let senden: (String) -> Void
    @State private var text = ""
    @FocusState private var fokus: Bool
    @Environment(\.thema) private var t

    var body: some View {
        TextField("Was soll Ghost tun?", text: $text)
            .textFieldStyle(.plain).font(.ghost(.schriftTitel)).focused($fokus)
            .onSubmit { senden(text) }
            .padding(.m(.a4)).frame(width: .m(.leisteBreite)).background(t(.flaeche))
            .onAppear { fokus = true }
    }
}
