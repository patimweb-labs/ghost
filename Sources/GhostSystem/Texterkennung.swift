import CoreGraphics
import Foundation
import Vision

/// Liest Text aus dem Fensterbild, auf dem Mac und ohne Netz. Für Programme,
/// die macOS nichts über sich verraten: Fernfenster, Spiele, Zeichenflächen.
enum Texterkennung {
    /// `lage`: wo das abgebildete Fenster auf dem Bildschirm liegt.
    static func lesen(_ bild: Data, lage: CGRect) async -> [(text: String, rahmen: CGRect)] {
        await Task.detached(priority: .userInitiated) {
            let anfrage = VNRecognizeTextRequest()
            anfrage.recognitionLevel = .accurate
            anfrage.recognitionLanguages = ["de-DE", "en-US"]
            // Die Korrektur macht aus Materialnummern Wörter.
            anfrage.usesLanguageCorrection = false
            try? VNImageRequestHandler(data: bild, options: [:]).perform([anfrage])
            return (anfrage.results ?? []).compactMap { fund -> (text: String, rahmen: CGRect)? in
                guard let bester = fund.topCandidates(1).first, bester.confidence >= 0.3 else { return nil }
                // Vision rechnet von 0 bis 1 und von unten nach oben.
                let r = fund.boundingBox
                return (
                    bester.string,
                    CGRect(
                        x: lage.minX + r.minX * lage.width, y: lage.minY + (1 - r.maxY) * lage.height, width: r.width * lage.width, height: r.height * lage.height)
                )
            }
        }.value
    }
}
