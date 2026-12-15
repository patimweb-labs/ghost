import GhostKern
import GhostSystem
import SwiftUI

struct Einrichtung: View {
    @Bindable var app: GhostApp
    @Environment(\.thema) private var t
    @State private var schluessel = ""
    @State private var pruefung = ""
    @State private var sperre = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .m(.a6)) {
                VStack(alignment: .leading, spacing: .m(.a1)) {
                    Text("Ghost einrichten").font(.ghost(.schriftTitel, .semibold))
                    Text(app.eingerichtet ? "Alles bereit. Sag „Hey \(app.einstellungen.weckwort)“ und was du möchtest." : "Danach steuerst du den Mac mit der Stimme.")
                        .foregroundStyle(t(.textLeise))
                }
                freigaben
                weckwort
                modell
                stimme
                sicherheit
                aussehen
            }
            .font(.ghost(.schrift))
            .padding(.m(.a6))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t(.grund))
        .frame(minWidth: .m(.einrichtungBreite), minHeight: .m(.einrichtungHoehe) / 2)
    }

    private func abschnitt<I: View>(_ titel: String, @ViewBuilder _ inhalt: () -> I) -> some View {
        VStack(alignment: .leading, spacing: .m(.a3)) {
            Text(titel).font(.ghost(.schriftGross, .semibold))
            VStack(alignment: .leading, spacing: .m(.a3), content: inhalt)
                .padding(.m(.a4))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(t(.flaeche))
                .overlay { Rectangle().strokeBorder(t(.linie), lineWidth: .m(.rand)) }
        }
    }

    private func zeile<I: View>(_ titel: String, _ text: String, @ViewBuilder _ rechts: () -> I) -> some View {
        HStack(spacing: .m(.a4)) {
            VStack(alignment: .leading, spacing: .m(.ringStrich)) {
                Text(titel)
                if !text.isEmpty { Text(text).font(.ghost(.schriftKlein)).foregroundStyle(t(.textLeise)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            rechts()
        }
    }

    private func recht(_ titel: String, _ text: String, _ da: Bool, _ tun: @escaping () -> Void) -> some View {
        zeile(titel, text) {
            if da { Label("Erlaubt", systemImage: "checkmark").foregroundStyle(t(.gut)) } else { Knopf(titel: "Erlauben", art: .haupt, tun: tun) }
        }
    }

    private var freigaben: some View {
        abschnitt("Freigaben") {
            recht("Mikrofon", "Ghost wartet auf dein Weckwort. Erkannt wird auf diesem Mac, aufgezeichnet wird nichts.", app.rechte.mikrofon) {
                Task { await app.hoerenStarten() }
            }
            recht("Bedienungshilfen", "Zum Lesen der Fenster, Klicken und Tippen.", app.rechte.bedienung, Rechte.bedienungshilfenErbitten)
            recht("Bildschirmaufnahme", "Für das Bild des Fensters. Wirkt erst nach einem Neustart von Ghost.", app.rechte.bildschirm, Rechte.bildschirmErbitten)
            zeile("Maus und Tastatur benutzen", "Solange das aus ist, sieht Ghost nur zu und zeigt.") { schalter("Maus und Tastatur benutzen", $app.einstellungen.bedienen) }
            if !app.rechte.bildschirm || !app.rechte.bedienung { Knopf(titel: "Ghost neu starten", tun: neuStarten) }
        }
    }

    private func schalter(_ name: String, _ wert: Binding<Bool>) -> some View {
        Toggle(name, isOn: wert).labelsHidden().toggleStyle(.switch).pointerStyle(.link)
    }

    private var weckwort: some View {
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
                ).textFieldStyle(.roundedBorder).frame(maxWidth: .m(.einrichtungBreite) / 4)
            }
            zeile("Einüben", app.einstellungen.gelernt.isEmpty
                ? "Sag es dreimal, dann erkennt Ghost deine Aussprache sicher." : "Gehört: \(app.einstellungen.gelernt.joined(separator: ", "))") {
                if app.uebungen > 0 { Text("Noch \(app.uebungen)-mal").foregroundStyle(t(.akzent)) } else if app.ohr == .bereit {
                    Knopf(titel: app.einstellungen.gelernt.isEmpty ? "Einüben" : "Neu einüben") { app.uebenStarten() }
                }
            }
            Text("Statt zu rufen kannst du die rechte Befehlstaste kurz antippen.").font(.ghost(.schriftKlein)).foregroundStyle(t(.textLeise))
        }
    }

    private var modell: some View {
        abschnitt("Modell") {
            zeile("Anbieter", "Bekommt deinen Auftrag, den Inhalt des aktiven Fensters und ein Bild davon.") {
                Picker("Anbieter", selection: Binding(get: { app.einstellungen.anbieter }, set: { app.anbieterWaehlen($0); pruefung = "" })) {
                    ForEach(Anbieter.allCases, id: \.self) { Text($0.titel).tag($0) }
                }.labelsHidden().fixedSize().pointerStyle(.link)
            }
            if app.einstellungen.anbieter == .eigener {
                TextField("Adresse", text: $app.einstellungen.adresse).textFieldStyle(.roundedBorder)
                HStack(spacing: .m(.a2)) {
                    SecureField(app.schluesselDa ? "Schlüssel ist gesichert" : "Schlüssel (lokal nicht nötig)", text: $schluessel).textFieldStyle(.roundedBorder)
                    Knopf(titel: "Sichern") { app.schluesselSichern(schluessel); schluessel = "" }
                }
            } else if !app.schluesselDa {
                Text("In pi ist dafür kein Schlüssel hinterlegt.").foregroundStyle(t(.warnung))
            }
            TextField("Modell", text: $app.einstellungen.modell).textFieldStyle(.roundedBorder)
            HStack(spacing: .m(.a3)) {
                Knopf(titel: "Zugang prüfen") {
                    pruefung = "Prüfe …"
                    Task { pruefung = await app.modellPruefen() }
                }
                Text(pruefung).foregroundStyle(t(.textLeise))
            }
        }
    }

    private var stimme: some View {
        abschnitt("Antworten") {
            zeile("Vorlesen", "Ghost sagt dir das Ergebnis.") { schalter("Vorlesen", $app.einstellungen.spricht) }
            if app.einstellungen.spricht {
                zeile("Stimme", "Schönere Stimmen lädst du in den Systemeinstellungen unter Bedienungshilfen.") {
                    Picker("Stimme", selection: $app.einstellungen.stimme) {
                        Text("Automatisch").tag(String?.none)
                        ForEach(Sprecher.stimmen(), id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                    }.labelsHidden().fixedSize().pointerStyle(.link)
                }
            }
        }
    }

    private var sicherheit: some View {
        abschnitt("Sicherheit") {
            Text("Vor dem Löschen, Kaufen, Bezahlen und Verschicken fragt Ghost nach. In diesen Programmen sieht und tut er nichts:")
                .foregroundStyle(t(.textLeise)).fixedSize(horizontal: false, vertical: true)
            ForEach(app.einstellungen.sperrliste, id: \.self) { b in
                zeile(b, "") { Knopf(titel: "Entfernen") { app.einstellungen.sperrliste.removeAll { $0 == b } } }
            }
            HStack(spacing: .m(.a2)) {
                TextField("Bündel-ID, z. B. com.example.bank", text: $sperre).textFieldStyle(.roundedBorder)
                Knopf(titel: "Sperren") {
                    let b = sperre.trimmingCharacters(in: .whitespaces)
                    if !b.isEmpty, !app.einstellungen.sperrliste.contains(b) { app.einstellungen.sperrliste.append(b) }
                    sperre = ""
                }
            }
        }
    }

    private var aussehen: some View {
        abschnitt("Allgemein") {
            zeile("Aussehen", "") {
                Picker("Aussehen", selection: $app.einstellungen.thema) {
                    ForEach(Themenwahl.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize().pointerStyle(.link)
            }
            zeile("Beim Anmelden starten", "Dann brauchst du auch zum Starten keine Maus.") { schalter("Beim Anmelden starten", $app.beimAnmelden) }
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
