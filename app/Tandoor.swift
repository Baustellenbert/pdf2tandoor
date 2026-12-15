import Foundation
import Security

/// Zugang zum eigenen Tandoor. Die Adresse liegt in den App-Einstellungen, der Token im Schlüsselbund.
struct Zugang: Equatable {
    var adresse: URL
    var token: String

    /// Macht aus einer Eingabe wie "192.168.1.5:8080/" eine Adresse.
    static func adresse(aus eingabe: String) -> URL? {
        var text = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let host = URLComponents(string: "http://" + text)?.host ?? ""
            text = (istLokal(host) ? "http://" : "https://") + text
        }
        guard var teile = URLComponents(string: text), ["http", "https"].contains(teile.scheme?.lowercased()),
              let host = teile.host, !host.isEmpty, teile.user == nil, teile.password == nil else { return nil }
        teile.query = nil
        teile.fragment = nil
        while teile.path.hasSuffix("/") { teile.path.removeLast() }
        return teile.url
    }

    static func istLokal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") { return host == "::1" || ["fe80", "fc", "fd"].contains { host.hasPrefix($0) } }
        if !host.contains(".") { return true }
        let zahlen = host.split(separator: ".").compactMap { UInt8($0) }
        if zahlen.count == 4, host.split(separator: ".").count == 4 {
            switch (zahlen[0], zahlen[1]) {
            case (10, _), (127, _), (192, 168), (172, 16...31), (100, 64...127): return true
            default: return false
            }
        }
        return [".local", ".localhost", ".lan", ".home", ".internal", ".home.arpa", ".fritz.box"].contains { host.hasSuffix($0) }
    }

    var unverschluesseltNachAussen: Bool { adresse.scheme == "http" && !Self.istLokal(adresse.host ?? "") }

    // MARK: Speichern

    private static let dienst = Bundle.main.bundleIdentifier ?? "local.rezept2tandoor"
    private static let schluessel = "tandoorAdresse"
    private static var suche: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst, kSecAttrAccount as String: "Tandoor"]
    }

    static var gemerkteAdresse: URL? { UserDefaults.standard.url(forKey: schluessel) }

    static func laden() -> Zugang? {
        guard let adresse = gemerkteAdresse else { return nil }
        var frage = suche
        frage[kSecReturnData as String] = true
        var treffer: CFTypeRef?
        guard SecItemCopyMatching(frage as CFDictionary, &treffer) == errSecSuccess,
              let daten = treffer as? Data, let token = String(data: daten, encoding: .utf8) else { return nil }
        return Zugang(adresse: adresse, token: token)
    }

    func merken() throws {
        SecItemDelete(Self.suche as CFDictionary)
        var eintrag = Self.suche
        eintrag[kSecValueData as String] = Data(token.utf8)
        eintrag[kSecAttrLabel as String] = "Rezept2Tandoor: Tandoor-Token"
        let status = SecItemAdd(eintrag as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw TandoorFehler("Der Token lässt sich nicht im Schlüsselbund sichern (Fehler \(status)).")
        }
        UserDefaults.standard.set(adresse, forKey: Self.schluessel)
    }

    static func vergessen() {
        SecItemDelete(suche as CFDictionary)
        UserDefaults.standard.removeObject(forKey: schluessel)
    }
}

struct TandoorFehler: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Importergebnis: Equatable {
    var neu: Int
    var vorhanden: [String]
    var fehler: String?
}

/// Spricht mit Tandoors Schnittstelle. Das ZIP geht an denselben Import wie beim Hochladen im Browser.
final class Tandoor: NSObject, URLSessionTaskDelegate {
    private let zugang: Zugang
    private lazy var sitzung: URLSession = {
        let einstellung = URLSessionConfiguration.ephemeral
        einstellung.timeoutIntervalForRequest = 60
        return URLSession(configuration: einstellung, delegate: self, delegateQueue: nil)
    }()

    init(_ zugang: Zugang) { self.zugang = zugang }

    // Weiterleitungen nicht folgen: Der Token soll nur an die eingetragene Adresse gehen
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    /// Prüft Adresse und Token, ohne in Tandoor etwas anzulegen.
    func pruefen() async throws {
        let (status, daten) = try await anfrage("api/import-log/?page_size=1")
        guard status == 200, let antwort = try? JSONSerialization.jsonObject(with: daten) as? [String: Any],
              antwort["results"] != nil else { throw Self.unbekannt(status) }
        // Ein Import ohne Datei wird abgelehnt (400), bei fehlendem Schreibrecht aber schon vorher mit 403
        let (schreiben, _) = try await anfrage("api/import/", formular: Formular())
        guard schreiben == 400 else { throw Self.unbekannt(schreiben) }
    }

    func importieren(_ zip: Data, namen: [String]) async throws -> Importergebnis {
        struct Start: Decodable { var import_id: Int }
        struct Protokoll: Decodable { var running: Bool; var msg: String; var imported_recipes: Int }

        var formular = Formular()
        formular.feld("type", "DEFAULT")
        formular.datei("files", name: "rezepte.zip", zip)
        let (status, daten) = try await anfrage("api/import/", formular: formular)
        guard status == 200, let start = try? JSONDecoder().decode(Start.self, from: daten) else {
            if status == 400, let antwort = try? JSONSerialization.jsonObject(with: daten) as? [String: Any], let text = antwort["msg"] {
                throw TandoorFehler("Tandoor hat den Import abgelehnt: \(text)")
            }
            throw Self.unbekannt(status)
        }
        // Tandoor importiert im Hintergrund weiter und führt darüber Protokoll
        var zuletzt = Date(), stand = -1
        while Date().timeIntervalSince(zuletzt) < 120 {
            if let (status, daten) = try? await anfrage("api/import-log/\(start.import_id)/"), status == 200,
               let protokoll = try? JSONDecoder().decode(Protokoll.self, from: daten) {
                if !protokoll.running { return Self.auswerten(protokoll.msg, namen: namen) }
                if protokoll.imported_recipes != stand { (zuletzt, stand) = (Date(), protokoll.imported_recipes) }
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw TandoorFehler("Die Rezepte sind übertragen, aber Tandoor meldet nicht, dass der Import fertig ist. Bitte sieh dort nach, bevor du sie noch einmal sendest.")
    }

    /// Liest das Protokoll. Die Sätze darin sind je nach Spracheinstellung übersetzt, der Aufbau bleibt gleich:
    /// je Rezept "12 - Name", Fehlerblöcke mit "ERROR", dann übersprungene Namen, am Ende die Zahl neuer Rezepte.
    static func auswerten(_ text: String, namen: [String]) -> Importergebnis {
        let zeilen = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let neu = zeilen.last?.firstMatch(of: #/\d+/#).flatMap { Int($0.output) } ?? 0
        var vorhanden: [String] = []
        if neu < namen.count, let zeile = zeilen.dropLast().last, !zeile.hasPrefix("---"), zeile.firstMatch(of: #/^\d+ - /#) == nil {
            vorhanden = namen.filter { zeile.contains($0) }
        }
        var fehler: String?
        if let anfang = zeilen.firstIndex(where: { $0.hasPrefix("ERROR") }) {
            fehler = zeilen[anfang...].dropLast(vorhanden.isEmpty ? 1 : 2).filter { !$0.hasPrefix("---") }.prefix(4).joined(separator: "\n")
        }
        return Importergebnis(neu: neu, vorhanden: vorhanden, fehler: fehler)
    }

    // MARK: Anfragen

    struct Formular {
        let grenze = "rezept2tandoor-\(UUID().uuidString)"
        private(set) var inhalt = Data()
        mutating func feld(_ name: String, _ wert: String) {
            inhalt += Data("--\(grenze)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(wert)\r\n".utf8)
        }
        mutating func datei(_ feld: String, name: String, _ daten: Data) {
            inhalt += Data("--\(grenze)\r\nContent-Disposition: form-data; name=\"\(feld)\"; filename=\"\(name)\"\r\nContent-Type: application/zip\r\n\r\n".utf8)
            inhalt += daten + Data("\r\n".utf8)
        }
        var fertig: Data { inhalt + Data("--\(grenze)--\r\n".utf8) }
    }

    private func anfrage(_ pfad: String, formular: Formular? = nil) async throws -> (Int, Data) {
        var anfrage = URLRequest(url: URL(string: zugang.adresse.absoluteString + "/" + pfad)!)
        anfrage.setValue("Bearer \(zugang.token)", forHTTPHeaderField: "Authorization")
        anfrage.setValue("application/json", forHTTPHeaderField: "Accept")
        if let formular {
            anfrage.httpMethod = "POST"
            anfrage.setValue("multipart/form-data; boundary=\(formular.grenze)", forHTTPHeaderField: "Content-Type")
            anfrage.httpBody = formular.fertig
        }
        let daten: Data, antwort: URLResponse
        do {
            (daten, antwort) = try await sitzung.data(for: anfrage)
        } catch let fehler as URLError {
            throw TandoorFehler("Tandoor ist unter \(zugang.adresse.absoluteString) nicht erreichbar: \(fehler.localizedDescription)")
        }
        let http = antwort as! HTTPURLResponse
        switch http.statusCode {
        case 300..<400:
            let ziel = http.value(forHTTPHeaderField: "Location") ?? "unbekannt"
            if URL(string: ziel, relativeTo: anfrage.url)?.host == zugang.adresse.host, !ziel.hasPrefix("https://") || zugang.adresse.scheme == "https" {
                throw Self.unbekannt(http.statusCode)
            }
            throw TandoorFehler("Die Adresse leitet weiter nach \(ziel). Trag bitte die endgültige Adresse ein. Steht davor eine eigene Anmeldeseite, kommt die App nicht daran vorbei.")
        case 401, 403:
            throw TandoorFehler("Tandoor nimmt den Token nicht an. Er ist falsch, abgelaufen oder hat nicht den Scope „read write“.")
        case 413:
            throw TandoorFehler("Der Webserver vor Tandoor lehnt die Datei als zu groß ab. Sende weniger Rezepte auf einmal.")
        case 429:
            throw TandoorFehler("Tandoor nimmt gerade keine weiteren Importe an. Versuch es in einer Stunde noch einmal.")
        default: return (http.statusCode, daten)
        }
    }

    private static func unbekannt(_ status: Int) -> TandoorFehler {
        status >= 500
            ? TandoorFehler("Tandoor meldet einen Serverfehler (\(status)).")
            : TandoorFehler("Unter dieser Adresse antwortet kein Tandoor. Trag nur die Startadresse ein, ohne den Teil dahinter.")
    }
}
