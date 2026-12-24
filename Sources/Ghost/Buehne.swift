import AppKit
import GhostKern
import GhostSystem
import SwiftUI

/// Was auf dem Bildschirm zu sehen ist, während Ghost arbeitet. Nachbau der
/// Bühne aus dem quiver-browser: Leuchtrahmen, Zeiger mit Schild, Klick-Ring,
/// Markierung.
@MainActor @Observable
final class Buehnenbild {
    var rahmenAn = false
    var zeiger: CGPoint?
    var gedrueckt = false
    var ringe: [Ring] = []
    var markierung: CGRect?
    var hinweis: String?
    var anmerkungen: [Gezeichnet] = []

    struct Gezeichnet: Identifiable {
        let id = UUID()
        let was: Anmerkung
    }

    struct Ring: Identifiable {
        let id = UUID()
        let ort: CGPoint
    }
}

/// Steuert das Bild; alle Koordinaten mit Ursprung oben links am Hauptbildschirm.
@MainActor
final class Buehnenregie: Buehne {
    let bild = Buehnenbild()
    private var hinweisAus: Task<Void, Never>?
    private var laeuft = false
    private var wischer: Task<Void, Never>?
    /// Aus den Einstellungen: kleiner heißt flotter.
    var tempo = 1.0

    func fahren(nach: CGPoint, rahmen: CGRect?) async {
        hinweisAus?.cancel()
        bild.hinweis = nil
        bild.markierung = rahmen
        let maus = NSEvent.mouseLocation
        let hoehe = NSScreen.screens.first?.frame.height ?? 0
        let von = bild.zeiger ?? CGPoint(x: maus.x, y: hoehe - maus.y)
        let dauer = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Bewegung.dauer(von: von, nach: nach) * tempo
        let start = ContinuousClock.now
        while dauer > 0, !Task.isCancelled {
            let t = (ContinuousClock.now - start) / .seconds(dauer)
            if t >= 1 { break }
            bild.zeiger = Bewegung.punkt(von: von, nach: nach, Bewegung.weich(t))
            try? await Task.sleep(for: .milliseconds(8))
        }
        bild.zeiger = nach
    }

    func klicken() async {
        guard let ort = bild.zeiger else { return }
        let ring = Buehnenbild.Ring(ort: ort)
        bild.ringe.append(ring)
        bild.gedrueckt = true
        Task {
            try? await Task.sleep(for: .milliseconds(140))
            bild.gedrueckt = false
            try? await Task.sleep(for: .milliseconds(400))
            bild.ringe.removeAll { $0.id == ring.id }
            bild.markierung = nil
        }
    }

    func hinweis(_ text: String) async {
        bild.hinweis = text
        hinweisAus?.cancel()
        hinweisAus = Task {
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            bild.hinweis = nil
            bild.markierung = nil
            if !laeuft { bild.zeiger = nil }
        }
    }

    func folgen(_ ort: CGPoint) async { bild.zeiger = ort }

    func zeichnen(_ a: Anmerkung) async {
        bild.markierung = nil
        bild.anmerkungen.append(.init(was: a))
        wischer?.cancel()
        // Vergessene Zeichnungen sollen nicht den Bildschirm verstellen.
        wischer = Task {
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled { wischen() }
        }
    }

    func wegwischen() async { wischen() }

    func wischen() {
        wischer?.cancel()
        if !bild.anmerkungen.isEmpty { bild.anmerkungen = [] }
    }

    func auf(rahmen: Bool) {
        laeuft = true
        bild.rahmenAn = rahmen
    }

    func ab() {
        laeuft = false
        bild.rahmenAn = false
        bild.ringe = []
        // Ein Hinweis („hier ist es“) darf den Auftrag überleben.
        if bild.hinweis == nil {
            bild.zeiger = nil
            bild.markierung = nil
        }
    }
}

/// Pfad und Maße unverändert aus `erweiterung/overlay.js` (PFEIL_D, 24er Raster).
struct Pfeil: Shape {
    static let spitze = CGPoint(x: 4.0 / 24, y: 3.0 / 24)

    func path(in r: CGRect) -> Path {
        let s = r.width / 24
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        var w = Path()
        w.move(to: p(4, 3))
        w.addLine(to: p(4, 18.5))
        w.addLine(to: p(7.3, 16.9))
        w.addLine(to: p(9.4, 19.9))
        // SVG: A1.3 1.3 0 0 0 11.75 19 — das runde Ende des Stiels.
        w.addCurve(to: p(11.75, 19), control1: p(10.16, 20.98), control2: p(11.86, 20.33))
        w.addLine(to: p(11.5, 15))
        w.addLine(to: p(15, 13.95))
        w.closeSubpath()
        return w
    }
}

private struct Zeiger: View {
    let gedrueckt: Bool
    let hinweis: String?
    @Environment(\.thema) private var t

    var body: some View {
        let g = CGFloat.m(.zeiger)
        ZStack(alignment: .topLeading) {
            ZStack {
                Pfeil().stroke(t(.zeigerRand), style: StrokeStyle(lineWidth: 1.9 * g / 24, lineJoin: .round))
                Pfeil().fill(t(.zeigerRand))
                Pfeil().fill(t(.zeigerKoerper))
            }
            .frame(width: g, height: g)
            .shadow(color: t(.zeigerKoerper).opacity(0.35), radius: 1.4, x: 0.6, y: 1.2)
            .shadow(color: t(.zeigerKoerper).opacity(0.2), radius: 4, x: 1, y: 2.5)
            .scaleEffect(gedrueckt ? 0.86 : 1, anchor: UnitPoint(x: Pfeil.spitze.x, y: Pfeil.spitze.y))
            .animation(.easeOut(duration: 0.12), value: gedrueckt)

            if let hinweis {
                Text(hinweis)
                    .font(.ghost(.schriftGross, .semibold))
                    .foregroundStyle(t(.aufAkzent))
                    .padding(.horizontal, .m(.a3)).padding(.vertical, .m(.a2))
                    .background(t(.akzent))
                    .fixedSize()
                    .offset(x: .m(.schildX), y: .m(.schildY))
            } else {
                Schild(text: "Ghost").offset(x: .m(.schildX), y: .m(.schildY))
            }
        }
        .offset(x: -Pfeil.spitze.x * g, y: -Pfeil.spitze.y * g)
    }
}

/// Schrift wie der Pfeil: schwarz mit weißem Rand, ohne Fläche.
private struct Schild: View {
    let text: String
    @Environment(\.thema) private var t

    var body: some View {
        let schrift = Text(text).font(.ghost(.schriftKlein, .bold))
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                let w = Double(i) / 12 * 2 * .pi
                schrift.foregroundStyle(t(.zeigerRand)).offset(x: cos(w) * 1.5, y: sin(w) * 1.5)
            }
            schrift.foregroundStyle(t(.zeigerKoerper))
        }
        .fixedSize()
        .shadow(color: t(.zeigerKoerper).opacity(0.3), radius: 1.2, x: 0.5, y: 1)
    }
}

private struct Linien: Shape {
    let linien: [[CGPoint]]
    let ecke: CGPoint

    func path(in _: CGRect) -> Path {
        var w = Path()
        for l in linien { w.addLines(l.map { CGPoint(x: $0.x - ecke.x, y: $0.y - ecke.y) }) }
        return w
    }
}

/// Eine Anmerkung zeichnet sich wie von Hand. Der helle Rand hält sie auf jedem Grund lesbar.
private struct AnmerkungAnsicht: View {
    let a: Anmerkung
    let ecke: CGPoint
    @Environment(\.thema) private var t
    @Environment(\.accessibilityReduceMotion) private var ruhig
    @State private var weit = 0.0

    var body: some View {
        let l = Linien(linien: a.linien, ecke: ecke).trim(from: 0, to: weit)
        let strich = CGFloat.m(.kante) + .m(.ringStrich)
        ZStack(alignment: .topLeading) {
            l.stroke(t(.zeigerRand), style: StrokeStyle(lineWidth: strich + 2 * .m(.ringStrich), lineCap: .round, lineJoin: .round))
            l.stroke(t(.akzent), style: StrokeStyle(lineWidth: strich, lineCap: .round, lineJoin: .round))
            if let text = a.text {
                Text(text)
                    .font(.ghost(.schriftGross, .semibold))
                    .foregroundStyle(t(.aufAkzent))
                    .padding(.horizontal, .m(.a3)).padding(.vertical, .m(.a2))
                    .background(t(.akzent))
                    .frame(maxWidth: .m(.feldBreite), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(weit)
                    .offset(x: a.textort.x - ecke.x, y: a.textort.y - ecke.y)
            }
        }
        .onAppear { withAnimation(ruhig ? nil : .easeOut(duration: 0.5)) { weit = 1 } }
    }
}

private struct RingAnsicht: View {
    @Environment(\.thema) private var t
    @State private var gross = false

    var body: some View {
        Circle().strokeBorder(t(.akzent), lineWidth: .m(.ringStrich))
            .frame(width: .m(.ring), height: .m(.ring))
            .scaleEffect(gross ? 1.9 : 0.35)
            .opacity(gross ? 0 : 0.95)
            .onAppear { withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.52)) { gross = true } }
    }
}

/// Ein Verlauf fließt ringsum, innen atmet ein Schein.
private struct Leuchtrahmen: View {
    @Environment(\.thema) private var t
    @Environment(\.accessibilityReduceMotion) private var ruhig

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: ruhig)) { z in
            let s = z.date.timeIntervalSinceReferenceDate
            let atem = ruhig ? 0 : (1 - cos(s / 2.4 * 2 * .pi)) / 2
            let weit = CGFloat.m(.scheinKlein) + (.m(.scheinGross) - .m(.scheinKlein)) * atem
            ZStack {
                Rectangle().strokeBorder(t(.schein), lineWidth: weit).blur(radius: weit / 1.5)
                Rectangle().strokeBorder(
                    AngularGradient(
                        colors: [t(.akzent), t(.akzentHell), t(.akzentTief), t(.akzent), t(.akzentHell), t(.akzent)], center: .center,
                        angle: .degrees(ruhig ? 0 : s.truncatingRemainder(dividingBy: 3.2) / 3.2 * 360)),
                    lineWidth: .m(.kante))
            }
            .clipped()
        }
    }
}

struct BuehnenAnsicht: View {
    let bild: Buehnenbild
    /// Linke obere Ecke dieses Bildschirms.
    let ecke: CGPoint

    @Environment(\.thema) private var t

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if bild.rahmenAn { Leuchtrahmen().transition(.opacity) }
            if let m = bild.markierung {
                Rectangle().fill(t(.akzentSanft)).overlay { Rectangle().strokeBorder(t(.akzent), lineWidth: .m(.ringStrich)) }
                    .frame(width: m.width, height: m.height)
                    .offset(x: m.minX - ecke.x, y: m.minY - ecke.y)
            }
            ForEach(bild.anmerkungen) { AnmerkungAnsicht(a: $0.was, ecke: ecke) }
            ForEach(bild.ringe) { r in
                RingAnsicht().offset(x: r.ort.x - ecke.x - .m(.ring) / 2, y: r.ort.y - ecke.y - .m(.ring) / 2)
            }
            if let z = bild.zeiger {
                Zeiger(gedrueckt: bild.gedrueckt, hinweis: bild.hinweis).offset(x: z.x - ecke.x, y: z.y - ecke.y)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: bild.rahmenAn)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Fenster, die über allem liegen und nie den Fokus nehmen.
final class Schwebefenster: NSPanel {
    init(_ rahmen: NSRect, klickbar: Bool) {
        super.init(contentRect: rahmen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = !klickbar
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
