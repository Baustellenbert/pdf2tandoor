import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Sprachmodell, das in LM Studio heruntergeladen ist.
struct SprachModell: Equatable, Identifiable {
    static let kontext = 16384          // wie KONTEXT in modell.py

    var schluessel: String              // so heißt es für LM Studio, z. B. "google/gemma-4-e4b"
    var name: String
    var siehtBilder: Bool
    var geladen: Bool
    var maxKontext: Int?

    var id: String { schluessel }
    /// Kleinere Modelle fassen keine ganze Rezeptseite samt Antwort.
    var geeignet: Bool { (maxKontext ?? Self.kontext) >= Self.kontext }
    var zusatz: String {
        !geeignet ? "Kontextfenster zu klein" : siehtBilder ? (geladen ? "geladen" : "") : (geladen ? "geladen, ohne Bildverständnis" : "ohne Bildverständnis")
    }
}

/// Fragt den Server von LM Studio, welche Modelle es gibt. Laden und Befragen erledigt die Engine (modell.py).
enum LMStudio {
    static let standard = "http://localhost:1234"

    struct ZuAlt: Error {}

    /// Macht aus einer Eingabe die Adresse des Servers, auch wenn sie mit /v1 aus LM Studio kopiert ist.
    static func adresse(aus eingabe: String) -> URL? {
        var text = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = standard }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        for ende in ["/api/v1", "/v1"] where text.hasSuffix(ende) { text.removeLast(ende.count) }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme ?? ""), url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Liest die Antwort von /api/v1/models. Ältere Versionen kennen sie nicht und melden einen Fehler.
    static func lesen(_ daten: Data) throws -> [SprachModell] {
        struct Antwort: Decodable {
            struct Faehigkeit: Decodable { var vision: Bool? }
            struct Instanz: Decodable { var id: String }
            struct Modell: Decodable {
                var type: String?
                var key: String?
                var display_name: String?
                var max_context_length: Int?
                var capabilities: Faehigkeit?
                var loaded_instances: [Instanz]?
            }
            var models: [Modell]?
        }
        guard let modelle = try JSONDecoder().decode(Antwort.self, from: daten).models else { throw ZuAlt() }
        return modelle.compactMap { m in
            guard m.type == "llm", let key = m.key else { return nil }
            return SprachModell(schluessel: key, name: m.display_name ?? key, siehtBilder: m.capabilities?.vision ?? false,
                                geladen: m.loaded_instances?.isEmpty == false, maxKontext: m.max_context_length)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func modelle(_ adresse: URL) async throws -> [SprachModell] {
        var anfrage = URLRequest(url: URL(string: adresse.absoluteString + "/api/v1/models")!)
        anfrage.timeoutInterval = 5
        let (daten, _) = try await URLSession.shared.data(for: anfrage)
        return try lesen(daten)
    }

    /// Nimmt Modelle aus dem Speicher. Antwortet LM Studio nicht, geht es nach der Frist trotzdem weiter.
    static func entladen(_ instanzen: Set<String>, _ adresse: URL, frist: TimeInterval = 10) async {
        await withTaskGroup(of: Void.self) { gruppe in
            for instanz in instanzen {
                var anfrage = URLRequest(url: URL(string: adresse.absoluteString + "/api/v1/models/unload")!)
                anfrage.httpMethod = "POST"
                anfrage.timeoutInterval = frist
                anfrage.setValue("application/json", forHTTPHeaderField: "Content-Type")
                anfrage.httpBody = try? JSONSerialization.data(withJSONObject: ["instance_id": instanz])
                gruppe.addTask { [anfrage] in _ = try? await URLSession.shared.data(for: anfrage) }
            }
        }
    }
}
