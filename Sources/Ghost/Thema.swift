import AppKit
import GhostKern
import SwiftUI

/// Die Themes aus `tokens/`, einmal geladen.
struct Thema {
    let tokens: Tokens
    let istDunkel: Bool

    private static let alle: [String: Thema] = {
        var t: [String: Thema] = [:]
        for name in ["light", "dark", "mono"] {
            let daten = ["primitives", "theme-\(name)", "buehne"].compactMap { try? Data(contentsOf: ordner.appendingPathComponent("\($0).tokens.json")) }
            if let tokens = try? Tokens(daten) { t[name] = Thema(tokens: tokens, istDunkel: name == "dark") }
        }
        return t
    }()

    private static let ordner: URL = {
        let im = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/tokens")
        return FileManager.default.fileExists(atPath: im.path) ? im : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("tokens")
    }()

    static func fuer(_ w: Themenwahl, systemDunkel: Bool) -> Thema? {
        switch w {
        case .system: alle[systemDunkel ? "dark" : "light"]
        case .hell: alle["light"]
        case .dunkel: alle["dark"]
        case .mono: alle["mono"]
        }
    }

    func farbe(_ f: Farbe) -> Color {
        guard let c = tokens.farbe(f.rawValue) else { return .clear }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    static func mass(_ m: Mass) -> CGFloat { CGFloat(alle["dark"]?.tokens.mass(m.rawValue) ?? 0) }
}

extension EnvironmentValues {
    @Entry var thema: Thema?
}

extension Thema? {
    func callAsFunction(_ f: Farbe) -> Color { self?.farbe(f) ?? .clear }
}

extension CGFloat {
    static func m(_ m: Mass) -> CGFloat { Thema.mass(m) }
}

extension Font {
    static func ghost(_ m: Mass, _ w: Font.Weight = .regular) -> Font { .system(size: .m(m), weight: w) }
}

/// Setzt das gewählte Theme und folgt dem System.
struct MitThema<I: View>: View {
    let wahl: Themenwahl
    @ViewBuilder let inhalt: () -> I
    @Environment(\.colorScheme) private var schema

    var body: some View {
        let t = Thema.fuer(wahl, systemDunkel: schema == .dark)
        inhalt()
            .environment(\.thema, t)
            .foregroundStyle(t(.text))
            .tint(t(.akzent))
            .background(Fensterschema(wahl: wahl))
    }
}

/// Schalter und Textfelder zeichnet macOS. Damit sie zum Theme passen, muss
/// das Fenster selbst hell oder dunkel sein.
private struct Fensterschema: NSViewRepresentable {
    let wahl: Themenwahl

    final class Fuehler: NSView {
        var name: NSAppearance.Name? { didSet { setzen() } }
        override func viewDidMoveToWindow() { setzen() }
        private func setzen() { window?.appearance = name.flatMap { NSAppearance(named: $0) } }
    }

    func makeNSView(context _: Context) -> Fuehler { Fuehler() }
    func updateNSView(_ v: Fuehler, context _: Context) {
        switch wahl {
        case .system: v.name = nil
        default: v.name = Thema.fuer(wahl, systemDunkel: false)?.istDunkel == true ? .darkAqua : .aqua
        }
    }
}

struct Knopf: View {
    enum Art { case haupt, neben }
    let titel: String
    var art: Art = .neben
    let tun: () -> Void
    @Environment(\.thema) private var t
    @State private var drauf = false

    var body: some View {
        Button(action: tun) {
            Text(titel)
                .font(.ghost(.schrift, .semibold))
                .padding(.horizontal, .m(.a3)).padding(.vertical, .m(.a1))
                .foregroundStyle(art == .haupt ? t(.aufAkzent) : (drauf ? t(.akzent) : t(.text)))
                .background(art == .haupt ? (drauf ? t(.akzentHell) : t(.akzent)) : .clear)
                .overlay { Rectangle().strokeBorder(art == .haupt || drauf ? t(.akzent) : t(.linieStark), lineWidth: .m(.rand)) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { drauf = $0 }
    }
}
