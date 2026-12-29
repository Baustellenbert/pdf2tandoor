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

    /// Alle Links einer eingefügten Liste. Steht in einer Zeile noch Text, wie ihn Apps beim Teilen dazuschreiben, zählt nur ihr erster.
    static func liste(in text: String) -> [URL] {
        var gefunden: [URL] = []
        for zeile in text.split(whereSeparator: \.isNewline).map(String.init) {
            let links = treffer(zeile)
            var rest = zeile
            for link in links.reversed() { rest.removeSubrange(link.bereich) }
            for link in rest.contains(where: \.isLetter) ? Array(links.prefix(1)) : links where !gefunden.contains(link.url) { gefunden.append(link.url) }
        }
        return gefunden
    }
}
