import SwiftUI
import UniformTypeIdentifiers

// Inhalte ohne Datei: aus der Zwischenablage und vom iPhone

extension Ablage {
    static let einfuegbar: [UTType] = [.fileURL, .pdf, .image, .url, .plainText]

    /// Nimmt, was in der Zwischenablage liegt: Dateien, Bilder, PDFs, Links oder einen Rezepttext.
    func einfuegen() {
        let inhalt = NSPasteboard.general
        if let dateien = inhalt.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !dateien.isEmpty {
            annehmen(dateien)
            return
        }
        let text = inhalt.string(forType: .string) ?? inhalt.string(forType: .URL)
        let bilder = (inhalt.pasteboardItems ?? []).compactMap(Self.bild)
        // Manche Programme legen zu kopiertem Text auch ein Bild davon ab, der Text ist genauer
        if let text, bilder.isEmpty || Eingabe.deuten(text) == .rezept(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            annehmen(text: text)
        } else if !bilder.isEmpty {
            annehmen(bilder: bilder)
        } else {
            meldung = "In der Zwischenablage ist nichts, was sich lesen lässt. Es gehen Dateien, Bilder, PDFs, Links und Rezepttexte."
        }
    }

    /// Fotos und Scans vom iPhone.
    func annehmen(anbieter: [NSItemProvider]) -> Bool {
        guard !anbieter.isEmpty else { return false }
        Task {
            var bilder: [Data] = []
            for stueck in anbieter {
                let art = stueck.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) ? UTType.pdf : .image
                if let daten = await Bild.daten(stueck, als: art) { bilder.append(Self.lesbar(daten)) }
            }
            annehmen(bilder: bilder)
        }
        return true
    }

    private static func bild(_ stueck: NSPasteboardItem) -> Data? {
        func daten(_ art: UTType) -> Data? {
            stueck.types.first { UTType($0.rawValue)?.conforms(to: art) == true }.flatMap { stueck.data(forType: $0) }
        }
        return (daten(.pdf) ?? daten(.image)).map(lesbar)
    }

    /// Seltene Bildarten, die die Engine nicht kennt, werden zu JPEG.
    private static func lesbar(_ daten: Data) -> Data { Eingabe.endung(daten) == nil ? Bild.jpeg(aus: daten) ?? daten : daten }
}
