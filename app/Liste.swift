import Foundation

/// Was ein Modell aus dem Auftrag gelesen hat, mit allen Änderungen des Nutzers.
struct Fassung: Equatable, Identifiable {
    var id = UUID()
    var ergebnisse: [Ergebnis]

    var modell: String? { ergebnisse.first?.modell }
}

/// Eine Datei, mehrere Bilder, die zusammen ein Dokument ergeben, ein eingefügter Text oder ein Link.
struct Auftrag: Identifiable {
    enum Stand: Codable, Equatable {
        case wartet, laeuft, fertig, fehler(String)
        case angehalten         // der Nutzer hat das Lesen abgebrochen
    }
    /// Wie weit das Senden ist.
    enum Sendestand { case offen, teilweise, uebersprungen, inTandoor }

    var id = UUID()
    let dateien: [URL]
    let kopien: [URL]
    var seiten: String?         // nur diese Seiten der PDF, sonst alle
    var bezeichnung: String?    // bei eingefügtem Text seine erste Zeile
    var stand = Stand.wartet
    var fehlerArt: FehlerArt?
    var fassungen: [Fassung] = []
    var aktiveFassung: UUID?
    var kochbuch: Kochbuch?
    var link: URL?              // Video oder Rezeptseite, dann gibt es keine Dateien
    var fortschritt: String?    // was die Engine gerade tut
    var anteil: Double?         // davon geschafft, 0 bis 1, falls bekannt
    var begonnen: Date?         // seit wann die Engine daran liest
    var modell: String?         // nur beim Neulesen: das Modell dafür

    /// Die Rezepte der gewählten Fassung.
    var ergebnisse: [Ergebnis] {
        get { fassungen.first { $0.id == aktiveFassung }?.ergebnisse ?? [] }
        set {
            if let i = fassungen.firstIndex(where: { $0.id == aktiveFassung }) { fassungen[i].ergebnisse = newValue }
            else if !newValue.isEmpty { neueFassung(newValue) }
        }
    }

    private mutating func neueFassung(_ ergebnisse: [Ergebnis]) {
        let neu = Fassung(ergebnisse: ergebnisse)
        fassungen.append(neu)
        aktiveFassung = neu.id
    }

    mutating func wechseln(zu fassung: UUID) {
        if stand == .fertig, fassungen.contains(where: { $0.id == fassung }) { aktiveFassung = fassung }
    }

    /// Ändert ein Rezept, auch wenn es in einer anderen Fassung steht. false, wenn es nicht hierher gehört.
    @discardableResult
    mutating func aendern(_ ergebnis: UUID, _ aenderung: (inout Ergebnis) -> Void) -> Bool {
        for f in fassungen.indices {
            guard let e = fassungen[f].ergebnisse.firstIndex(where: { $0.id == ergebnis }) else { continue }
            aenderung(&fassungen[f].ergebnisse[e])
            return true
        }
        return false
    }

    /// Übernimmt das Ergebnis der Engine. Scheitert ein Neulesen, bleibt die bisherige Fassung. Gibt dann den Grund zurück.
    mutating func gelesen(_ neu: [Ergebnis], _ neuerStand: Stand, art: FehlerArt? = nil) -> String? {
        (fortschritt, anteil, modell, fehlerArt) = (nil, nil, nil, nil)
        if case .fehler(let grund) = neuerStand {
            stand = ergebnisse.isEmpty ? neuerStand : .fertig
            if ergebnisse.isEmpty { fehlerArt = art }
            return ergebnisse.isEmpty ? nil : grund
        }
        if !neu.isEmpty { neueFassung(neu) }
        stand = neuerStand
        return nil
    }

    /// Der Nutzer will nicht länger warten. Beim Neulesen geht es zurück zur bisherigen Fassung.
    mutating func anhalten() {
        guard istOffen else { return }
        (fortschritt, anteil) = (nil, nil)
        if ergebnisse.isEmpty { stand = .angehalten } else { (stand, modell) = (.fertig, nil) }
    }

    /// Was die Engine lesen soll.
    var quellen: [String] { link.map { [$0.absoluteString] } ?? kopien.map(\.path) }
    var originale: [URL] { link.map { [$0] } ?? kopien }
    var titel: String { link.map(Links.titel) ?? bezeichnung ?? dateiTitel }
    /// Die vollständige Adresse, der Titel nennt nur einen Teil davon.
    var adresse: String? { link?.absoluteString }
    private var dateiTitel: String { dateien.map(\.lastPathComponent).joined(separator: " + ") + (seiten.map { " (Seiten \($0))" } ?? "") }
    var istOffen: Bool { stand == .wartet || stand == .laeuft }
    var gescheitert: Bool { if case .fehler = stand { true } else { false } }
    var gesendet: Bool { ergebnisse.contains { $0.versand != nil } }
    var sendestand: Sendestand {
        if ergebnisse.allSatisfy(\.mussGesendetWerden) { return .offen }
        if ergebnisse.contains(where: \.mussGesendetWerden) { return .teilweise }
        return ergebnisse.contains(where: \.uebersprungen) ? .uebersprungen : .inTandoor
    }
    /// Alles ist in Tandoor, auch im Kochbuch. Von Tandoor Übersprungenes zählt nicht dazu.
    var erledigt: Bool {
        stand == .fertig && !ergebnisse.isEmpty && ergebnisse.allSatisfy { $0.inTandoor && !$0.mussEinsortiertWerden(in: kochbuch) }
    }
}

// MARK: Entfernen und zurückholen

/// Was aus der Liste genommen wurde und wo es stand.
struct Entferntes {
    fileprivate var auftraege: [(stelle: Int, auftrag: Auftrag)] = []
    fileprivate var rezept: (auftrag: UUID, fassung: UUID, stelle: Int, ergebnis: Ergebnis)?

    var auftragsIds: Set<UUID> { Set(auftraege.map(\.auftrag.id)) }
    var rezeptId: UUID? { rezept?.ergebnis.id }
}

extension [Auftrag] {
    mutating func entfernen(_ ids: Set<UUID>) -> Entferntes {
        let weg = enumerated().filter { ids.contains($0.element.id) }.map { (stelle: $0.offset, auftrag: $0.element) }
        removeAll { ids.contains($0.id) }
        return Entferntes(auftraege: weg)
    }

    /// Nimmt ein einzelnes Rezept heraus. War es das letzte, geht der ganze Auftrag.
    mutating func rezeptEntfernen(_ ergebnis: UUID) -> Entferntes? {
        guard let a = firstIndex(where: { $0.ergebnisse.contains { $0.id == ergebnis } }), let fassung = self[a].aktiveFassung,
              let e = self[a].ergebnisse.firstIndex(where: { $0.id == ergebnis }) else { return nil }
        if self[a].ergebnisse.count == 1 { return entfernen([self[a].id]) }
        return Entferntes(rezept: (self[a].id, fassung, e, self[a].ergebnisse.remove(at: e)))
    }

    mutating func zurueckholen(_ entferntes: Entferntes) {
        for (stelle, auftrag) in entferntes.auftraege where !contains(where: { $0.id == auftrag.id }) {
            var auftrag = auftrag
            if auftrag.stand == .laeuft { (auftrag.stand, auftrag.fortschritt, auftrag.anteil) = (.wartet, nil, nil) }     // das Lesen endete mit dem Entfernen
            insert(auftrag, at: Swift.min(stelle, count))
        }
        if let rezept = entferntes.rezept, let a = firstIndex(where: { $0.id == rezept.auftrag }),
           let f = self[a].fassungen.firstIndex(where: { $0.id == rezept.fassung }) {
            self[a].fassungen[f].ergebnisse.insert(rezept.ergebnis, at: Swift.min(rezept.stelle, self[a].fassungen[f].ergebnisse.count))
        }
    }
}

// MARK: Speichern

/// Bewahrt die Liste auf, damit gelesene und geänderte Rezepte einen Neustart oder Absturz überstehen.
/// Je Auftrag ein Ordner mit den Kopien der Originale und "auftrag.json".
final class ListenSpeicher {
    private struct Eintrag: Codable, Equatable {
        struct Gelesen: Codable, Equatable {
            var id: UUID
            var ergebnisse: [Ergebnis]
            var versand: [Versand?]
        }
        var reihe: Int
        var dateien: [URL]
        var kopien: [String]
        var seiten: String?
        var bezeichnung: String?
        var stand: Auftrag.Stand
        var fehlerArt: String?
        var fassungen: [Gelesen]?
        var aktiveFassung: UUID?
        var kochbuch: Kochbuch?
        var link: URL?
        var modell: String?
        // Bis Version 1.5 gab es statt der Fassungen nur die jetzige und die vorige
        var ergebnisse: [Ergebnis]?
        var versand: [Versand?]?
        var vorher: [Ergebnis]?
        var vorherVersand: [Versand?]?

        init(_ auftrag: Auftrag, reihe: Int) {
            self.reihe = reihe
            dateien = auftrag.dateien
            kopien = auftrag.kopien.map(\.lastPathComponent)
            seiten = auftrag.seiten
            bezeichnung = auftrag.bezeichnung
            stand = auftrag.stand == .laeuft ? .wartet : auftrag.stand
            fehlerArt = auftrag.fehlerArt?.rawValue
            fassungen = auftrag.fassungen.map { Gelesen(id: $0.id, ergebnisse: $0.ergebnisse, versand: $0.ergebnisse.map(\.versand)) }
            aktiveFassung = auftrag.aktiveFassung
            kochbuch = auftrag.kochbuch
            link = auftrag.link
            modell = auftrag.modell
        }

        func auftrag(_ id: UUID, ordner: URL) -> Auftrag {
            let alte = [(vorher, vorherVersand), (ergebnisse, versand)].compactMap { ergebnisse, versand in
                ergebnisse.flatMap { $0.isEmpty ? nil : Gelesen(id: UUID(), ergebnisse: $0, versand: versand ?? []) }
            }
            let fassungen = (fassungen ?? alte).map { gelesen in
                var fassung = Fassung(id: gelesen.id, ergebnisse: gelesen.ergebnisse)
                for (i, versand) in gelesen.versand.enumerated() where fassung.ergebnisse.indices.contains(i) { fassung.ergebnisse[i].versand = versand }
                return fassung
            }
            return Auftrag(id: id, dateien: dateien, kopien: kopien.map { ordner.appendingPathComponent($0) }, seiten: seiten, bezeichnung: bezeichnung,
                           stand: stand, fehlerArt: fehlerArt.flatMap(FehlerArt.init), fassungen: fassungen, aktiveFassung: aktiveFassung ?? fassungen.last?.id,
                           kochbuch: kochbuch, link: link, modell: modell)
        }
    }

    private let wurzel: URL
    private var gesichert: [UUID: Eintrag] = [:]

    init(_ wurzel: URL) { self.wurzel = wurzel }

    func ordner(_ id: UUID) -> URL { wurzel.appendingPathComponent(id.uuidString) }
    private func datei(_ id: UUID) -> URL { ordner(id).appendingPathComponent("auftrag.json") }
    /// Steht im Ordner eines entfernten Auftrags. Bis zum Beenden bleibt er, damit sich das Entfernen zurücknehmen lässt.
    private func marke(_ id: UUID) -> URL { ordner(id).appendingPathComponent("entfernt") }

    /// Schreibt, was sich geändert hat, und merkt entfernte Aufträge zum Löschen vor.
    func sichern(_ auftraege: [Auftrag]) throws {
        for (reihe, auftrag) in auftraege.enumerated() {
            let eintrag = Eintrag(auftrag, reihe: reihe)
            guard gesichert[auftrag.id] != eintrag else { continue }
            try FileManager.default.createDirectory(at: ordner(auftrag.id), withIntermediateDirectories: true)
            try JSONEncoder().encode(eintrag).write(to: datei(auftrag.id), options: .atomic)
            try? FileManager.default.removeItem(at: marke(auftrag.id))
            gesichert[auftrag.id] = eintrag
        }
        for id in Set(gesichert.keys).subtracting(auftraege.map(\.id)) {
            try? Data().write(to: marke(id))
            try? FileManager.default.removeItem(at: datei(id))
            gesichert[id] = nil
        }
    }

    /// Löscht die Ordner entfernter Aufträge endgültig.
    func aufraeumen() {
        for id in ids where FileManager.default.fileExists(atPath: marke(id).path) { try? FileManager.default.removeItem(at: ordner(id)) }
    }

    private var ids: [UUID] { ((try? FileManager.default.contentsOfDirectory(atPath: wurzel.path)) ?? []).compactMap(UUID.init) }

    /// Die Liste vom letzten Mal, ohne das, was schon vollständig in Tandoor ist. Das bekommt vor dem Löschen `erledigt` zu sehen.
    /// Unlesbare Ordner bleiben unberührt.
    func laden(erledigt: (Auftrag) -> Void = { _ in }) -> [Auftrag] {
        aufraeumen()
        var gefunden: [(Int, Auftrag)] = []
        for id in ids {
            guard let daten = try? Data(contentsOf: datei(id)), let eintrag = try? JSONDecoder().decode(Eintrag.self, from: daten) else { continue }
            let auftrag = eintrag.auftrag(id, ordner: ordner(id))
            if auftrag.erledigt {
                erledigt(auftrag)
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
