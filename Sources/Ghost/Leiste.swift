import GhostKern
import SwiftUI

/// Unten in der Mitte: was Ghost hört, tut und fragt.
struct Leiste: View {
    let app: GhostApp
    @Environment(\.thema) private var t

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let i = app.leiste {
                inhalt(i)
                    .background(t(.flaeche))
                    .overlay { Rectangle().strokeBorder(t(.linieStark), lineWidth: .m(.rand)) }
                    .shadow(color: t(.zeigerKoerper).opacity(0.28), radius: .m(.leisteSchatten), y: .m(.a1))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.m(.leisteAbstand))
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: app.leiste)
    }

    private func inhalt(_ i: LeistenInhalt) -> some View {
        VStack(alignment: .leading, spacing: .m(.a2)) {
            HStack(spacing: .m(.a3)) {
                if i.hoert { Pegel(wert: app.pegel) } else { Puls() }
                Text("Ghost").font(.ghost(.schrift, .bold)).foregroundStyle(t(.akzent))
                Text(i.zeile).font(.ghost(.schrift)).lineLimit(i.gross ? 5 : 2).frame(maxWidth: .infinity, alignment: .leading)
                if i.anhalten { Knopf(titel: "Stopp") { app.ereignis(.stopp) } }
            }
            if i.jaNein {
                HStack(spacing: .m(.a2)) {
                    Text("Sag „ja“ oder „nein“.").font(.ghost(.schriftKlein)).foregroundStyle(t(.textLeise))
                    Spacer()
                    Knopf(titel: "Nein") { app.ereignis(.antwort(false)) }
                    Knopf(titel: "Ja", art: .haupt) { app.ereignis(.antwort(true)) }
                }
            } else if let h = i.hilfe {
                Text(h).font(.ghost(.schriftKlein)).foregroundStyle(t(.textLeise)).lineLimit(2)
            }
        }
        .padding(.horizontal, .m(.a3)).padding(.vertical, .m(.a2))
    }
}

struct LeistenInhalt: Equatable {
    var zeile: String
    var hilfe: String?
    var hoert = false
    var anhalten = false
    var jaNein = false
    var gross = false
}

private struct Puls: View {
    @Environment(\.thema) private var t
    @State private var an = false
    var body: some View {
        Rectangle().fill(t(.akzent)).frame(width: .m(.punkt), height: .m(.punkt)).opacity(an ? 0.35 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever()) { an = true } }
            .accessibilityHidden(true)
    }
}

private struct Pegel: View {
    let wert: Float
    @Environment(\.thema) private var t
    var body: some View {
        HStack(spacing: .m(.ringStrich)) {
            ForEach([0.6, 1.0, 0.75], id: \.self) { f in
                Rectangle().fill(t(.akzent))
                    .frame(width: .m(.kante), height: max(.m(.kante), .m(.a5) * CGFloat(min(1, wert * 12)) * f))
            }
        }
        .frame(height: .m(.a5))
        .animation(.easeOut(duration: 0.1), value: wert)
        .accessibilityHidden(true)
    }
}
