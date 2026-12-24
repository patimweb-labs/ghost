import AppKit
import GhostKern
import GhostSystem
import SwiftUI

@MainActor
final class Delegat: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let app = GhostApp()
    private var status: NSStatusItem?
    private var buehnen: [Schwebefenster] = []
    private var einrichtung: NSWindow?
    private var schreiben: NSPanel?
    private var waechter: [Any] = []
    private var tasteAllein: Date?
    private var letztesEsc = Date.distantPast

    func applicationDidFinishLaunching(_: Notification) {
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menue = NSMenu()
        menue.delegate = self
        s.menu = menue
        status = s
        symbolZeichnen()
        buehneBauen()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.buehneBauen() }
        }
        tastenBeobachten()
        #if DEBUG
            if CommandLine.arguments.contains("--mikrofon") { app.beobachter = { print($0); fflush(stdout) } }
            if let i = CommandLine.arguments.firstIndex(of: "--einrichtung") {
                einrichtungZeigen()
                if i + 1 < CommandLine.arguments.count, let b = GhostApp.Bereich(rawValue: CommandLine.arguments[i + 1]) { app.bereich = b }
                return
            }
            if let i = CommandLine.arguments.firstIndex(of: "--stimme") {
                setlinebuf(stdout)
                app.beobachter = { print($0) }
                Task {
                    await app.hoerenAusDateien(Array(CommandLine.arguments[(i + 1)...]))
                    NSApp.terminate(nil)
                }
                return
            }
        #endif
        if app.rechte.mikrofon { Task { await app.hoerenStarten() } }
        if !app.eingerichtet { einrichtungZeigen() }
        if let i = CommandLine.arguments.firstIndex(of: "--auftrag"), i + 1 < CommandLine.arguments.count {
            app.beobachter = { print($0); fflush(stdout) }
            #if DEBUG
                // Für Versuche: genau eine Rückfrage bejahen, und nur die mit diesem Wortlaut.
                if let j = CommandLine.arguments.firstIndex(of: "--ja-bei"), j + 1 < CommandLine.arguments.count {
                    let erwartet = CommandLine.arguments[j + 1]
                    var offen = true
                    app.beobachter = { [weak self] t in
                        print(t)
                        fflush(stdout)
                        guard offen, t.contains(erwartet), t.hasSuffix("Soll ich das wirklich tun?") else { return }
                        offen = false
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            print("(Ja)")
                            self?.app.ereignis(.antwort(true))
                        }
                    }
                }
            #endif
            app.ereignis(.wecken)
            app.ereignis(.ansModell(CommandLine.arguments[i + 1]))
        }
    }

    /// Der Treiber hängt an einer Leitung zu Ghost und endet mit ihm.
    func applicationWillTerminate(_: Notification) { app.beenden() }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        einrichtungZeigen()
        return false
    }

    // MARK: Bühne

    private func buehneBauen() {
        buehnen.forEach { $0.close() }
        buehnen = []
        guard let haupt = NSScreen.screens.first else { return }
        for s in NSScreen.screens {
            let f = Schwebefenster(s.frame, klickbar: false)
            let ecke = CGPoint(x: s.frame.minX, y: haupt.frame.height - s.frame.maxY)
            f.contentView = NSHostingView(rootView: Rahmen(app: app) { BuehnenAnsicht(bild: self.app.regie.bild, ecke: ecke) })
            f.setFrame(s.frame, display: true)
            f.orderFrontRegardless()
            buehnen.append(f)
        }
        let v = haupt.visibleFrame
        let b = CGFloat.m(.leisteBreite) + 2 * .m(.leisteAbstand)
        let l = Schwebefenster(NSRect(x: v.midX - b / 2, y: v.minY, width: b, height: .m(.leisteHoehe)), klickbar: true)
        l.contentView = NSHostingView(rootView: Rahmen(app: app) { Leiste(app: self.app) })
        l.orderFrontRegardless()
        buehnen.append(l)
    }

    private struct Rahmen<I: View>: View {
        let app: GhostApp
        @ViewBuilder let inhalt: () -> I
        var body: some View { MitThema(wahl: app.einstellungen.thema, inhalt: inhalt) }
    }

    // MARK: Menü

    private func symbolZeichnen() {
        withObservationTracking {
            let b = NSImage(systemSymbolName: app.symbol, accessibilityDescription: "Ghost")
            b?.isTemplate = true
            status?.button?.image = b
            status?.button?.toolTip = "Ghost: \(app.menuezeile)"
        } onChange: { [weak self] in
            Task { @MainActor in self?.symbolZeichnen() }
        }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let kopf = NSMenuItem(title: app.menuezeile, action: nil, keyEquivalent: "")
        kopf.isEnabled = false
        m.addItem(kopf)
        if let z = app.messung, z.ausgang != .laeuft {
            let letzter = NSMenuItem(title: "Letzter Auftrag: \(z.zeile)", action: nil, keyEquivalent: "")
            letzter.isEnabled = false
            m.addItem(letzter)
        }
        m.addItem(.separator())
        func eintrag(_ titel: String, _ a: Selector, an: Bool = false) {
            let i = NSMenuItem(title: titel, action: a, keyEquivalent: "")
            i.target = self
            i.state = an ? .on : .off
            m.addItem(i)
        }
        if app.ablauf.laeuft { eintrag("Stopp", #selector(stopp)) }
        eintrag("Auftrag schreiben …", #selector(schreibenZeigen))
        eintrag("Mikrofon", #selector(mikrofon), an: app.ohr != .aus)
        eintrag("Maus und Tastatur benutzen", #selector(bedienen), an: app.einstellungen.bedienen)
        m.addItem(.separator())
        eintrag("Einstellungen …", #selector(einrichtungZeigen))
        m.items.last?.keyEquivalent = ","
        eintrag("Ghost beenden", #selector(ende))
    }

    @objc private func stopp() { app.ereignis(.stopp) }
    @objc private func ende() { NSApp.terminate(nil) }
    @objc private func bedienen() { app.einstellungen.bedienen.toggle() }
    @objc private func mikrofon() {
        if app.ohr == .aus { Task { await app.hoerenStarten() } } else { app.hoerenBeenden() }
    }

    @objc func einrichtungZeigen() {
        if !app.eingerichtet { app.bereich = .freigaben }
        if einrichtung == nil {
            let f = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: CGFloat.m(.einrichtungBreite), height: CGFloat.m(.einrichtungHoehe)),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            f.title = "Ghost – Einstellungen"
            f.isReleasedWhenClosed = false
            f.delegate = self
            f.contentView = NSHostingView(rootView: Rahmen(app: app) { Einrichtung(app: self.app) })
            f.center()
            einrichtung = f
        }
        NSApp.setActivationPolicy(.regular)
        einrichtung?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ n: Notification) {
        if n.object as? NSWindow === einrichtung { NSApp.setActivationPolicy(.accessory) }
    }

    private final class Tippfenster: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_: Any?) { close() }
        override func resignKey() { super.resignKey(); close() }
    }

    @objc private func schreibenZeigen() {
        // Nimmt Tastatureingaben an, ohne das Programm vorn zu verdrängen.
        let f = Tippfenster(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        f.isReleasedWhenClosed = false
        f.level = .floating
        f.hasShadow = true
        let senden: (String) -> Void = { [weak self] t in
            self?.schreiben?.close()
            if !t.isEmpty { self?.app.ereignis(.geschrieben(t)) }
        }
        let v = NSHostingView(rootView: Rahmen(app: app) { Schreibfeld(senden: senden) })
        f.contentView = v
        f.setContentSize(v.fittingSize)
        f.center()
        schreiben = f
        f.makeKeyAndOrderFront(nil)
    }

    // MARK: Tasten

    /// Sprechtaste kurz antippen: zuhören. Zweimal Esc: anhalten.
    private func tastenBeobachten() {
        let w = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.taste(e) }
        }
        if let w { waechter.append(w) }
        // Greift der Nutzer selbst zu, macht Ghost Platz.
        let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel]) { [weak self] e in
            guard Self.echt(e) else { return }
            if e.type == .mouseMoved, abs(e.deltaX) + abs(e.deltaY) < 3 { return }
            MainActor.assumeIsolated { self?.app.zugegriffen(e.type == .mouseMoved ? .bewegung : .klick) }
        }
        if let m { waechter.append(m) }
    }

    /// Von Hand, nicht von einem Programm erzeugt. Sonst hielte Ghost sich selbst an.
    private nonisolated static func echt(_ e: NSEvent) -> Bool {
        e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0
    }

    private func taste(_ e: NSEvent) {
        if e.type == .keyDown {
            tasteAllein = nil
            guard Self.echt(e) else { return }
            app.zugegriffen(.taste)
            guard e.keyCode == 53, !e.isARepeat else { return }
            if Date().timeIntervalSince(letztesEsc) < 0.4 {
                app.regie.wischen()
                app.ereignis(.stopp)
            }
            letztesEsc = Date()
            return
        }
        let (code, schalter): (UInt16, NSEvent.ModifierFlags)
        switch app.einstellungen.sprechtaste {
        case .rechteBefehl: (code, schalter) = (54, .command)
        case .rechteWahl: (code, schalter) = (61, .option)
        case .keine: return
        }
        guard e.keyCode == code else {
            tasteAllein = nil
            return
        }
        if e.modifierFlags.contains(schalter) {
            tasteAllein = Date()
        } else if let seit = tasteAllein, Date().timeIntervalSince(seit) < 0.5 {
            tasteAllein = nil
            app.ereignis(.sprechtaste)
        }
    }
}
