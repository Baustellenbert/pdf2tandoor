import Foundation

/// Hebt die Originale gesendeter Rezepte auf, damit sich später nachsehen und berichtigen lässt.
/// Je Tandoor ein Ordner, darin je Rezept einer mit den Dateien und "beschreibung.json".
struct Archiv {
    struct Beschreibung: Codable, Equatable {
        var rezept: Int             // Nummer in Tandoor
        var name: String
        var tandoor: URL
        var gesendet: Date
        var link: URL?
        var titel: String
        var dateien: [String]       // liegen im selben Ordner
        var seiten: String?
        var modell: String?
    }

    let wurzel: URL

    private func ordner(_ rezept: Int, _ tandoor: URL) -> URL {
        let name = String(tandoor.absoluteString.map { $0.isLetter || $0.isNumber || $0 == "." ? $0 : "-" })
        return wurzel.appendingPathComponent(name).appendingPathComponent(String(rezept))
    }

    /// Legt die Originale der neu angelegten Rezepte ab. Was schon da ist, bleibt.
    func aufheben(_ auftrag: Auftrag, nur ergebnisse: Set<UUID>? = nil, tandoor: URL) {
        for ergebnis in auftrag.fassungen.flatMap(\.ergebnisse) where ergebnisse?.contains(ergebnis.id) != false {
            // Ohne Nummer (unbekanntes Importprotokoll) ließe sich das Rezept später nicht zuordnen
            guard let versand = ergebnis.versand, versand.neu, versand.id > 0 else { continue }
            let ziel = ordner(versand.id, tandoor)
            let beschreibung = ziel.appendingPathComponent("beschreibung.json")
            guard !FileManager.default.fileExists(atPath: beschreibung.path) else { continue }
            do {
                try FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: true)
                var dateien: [String] = []
                for kopie in auftrag.kopien where FileManager.default.fileExists(atPath: kopie.path) {
                    let datei = ziel.appendingPathComponent(kopie.lastPathComponent)
                    try? FileManager.default.removeItem(at: datei)
                    // Ein zweiter Verweis auf dieselbe Datei braucht keinen Platz, auch wenn aus einer PDF viele Rezepte kommen
                    do { try FileManager.default.linkItem(at: kopie, to: datei) } catch { try FileManager.default.copyItem(at: kopie, to: datei) }
                    dateien.append(datei.lastPathComponent)
                }
                let angaben = Beschreibung(rezept: versand.id, name: versand.name, tandoor: tandoor, gesendet: .now, link: auftrag.link, titel: auftrag.titel,
                                           dateien: dateien, seiten: auftrag.seiten, modell: ergebnis.modell)
                let schreiber = JSONEncoder()
                schreiber.dateEncodingStrategy = .iso8601
                schreiber.outputFormatting = [.prettyPrinted, .sortedKeys]
                try schreiber.encode(angaben).write(to: beschreibung, options: .atomic)
            } catch {
                Werkzeug.protokoll.schreiben("Original zu Rezept \(versand.id) nicht aufgehoben: \(error.localizedDescription)\n")
            }
        }
    }

    /// Was zu einem Rezept in Tandoor aufgehoben ist: die Beschreibung und die Dateien oder der Link.
    func finden(_ rezept: Int, tandoor: URL) -> (beschreibung: Beschreibung, originale: [URL])? {
        let ordner = ordner(rezept, tandoor), leser = JSONDecoder()
        leser.dateDecodingStrategy = .iso8601
        guard let daten = try? Data(contentsOf: ordner.appendingPathComponent("beschreibung.json")),
              let beschreibung = try? leser.decode(Beschreibung.self, from: daten) else { return nil }
        return (beschreibung, beschreibung.link.map { [$0] } ?? beschreibung.dateien.map { ordner.appendingPathComponent($0) })
    }

    /// Belegter Platz in Bytes. Dateien, die sich mehrere Rezepte teilen, zählen einmal.
    var groesse: Int {
        var gezaehlt: Set<Int> = [], summe = 0
        for datei in (try? FileManager.default.subpathsOfDirectory(atPath: wurzel.path)) ?? [] {
            guard let angaben = try? FileManager.default.attributesOfItem(atPath: wurzel.appendingPathComponent(datei).path),
                  angaben[.type] as? FileAttributeType == .typeRegular, let nummer = (angaben[.systemFileNumber] as? NSNumber)?.intValue,
                  gezaehlt.insert(nummer).inserted else { continue }
            summe += (angaben[.size] as? NSNumber)?.intValue ?? 0
        }
        return summe
    }

    func leeren() throws {
        if FileManager.default.fileExists(atPath: wurzel.path) { try FileManager.default.removeItem(at: wurzel) }
    }
}
