import Foundation
import Synchronization
import GhostKern

/// Spricht mit dem mitgelieferten `cua-driver`: ein privater Dienst als
/// Kindprozess (erbt so die Freigaben von Ghost) und davor ein MCP-Vermittler
/// über stdin/stdout.
public actor CuaTreiber {
    public struct Ergebnis: Sendable {
        public let text: String
        public let daten: JSONWert
        public let bild: Data?
        public let fehler: Bool
    }

    /// Zum Entwickeln: zeigt die Dauer jedes Aufrufs.
    private static let protokoll = ProcessInfo.processInfo.environment["GHOST_PROTOKOLL"] != nil

    private let programm: URL
    private var dienst: Process?
    private var vermittler: Process?
    private var eingabe: FileHandle?
    private var leben: Pipe?
    private var wartend: [Int: CheckedContinuation<JSONWert, any Error>] = [:]
    private var naechste = 0
    private var puffer = Data()
    private var generation = 0
    private var startet: Task<Void, any Error>?

    public init(programm: URL) { self.programm = programm }

    /// Im Bündel unter Helpers, beim Entwickeln unter Vendor.
    public static func finden() -> URL? {
        let im = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/cua-driver")
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Vendor/cua-driver/cua-driver")
        if FileManager.default.isExecutableFile(atPath: im.path) { return im }
        #if DEBUG
            if FileManager.default.isExecutableFile(atPath: dev.path) { return dev }
        #endif
        _ = dev
        return nil
    }

    public func starten() async throws {
        if vermittler?.isRunning == true, dienst?.isRunning == true { return }
        if let startet { return try await startet.value }
        let t = Task { try await self.hochfahren() }
        startet = t
        defer { startet = nil }
        try await t.value
    }

    private func hochfahren() async throws {
        beenden()
        generation += 1
        let g = generation
        let steckdose = NSTemporaryDirectory() + "ghost-\(getpid())-\(g).sock"
        try? FileManager.default.removeItem(atPath: steckdose)

        var umgebung = ProcessInfo.processInfo.environment.filter { ["HOME", "PATH", "TMPDIR", "USER", "LANG", "LOGNAME"].contains($0.key) }
        umgebung["CUA_DRIVER_EMBEDDED"] = "1"
        umgebung["CUA_DRIVER_HOST_BUNDLE_ID"] = "de.weppelmann.ghost"
        umgebung["CUA_DRIVER_RS_TELEMETRY_ENABLED"] = "0"
        umgebung["CUA_TELEMETRY_ENABLED"] = "false"
        umgebung["CUA_DRIVER_RS_UPDATE_CHECK"] = "0"

        let d = Process()
        d.executableURL = programm
        // Den Zeiger zeichnet Ghost selbst. Über stdin merkt der Dienst, wenn Ghost endet.
        d.arguments = ["serve", "--embedded", "--no-overlay", "--no-permissions-gate", "--parent-liveness-stdio", "--socket", steckdose]
        d.environment = umgebung
        let leben = Pipe()
        d.standardInput = leben
        d.standardOutput = FileHandle.nullDevice
        d.standardError = FileHandle.nullDevice
        try d.run()
        self.leben = leben
        dienst = d
        kinder.withLock { $0 = [d] }

        let frist = Date() + 10
        while !FileManager.default.fileExists(atPath: steckdose) {
            guard d.isRunning, Date() < frist else { throw Modellfehler("Die Steuerung startet nicht.") }
            try await Task.sleep(for: .milliseconds(50))
        }

        let v = Process()
        v.executableURL = programm
        v.arguments = ["mcp", "--embedded", "--socket", steckdose]
        v.environment = umgebung
        let hin = Pipe(), zurueck = Pipe()
        v.standardInput = hin
        v.standardOutput = zurueck
        v.standardError = FileHandle.nullDevice
        zurueck.fileHandleForReading.readabilityHandler = { [weak self] griff in
            let stueck = griff.availableData
            if stueck.isEmpty { griff.readabilityHandler = nil }
            // Reihenfolge wahren: ein Strom, ein Verbraucher.
            self?.eingang.yield((g, stueck))
        }
        try v.run()
        vermittler = v
        kinder.withLock { $0.append(v) }
        eingabe = hin.fileHandleForWriting
        if leser == nil {
            leser = Task { [weak self, strom] in
                for await (g, stueck) in strom { await self?.gelesen(g, stueck) }
            }
        }
        _ = try await anfrage(
            "initialize",
            ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "ghost", "version": "1"]], frist: 10)
        try senden(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    private nonisolated let (strom, eingang) = AsyncStream<(Int, Data)>.makeStream()
    private var leser: Task<Void, Never>?

    /// Beim Programmende bleibt keine Zeit für den Akteur: Kinder sofort beenden.
    public nonisolated func sofortBeenden() {
        kinder.withLock { alle in
            alle.filter(\.isRunning).forEach { $0.terminate() }
            alle = []
        }
    }

    private nonisolated let kinder = Mutex<[Process]>([])

    public func beenden() {
        eingabe?.closeFile()
        eingabe = nil
        leben?.fileHandleForWriting.closeFile()
        leben = nil
        if vermittler?.isRunning == true { vermittler?.terminate() }
        if dienst?.isRunning == true { dienst?.terminate() }
        vermittler = nil
        dienst = nil
        puffer = Data()
        abbrechen()
    }

    private func abbrechen() {
        let alle = wartend
        wartend = [:]
        alle.values.forEach { $0.resume(throwing: Modellfehler("Die Steuerung ist ausgefallen.")) }
    }

    private func gelesen(_ g: Int, _ stueck: Data) {
        guard g == generation else { return }
        if stueck.isEmpty { return abbrechen() }
        puffer.append(stueck)
        while let ende = puffer.firstIndex(of: 10) {
            let zeile = puffer[puffer.startIndex..<ende]
            puffer = Data(puffer[puffer.index(after: ende)...])
            guard let w = try? JSONWert.lesen(Data(zeile)), let id = w["id"]?.alsGanz, let c = wartend.removeValue(forKey: id) else { continue }
            if let f = w["error"] {
                c.resume(throwing: Werkzeugfehler(f["message"]?.alsText ?? "Unbekannter Fehler der Steuerung."))
            } else {
                c.resume(returning: w["result"] ?? .nichts)
            }
        }
    }

    private func senden(_ w: JSONWert) throws {
        guard let eingabe else { throw Modellfehler("Die Steuerung läuft nicht.") }
        do {
            try eingabe.write(contentsOf: try w.daten() + Data([10]))
        } catch {
            throw Modellfehler("Die Steuerung ist ausgefallen.")
        }
    }

    private func anfrage(_ methode: String, _ felder: JSONWert, frist: Double) async throws -> JSONWert {
        naechste += 1
        let id = naechste
        let wecker = Task {
            try await Task.sleep(for: .seconds(frist))
            self.zuSpaet(id)
        }
        defer { wecker.cancel() }
        return try await withCheckedThrowingContinuation { c in
            wartend[id] = c
            do {
                try senden(["jsonrpc": "2.0", "id": .ganz(id), "method": .text(methode), "params": felder])
            } catch {
                wartend.removeValue(forKey: id)?.resume(throwing: error)
            }
        }
    }

    private func zuSpaet(_ id: Int) {
        wartend.removeValue(forKey: id)?.resume(throwing: Werkzeugfehler("Das Programm antwortet nicht. Ob der letzte Schritt gewirkt hat, ist offen: erst nachsehen, nicht blind wiederholen."))
    }

    public func rufen(_ werkzeug: String, _ argumente: [String: JSONWert]) async throws -> Ergebnis {
        try await starten()
        var a = argumente
        a["session"] = nil
        let anfang = Date()
        let w = try await anfrage("tools/call", ["name": .text(werkzeug), "arguments": .objekt(a)], frist: 25)
        if Self.protokoll { FileHandle.standardError.write(Data("    \(werkzeug) \(Int(Date().timeIntervalSince(anfang) * 1000)) ms\n".utf8)) }
        let inhalt = w["content"]?.alsListe ?? []
        let daten = w["structuredContent"] ?? .nichts
        let bild = inhalt.first { $0["type"]?.alsText == "image" }?["data"]?.alsText ?? daten["screenshot_png_b64"]?.alsText
        return Ergebnis(
            text: inhalt.compactMap { $0["text"]?.alsText }.joined(separator: "\n"), daten: daten,
            bild: bild.flatMap { Data(base64Encoded: $0) }, fehler: w["isError"]?.alsWahr ?? false)
    }
}
