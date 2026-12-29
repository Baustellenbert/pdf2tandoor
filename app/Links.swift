import Foundation

/// Findet Links in Texten, auch ohne „https://“ davor. Welche Seiten sich lesen lassen, entscheidet die Engine.
enum Links {
    private static let sucher = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func treffer(_ text: String) -> [(url: URL, bereich: Range<String.Index>)] {
        (sucher?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).compactMap { fund in
            guard let url = fund.url, ["http", "https"].contains(url.scheme), let bereich = Range(fund.range, in: text) else { return nil }
            return (url, bereich)
        }
    }

    /// Der erste Link in einem Text.
    static func erster(in text: String) -> URL? { treffer(text).first?.url }

    static func ohneLinks(_ text: String) -> String {
        var rest = text
        for link in treffer(text).reversed() { rest.removeSubrange(link.bereich) }
        return rest
    }

    /// Alle Links einer eingefügten Liste. Steht in einer Zeile noch Text, wie ihn Apps beim Teilen dazuschreiben, zählt nur ihr erster.
    static func liste(in text: String) -> [URL] {
        var gefunden: [URL] = []
        for zeile in text.split(whereSeparator: \.isNewline).map(String.init) {
            let links = treffer(zeile)
            for link in ohneLinks(zeile).contains(where: \.isLetter) ? Array(links.prefix(1)) : links where !gefunden.contains(link.url) { gefunden.append(link.url) }
        }
        return gefunden
    }

    /// Kurz und unterscheidbar für die Liste, z. B. „Instagram · DAbc123“ oder „chefkoch.de · pfannkuchen“.
    static func titel(_ link: URL) -> String {
        let host = (link.host() ?? "").lowercased()
        let seite = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let plattform = ["instagram.com": "Instagram", "youtube.com": "YouTube", "youtu.be": "YouTube", "tiktok.com": "TikTok",
                         "facebook.com": "Facebook", "fb.watch": "Facebook"].first { seite == $0.key || seite.hasSuffix("." + $0.key) }?.value
        // „watch?v=…“ sagt im Pfad nicht, welches Video gemeint ist
        let video = plattform == nil ? nil : URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        var ende = video ?? (link.path().split(separator: "/").last.map { String($0).removingPercentEncoding ?? String($0) } ?? "")
        for endung in [".html", ".htm", ".php"] where ende.lowercased().hasSuffix(endung) { ende.removeLast(endung.count) }
        let anfang = plattform ?? (seite.isEmpty ? link.absoluteString : seite)
        return ende.isEmpty ? anfang : "\(anfang) · \(Eingabe.gekuerzt(ende))"
    }
}

/// Was in einem eingefügten oder geteilten Text steckt.
enum Eingabe: Equatable {
    case links([URL]), rezept(String), zuKurz

    static let mindestens = 80      // kürzer ist kein Rezept

    /// Mit ein paar Worten drumherum, wie sie Apps beim Teilen dazuschreiben, zählen die Links. Steht mehr da, ist es das Rezept selbst.
    static func deuten(_ text: String) -> Eingabe {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = Links.liste(in: text)
        let inhalt = text.split(whereSeparator: \.isNewline).map(String.init).filter { zeile in
            let rest = Links.ohneLinks(zeile)
            return rest.contains(where: \.isLetter) && (rest == zeile || rest.count > 200)
        }
        if !links.isEmpty, inhalt.count <= 3, inhalt.joined().count < 200 { return .links(links) }
        return text.count < mindestens ? .zuKurz : .rezept(text)
    }

    /// Die erste Zeile eines Textes als Titel.
    static func titel(_ text: String) -> String {
        gekuerzt(text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Eingefügter Text")
    }

    static func gekuerzt(_ text: String, auf laenge: Int = 60) -> String {
        text.count <= laenge ? text : text.prefix(laenge - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Den Inhalt einer Textdatei, auch aus älteren Programmen, die kein UTF-8 schreiben.
    static func lesen(_ daten: Data) -> String? {
        if daten.starts(with: [0xFF, 0xFE]) || daten.starts(with: [0xFE, 0xFF]) { return String(data: daten, encoding: .utf16) }
        return String(data: daten, encoding: .utf8) ?? String(data: daten, encoding: .windowsCP1252)
    }

    /// Die passende Dateiendung zu Daten aus Zwischenablage oder Scan, nil bei Unbekanntem.
    static func endung(_ daten: Data) -> String? {
        let anfang = [UInt8](daten.prefix(12))
        func steht(_ text: String, ab stelle: Int = 0) -> Bool { anfang.dropFirst(stelle).starts(with: Array(text.utf8)) }
        if steht("%PDF") { return "pdf" }
        if anfang.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if anfang.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if anfang.starts(with: [0x49, 0x49, 0x2A, 0]) || anfang.starts(with: [0x4D, 0x4D, 0, 0x2A]) { return "tiff" }
        if steht("RIFF"), steht("WEBP", ab: 8) { return "webp" }
        if steht("ftyp", ab: 4), ["heic", "heix", "heim", "heis", "hevc", "mif1", "msf1"].contains(where: { steht($0, ab: 8) }) { return "heic" }
        return nil
    }
}
