import Foundation

/// Eine Datei, mehrere Bilder, die zusammen ein Dokument ergeben, oder ein Link.
struct Auftrag: Identifiable {
    enum Stand: Codable, Equatable {
        case wartet, laeuft, fertig, fehler(String)
    }
    var id = UUID()
    let dateien: [URL]
    let kopien: [URL]
    var seiten: String?         // nur diese Seiten der PDF, sonst alle
    var stand = Stand.wartet
    var ergebnisse: [Ergebnis] = []
    var kochbuch: Kochbuch?
    var link: URL?              // Video oder Rezeptseite, dann gibt es keine Dateien
    var fortschritt: String?    // was die Engine gerade tut
    var modell: String?         // nur beim Neulesen: das Modell dafür
    var vorher: [Ergebnis] = [] // die Fassung des anderen Modells

    /// Holt die andere Fassung nach vorn. Die jetzige bleibt aufgehoben.
    mutating func tauschen() {
        guard stand == .fertig, !vorher.isEmpty else { return }
        swap(&ergebnisse, &vorher)
    }

    /// Übernimmt das Ergebnis der Engine. Scheitert ein Neulesen, bleibt die bisherige Fassung. Gibt dann den Grund zurück.
    mutating func gelesen(_ neu: [Ergebnis], _ neuerStand: Stand) -> String? {
        fortschritt = nil
        modell = nil
        if case .fehler(let grund) = neuerStand, !ergebnisse.isEmpty {
            stand = .fertig
            return grund
        }
        if !ergebnisse.isEmpty { vorher = ergebnisse }
        ergebnisse = neu
        stand = neuerStand
        return nil
    }

    /// Was die Engine lesen soll.
    var quellen: [String] { link.map { [$0.absoluteString] } ?? kopien.map(\.path) }
    var originale: [URL] { link.map { [$0] } ?? kopien }
    var titel: String { link.map { "Link zu \($0.host() ?? $0.absoluteString)" } ?? dateiTitel }
    private var dateiTitel: String { dateien.map(\.lastPathComponent).joined(separator: " + ") + (seiten.map { " (Seiten \($0))" } ?? "") }
    var istOffen: Bool { stand == .wartet || stand == .laeuft }
    var gesendet: Bool { ergebnisse.contains { $0.versand != nil } }
    /// Alles ist in Tandoor, auch im Kochbuch. Von Tandoor Übersprungenes zählt nicht dazu.
    var erledigt: Bool {
        stand == .fertig && !ergebnisse.isEmpty && ergebnisse.allSatisfy { $0.versand?.neu == true && !$0.mussEinsortiertWerden(in: kochbuch) }
    }
}

/// Bewahrt die Liste auf, damit gelesene und geänderte Rezepte einen Neustart oder Absturz überstehen.
/// Je Auftrag ein Ordner mit den Kopien der Originale und "auftrag.json".
final class ListenSpeicher {
    private struct Eintrag: Codable, Equatable {
        var reihe: Int
        var dateien: [URL]
        var kopien: [String]
        var seiten: String?
        var stand: Auftrag.Stand
        var ergebnisse: [Ergebnis]
        var versand: [Versand?]
        var kochbuch: Kochbuch?
        var link: URL?
        var modell: String?
        var vorher: [Ergebnis]?
        var vorherVersand: [Versand?]?
    }

    private let wurzel: URL
    private var gesichert: [UUID: Eintrag] = [:]

    init(_ wurzel: URL) { self.wurzel = wurzel }

    func ordner(_ id: UUID) -> URL { wurzel.appendingPathComponent(id.uuidString) }
    private func datei(_ id: UUID) -> URL { ordner(id).appendingPathComponent("auftrag.json") }

    /// Schreibt, was sich geändert hat, und löscht die Ordner entfernter Aufträge.
    func sichern(_ auftraege: [Auftrag]) throws {
        for (reihe, auftrag) in auftraege.enumerated() {
            let eintrag = Eintrag(reihe: reihe, dateien: auftrag.dateien, kopien: auftrag.kopien.map(\.lastPathComponent), seiten: auftrag.seiten,
                                  stand: auftrag.stand == .laeuft ? .wartet : auftrag.stand, ergebnisse: auftrag.ergebnisse,
                                  versand: auftrag.ergebnisse.map(\.versand), kochbuch: auftrag.kochbuch, link: auftrag.link,
                                  modell: auftrag.modell, vorher: auftrag.vorher, vorherVersand: auftrag.vorher.map(\.versand))
            guard gesichert[auftrag.id] != eintrag else { continue }
            try FileManager.default.createDirectory(at: ordner(auftrag.id), withIntermediateDirectories: true)
            try JSONEncoder().encode(eintrag).write(to: datei(auftrag.id), options: .atomic)
            gesichert[auftrag.id] = eintrag
        }
        for id in Set(gesichert.keys).subtracting(auftraege.map(\.id)) {
            try? FileManager.default.removeItem(at: ordner(id))
            gesichert[id] = nil
        }
    }

    /// Die Liste vom letzten Mal, ohne das, was schon vollständig in Tandoor ist. Unlesbare Ordner bleiben unberührt.
    func laden() -> [Auftrag] {
        let namen = (try? FileManager.default.contentsOfDirectory(atPath: wurzel.path)) ?? []
        var gefunden: [(Int, Auftrag)] = []
        for id in namen.compactMap(UUID.init) {
            guard let daten = try? Data(contentsOf: datei(id)), let eintrag = try? JSONDecoder().decode(Eintrag.self, from: daten) else { continue }
            var auftrag = Auftrag(id: id, dateien: eintrag.dateien, kopien: eintrag.kopien.map { ordner(id).appendingPathComponent($0) },
                                  seiten: eintrag.seiten, stand: eintrag.stand, ergebnisse: eintrag.ergebnisse, kochbuch: eintrag.kochbuch, link: eintrag.link,
                                  modell: eintrag.modell, vorher: eintrag.vorher ?? [])
            for (i, versand) in (eintrag.vorherVersand ?? []).enumerated() where auftrag.vorher.indices.contains(i) { auftrag.vorher[i].versand = versand }
            for (i, versand) in eintrag.versand.enumerated() where auftrag.ergebnisse.indices.contains(i) { auftrag.ergebnisse[i].versand = versand }
            if auftrag.erledigt {
                try? FileManager.default.removeItem(at: ordner(id))
            } else {
                gesichert[id] = eintrag
                gefunden.append((eintrag.reihe, auftrag))
            }
        }
        return gefunden.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// Eine PDF, bei der die App fragt, welche Seiten sie lesen soll.
struct SeitenFrage: Identifiable, Equatable {
    static let abSeiten = 10        // kürzere PDFs liest die App ohne Nachfrage ganz

    let id = UUID()
    let datei: URL
    let anzahl: Int

    /// Prüft eine Eingabe wie "12-15, 20". Gibt sie ohne Leerzeichen zurück, nil bei Unsinn. So versteht sie auch die Engine.
    static func auswahl(_ eingabe: String, anzahl: Int) -> String? {
        let text = eingabe.filter { !$0.isWhitespace }.replacingOccurrences(of: "–", with: "-")
        guard !text.isEmpty else { return nil }
        for teil in text.split(separator: ",", omittingEmptySubsequences: false) {
            let zahlen = teil.split(separator: "-", omittingEmptySubsequences: false).map { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
            guard (1...2).contains(zahlen.count), let von = zahlen[0], let bis = zahlen[zahlen.count - 1],
                  von >= 1, von <= bis, bis <= anzahl else { return nil }
        }
        return text
    }
}
