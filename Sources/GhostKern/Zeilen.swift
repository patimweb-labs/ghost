import Foundation

extension Leitung {
    /// Die Antwort Zeile für Zeile, sobald sie eintrifft.
    static func zeilen(_ anfrage: URLRequest, _ sitzung: URLSession) async throws -> (AsyncThrowingStream<String, any Error>, URLResponse) {
        let (bytes, antwort) = try await sitzung.bytes(for: anfrage)
        let strom = AsyncThrowingStream<String, any Error> { zufuhr in
            let lesen = Task {
                do {
                    for try await z in bytes.lines { zufuhr.yield(z) }
                    zufuhr.finish()
                } catch { zufuhr.finish(throwing: error) }
            }
            zufuhr.onTermination = { _ in lesen.cancel() }
        }
        return (strom, antwort)
    }
}
