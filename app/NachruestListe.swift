import Foundation
import SwiftUI
import CryptoKit

/// Ein Rezept aus Tandoor ohne Bild und was die Suche dazu ergeben hat.
struct NachruestEintrag: Codable, Equatable, Identifiable {
    enum Stand: String, Codable {
        case offen          // noch nicht gesucht
        case vorschlag      // Bild gefunden, wartet auf die Entscheidung
        case keinTreffer    // nichts Passendes gefunden
        case abgelehnt      // der Vorschlag wurde abgelehnt
        case fehler         // die Suche ging schief, später wieder versuchen
    }

    var id: Int
    var name: String
    var stand = Stand.offen
    var grund = ""
    var quelle: BildQuelle?
}

/// Rezepte in Tandoor ohne Bild: auflisten, im Hintergrund Bilder suchen, nach Prüfung durch den Nutzer über die API setzen.
/// Der Stand liegt je Tandoor-Adresse in "Application Support", damit sich später weitermachen lässt.
@MainActor
final class NachruestListe: ObservableObject {
    @Published private(set) var eintraege: [NachruestEintrag] = []
    @Published private(set) var laedt = false
    @Published private(set) var geladen = false        // die Liste kommt aus Tandoor, nicht nur vom letzten Mal
    @Published private(set) var fehler: String?        // warum das Laden nicht ging
    @Published var laeuft = false
    @Published var meldung: String?
    @Published private(set) var setzt: Set<Int> = []
    @Published private(set) var erledigt = 0           // in dieser Sitzung gesetzte Bilder
    @Published private(set) var gelesen: Int?

    private let sucher: BildSucher
    private var adresse: URL?

    init(sucher: BildSucher) {
        self.sucher = sucher
        sucher.tandoorAufgaben = { [weak self] in self?.aufgaben ?? [] }
        sucher.tandoorErgebnis = { [weak self] id, antwort in self?.ergebnis(id, antwort) }
        sucher.tandoorGestoppt = { [weak self] in self?.laeuft = false }
    }

    // MARK: Zahlen

    func anzahl(_ stand: NachruestEintrag.Stand) -> Int { eintraege.filter { $0.stand == stand }.count }
    var offeneZahl: Int { anzahl(.offen) + anzahl(.fehler) }
    var gesucht: Int { eintraege.count - offeneZahl }

    private var aufgaben: [BildSucher.Aufgabe] {
        guard laeuft else { return [] }
        return eintraege.filter { $0.stand == .offen || $0.stand == .fehler }
            .map { BildSucher.Aufgabe(ziel: .tandoor($0.id), name: $0.name) }
    }

    // MARK: Ablauf

    /// Liest die Rezepte ohne Bild aus Tandoor und führt sie mit dem gemerkten Stand zusammen.
    func laden() async {
        guard !laedt else { return }
        fehler = nil
        guard let zugang = Zugang.laden() else {
            fehler = "Tandoor ist noch nicht verbunden. Das geht über „Tandoor verbinden …“ im App-Menü."
            return
        }
        laedt = true
        gelesen = 0
        defer { laedt = false; gelesen = nil }
        do {
            if adresse != zugang.adresse {
                adresse = zugang.adresse
                geladen = false
                eintraege = lesenVonPlatte()
            }
            let ohne = try await Tandoor(zugang).rezepteOhneBild { gelesen = $0 }
            let alt = Dictionary(eintraege.map { ($0.id, $0) }, uniquingKeysWith: { erster, _ in erster })
            let nochOhne = Set(ohne.map(\.id))
            for weg in alt.keys where !nochOhne.contains(weg) { Self.bildLoeschen(weg, adresse: zugang.adresse) }
            eintraege = ohne.map { rezept in
                guard var bekannt = alt[rezept.id] else { return NachruestEintrag(id: rezept.id, name: rezept.name) }
                bekannt.name = rezept.name
                if bekannt.stand == .vorschlag, Self.bildDaten(rezept.id, adresse: zugang.adresse) == nil { bekannt.stand = .offen }
                return bekannt
            }
            geladen = true
            speichern()
        } catch {
            fehler = error.localizedDescription
        }
    }

    func starten() {
        guard sucher.imNetz else {
            meldung = "Die Bildsuche im Netz ist ausgeschaltet. Du kannst trotzdem eigene Bilder hinzufügen."
            return
        }
        guard UserDefaults.standard.bool(forKey: "bildsuchHinweisGezeigt") else {
            sucher.nachHinweis = { [weak self] in self?.starten() }
            sucher.hinweisOffen = true
            return
        }
        laeuft = true
        sucher.tandoorGeaendert()
    }

    func anhalten() {
        laeuft = false
        sucher.tandoorGeaendert()
    }

    private func ergebnis(_ id: Int, _ antwort: BildAntwort) {
        guard let i = eintraege.firstIndex(where: { $0.id == id }), let adresse else { return }
        if let bild = antwort.bild.flatMap({ Data(base64Encoded: $0) }), let quelle = antwort.quelle {
            Self.bildSpeichern(bild, id, adresse: adresse)
            eintraege[i].stand = .vorschlag
            eintraege[i].quelle = quelle
            eintraege[i].grund = ""
        } else if antwort.fehler == "netz" {
            laeuft = false
            eintraege[i].stand = .offen
            meldung = antwort.grund
        } else if !antwort.fehler.isEmpty {
            eintraege[i].stand = .fehler
            eintraege[i].grund = antwort.grund
        } else {
            eintraege[i].stand = .keinTreffer
            eintraege[i].grund = antwort.grund
        }
        speichern()
        if offeneZahl == 0 { laeuft = false }
    }

    // MARK: Entscheidungen

    func ablehnen(_ id: Int) {
        guard let i = eintraege.firstIndex(where: { $0.id == id }), let adresse else { return }
        Self.bildLoeschen(id, adresse: adresse)
        eintraege[i].stand = .abgelehnt
        eintraege[i].quelle = nil
        speichern()
    }

    func nochmalSuchen(_ id: Int) {
        guard let i = eintraege.firstIndex(where: { $0.id == id }) else { return }
        eintraege[i].stand = .offen
        eintraege[i].grund = ""
        speichern()
        starten()
    }

    func vorschauBild(_ id: Int) -> NSImage? {
        guard let adresse else { return nil }
        return Self.bildDaten(id, adresse: adresse).flatMap { NSImage(data: $0) }
    }

    /// Setzt das gefundene Bild in Tandoor.
    func uebernehmen(_ id: Int) async {
        guard let adresse, let bild = Self.bildDaten(id, adresse: adresse), let i = eintraege.firstIndex(where: { $0.id == id }) else { return }
        await setzen(id, jpeg: bild, quelle: eintraege[i].quelle)
    }

    /// Setzt ein eigenes Bild, zum Beispiel für Rezepte, zu denen nichts gefunden wurde.
    func eigenesBild(_ id: Int, jpeg: Data?) async {
        guard let jpeg else {
            meldung = "Das lässt sich nicht als Bild lesen."
            return
        }
        await setzen(id, jpeg: jpeg, quelle: nil)
    }

    func alleUebernehmen() async {
        for eintrag in eintraege where eintrag.stand == .vorschlag { await uebernehmen(eintrag.id) }
    }

    private func setzen(_ id: Int, jpeg: Data, quelle: BildQuelle?) async {
        guard let zugang = Zugang.laden(), let adresse, let name = eintraege.first(where: { $0.id == id })?.name else {
            meldung = "Tandoor ist nicht verbunden."
            return
        }
        guard !setzt.contains(id) else { return }
        setzt.insert(id)
        defer { setzt.remove(id) }
        do {
            // Setzt nur, wenn das Rezept noch kein Bild hat
            let gesetzt = try await Tandoor(zugang).bildSetzen(id, jpeg: jpeg)
            if gesetzt {
                erledigt += 1
                if let quelle { Self.nachweisen(id, name: name, quelle: quelle) }
            } else {
                meldung = "„\(name)“ hat inzwischen ein Bild. Es wurde nicht überschrieben."
            }
            Self.bildLoeschen(id, adresse: adresse)
            eintraege.removeAll { $0.id == id }
            speichern()
        } catch {
            meldung = "„\(name)“: \(error.localizedDescription)"
        }
    }

    // MARK: Ablage

    static var ordner: URL {
        let basis = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.rezept2tandoor")
        try? FileManager.default.createDirectory(at: basis, withIntermediateDirectories: true)
        return basis
    }

    private static func kennung(_ adresse: URL) -> String {
        SHA256.hash(data: Data(adresse.absoluteString.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private static func vorschlagOrdner(_ adresse: URL) -> URL {
        let url = ordner.appendingPathComponent("vorschlaege-\(kennung(adresse))")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func bildSpeichern(_ daten: Data, _ id: Int, adresse: URL) {
        try? daten.write(to: vorschlagOrdner(adresse).appendingPathComponent("\(id).jpg"), options: .atomic)
    }

    private static func bildDaten(_ id: Int, adresse: URL) -> Data? {
        try? Data(contentsOf: vorschlagOrdner(adresse).appendingPathComponent("\(id).jpg"))
    }

    private static func bildLoeschen(_ id: Int, adresse: URL) {
        try? FileManager.default.removeItem(at: vorschlagOrdner(adresse).appendingPathComponent("\(id).jpg"))
    }

    private var stand: URL? { adresse.map { Self.ordner.appendingPathComponent("nachruesten-\(Self.kennung($0)).json") } }

    private func speichern() {
        guard let stand, let daten = try? JSONEncoder().encode(eintraege) else { return }
        try? daten.write(to: stand, options: .atomic)
    }

    private func lesenVonPlatte() -> [NachruestEintrag] {
        guard let stand, let daten = try? Data(contentsOf: stand) else { return [] }
        return ((try? JSONDecoder().decode([NachruestEintrag].self, from: daten)) ?? []).entdoppelt()
    }

    /// Wer welches Bild von wo hat, damit sich die Namensnennung später nachlesen lässt.
    struct Nachweis: Codable {
        var datum: Date
        var rezept: Int
        var name: String
        var quelle: BildQuelle
    }

    static var nachweisDatei: URL { ordner.appendingPathComponent("bildnachweis.json") }

    private static func nachweisen(_ id: Int, name: String, quelle: BildQuelle) {
        var alle = (try? Data(contentsOf: nachweisDatei)).flatMap { try? JSONDecoder.nachweis.decode([Nachweis].self, from: $0) } ?? []
        alle.append(Nachweis(datum: .now, rezept: id, name: name, quelle: quelle))
        if let daten = try? JSONEncoder.nachweis.encode(alle) { try? daten.write(to: nachweisDatei, options: .atomic) }
    }
}

private extension JSONEncoder {
    static var nachweis: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

private extension JSONDecoder {
    static var nachweis: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
