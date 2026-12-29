import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Bilder lesen, verkleinern und als JPEG ablegen. HEIC, PNG, WebP und die gedrehten Fotos vom iPhone gehen alle.
enum Bild {
    static let laengsteSeite = 1600

    static func jpeg(aus url: URL) -> Data? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(jpeg)
    }

    static func jpeg(aus daten: Data) -> Data? {
        CGImageSourceCreateWithData(daten as CFData, nil).flatMap(jpeg)
    }

    private static func jpeg(_ quelle: CGImageSource) -> Data? {
        guard CGImageSourceGetCount(quelle) > 0,
              let eigenschaften = CGImageSourceCopyPropertiesAtIndex(quelle, 0, nil) as? [CFString: Any],
              let breite = eigenschaften[kCGImagePropertyPixelWidth] as? Int,
              let hoehe = eigenschaften[kCGImagePropertyPixelHeight] as? Int, breite > 0, hoehe > 0 else { return nil }
        let optionen: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,      // gedrehte Handyfotos richtig herum
            kCGImageSourceThumbnailMaxPixelSize: min(laengsteSeite, max(breite, hoehe)),
        ]
        guard let bild = CGImageSourceCreateThumbnailAtIndex(quelle, 0, optionen as CFDictionary) else { return nil }
        let daten = NSMutableData()
        guard let ziel = CGImageDestinationCreateWithData(daten, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(ziel, bild, [
            kCGImageDestinationLossyCompressionQuality: 0.88,
            kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),     // durchsichtige PNGs nicht schwarz
        ] as CFDictionary)
        return CGImageDestinationFinalize(ziel) ? daten as Data : nil
    }

    /// Ein Bild aus der Zwischenablage: eine kopierte Datei oder ein kopiertes Bild.
    static func ausZwischenablage() -> Data? {
        let ablage = NSPasteboard.general
        if let urls = ablage.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls { if let daten = jpeg(aus: url) { return daten } }
        }
        for typ in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")] {
            if let daten = ablage.data(forType: typ), let jpeg = jpeg(aus: daten) { return jpeg }
        }
        return nil
    }

    static func jpeg(aus anbieter: [NSItemProvider]) async -> Data? {
        for stueck in anbieter {
            if stueck.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await url(stueck), let daten = jpeg(aus: url) { return daten }
            if stueck.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let daten = await daten(stueck, als: .image), let jpeg = jpeg(aus: daten) { return jpeg }
        }
        return nil
    }

    private static func url(_ stueck: NSItemProvider) async -> URL? {
        await withCheckedContinuation { weiter in
            _ = stueck.loadObject(ofClass: URL.self) { url, _ in weiter.resume(returning: url?.isFileURL == true ? url : nil) }
        }
    }

    static func daten(_ stueck: NSItemProvider, als art: UTType) async -> Data? {
        await withCheckedContinuation { weiter in
            _ = stueck.loadDataRepresentation(forTypeIdentifier: art.identifier) { daten, _ in weiter.resume(returning: daten) }
        }
    }
}

extension Ergebnis {
    var vorschau: NSImage? { photo.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) } }

    mutating func bildSetzen(_ jpeg: Data?, quelle: BildQuelle? = nil) {
        photo = jpeg?.base64EncodedString()
        photo_source = jpeg == nil ? nil : quelle
    }
}

/// Zeigt das Bild eines Rezepts und lässt es ersetzen, entfernen oder von Hand setzen.
struct BildFeld: View {
    @EnvironmentObject var bilder: BildSucher
    @Binding var ergebnis: Ergebnis
    @State private var waehlen = false
    @State private var darueber = false
    @State private var vorschau: NSImage?
    @State private var fehler: String?
    @State private var einschalten = false
    @State private var voriges: (photo: String, quelle: BildQuelle?)?      // zuletzt entfernt oder ersetzt, lässt sich zurückholen
    @State private var abgelehnt: [String] = []        // Seiten der Bilder aus dem Netz, die der Nutzer nicht wollte

    var body: some View {
        LabeledContent("Bild") {
            VStack(alignment: .trailing, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if let vorschau {
                        // Als overlay, damit ein Hochformat-Bild die Zeile nicht auseinanderzieht
                        Color.clear.overlay { Image(nsImage: vorschau).resizable().scaledToFill() }
                    } else {
                        Rectangle().fill(.quaternary).overlay {
                            VStack(spacing: 4) {
                                Image(systemName: "photo").font(.title)
                                Text(darueber ? "Hier loslassen" : "Kein Bild").font(.caption)
                            }.foregroundStyle(.secondary)
                        }
                    }
                    if ergebnis.photo_source != nil {
                        Label("Aus dem Netz", systemImage: "globe")
                            .font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule()).padding(6)
                    }
                }
                .frame(width: 240, height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { if darueber { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(vorschau == nil ? "Kein Bild" : ergebnis.photo_source == nil ? "Bild des Rezepts" : "Bild des Rezepts, aus dem Netz")
                .accessibilityAddTraits(.isImage)
                if let quelle = ergebnis.photo_source { QuellenText(quelle: quelle) }
                HStack {
                    Button("Bild wählen …") { waehlen = true }
                    Button("Einfügen", action: einfuegen).help("Ein kopiertes Bild oder eine kopierte Datei einfügen")
                    if ergebnis.photo != nil { Button("Entfernen", role: .destructive, action: entfernen) }
                }
                HStack {
                    if let voriges, voriges.photo != ergebnis.photo { Button("Voriges Bild zurückholen", action: zurueckholen) }
                    Button(ergebnis.photo_source == nil ? "Im Netz suchen" : "Anderes Bild suchen", action: suchenOderFragen)
                        .disabled(bilder.sucht(ergebnis.id))
                        .help("Sucht mit dem Namen des Gerichts nach einem frei lizenzierten Bild. Das jetzige lässt sich danach zurückholen.")
                }
                if ergebnis.photo == nil || ergebnis.photo_source != nil { suchStand }
                if let fehler { HinweisText(fehler, art: .fehler).font(.caption) }
            }
        }
        .task(id: ergebnis.photo) { vorschau = ergebnis.vorschau }
        .alert("Bildsuche im Netz einschalten?", isPresented: $einschalten) {
            Button("Einschalten und suchen") { suchen() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Suche ist ausgeschaltet. Eingeschaltet sucht die App auch für andere neue Rezepte ohne Bild. Nach außen geht nur der Name des Gerichts.")
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $darueber) { anbieter in
            Task { await uebernehmen(Bild.jpeg(aus: anbieter)) }
            return true
        }
        .onPasteCommand(of: [.fileURL, .image]) { anbieter in
            Task { await uebernehmen(Bild.jpeg(aus: anbieter)) }
        }
        .fileImporter(isPresented: $waehlen, allowedContentTypes: [.image]) {
            if case .success(let url) = $0 {
                let zugriff = url.startAccessingSecurityScopedResource()
                defer { if zugriff { url.stopAccessingSecurityScopedResource() } }
                Task { await uebernehmen(Bild.jpeg(aus: url)) }
            }
        }
    }

    @ViewBuilder private var suchStand: some View {
        switch bilder.stand[ergebnis.id] {
        case .wartet?: Label("Bildsuche im Netz wartet", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
        case .sucht?:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Sucht ein Bild im Netz …").font(.caption).foregroundStyle(.secondary)
                Button("Abbrechen") { bilder.abbrechen(ergebnis.id) }.buttonStyle(.link).font(.caption)
            }
        case .nichts(let grund)?: Text("\(grund). Du kannst selbst ein Bild hinzufügen.").font(.caption).foregroundStyle(.secondary)
        case .fehler(let text)?: HinweisText(text).font(.caption)
        case nil: EmptyView()
        }
    }

    private func suchenOderFragen() {
        // Vor der allerersten Suche fragt der BildSucher selbst, zweimal muss es nicht sein
        if bilder.imNetz || !UserDefaults.standard.bool(forKey: "bildsuchHinweisGezeigt") { suchen() } else { einschalten = true }
    }

    private func suchen() {
        fehler = nil
        if let seite = ergebnis.photo_source?.seite {
            // Bleibt stehen, bis ein anderes gefunden ist
            merken()
            if !abgelehnt.contains(seite) { abgelehnt.append(seite) }
        } else if ergebnis.photo != nil {
            entfernen()         // sonst behielte der BildSucher das eigene
        }
        if !bilder.imNetz { bilder.imNetz = true }
        bilder.suchen(ergebnis, ohne: abgelehnt)
    }

    private func merken() { voriges = ergebnis.photo.map { (photo: $0, quelle: ergebnis.photo_source) } }

    private func entfernen() {
        merken()
        ergebnis.bildSetzen(nil)
    }

    private func zurueckholen() {
        guard let zurueck = voriges else { return }
        bilder.abbrechen(ergebnis.id)
        entfernen()         // so lassen sich zwei Bilder hin und her vergleichen
        (ergebnis.photo, ergebnis.photo_source) = (zurueck.photo, zurueck.quelle)
    }

    private func einfuegen() {
        if let daten = Bild.ausZwischenablage() {
            Task { await uebernehmen(daten) }
        } else {
            fehler = "In der Zwischenablage ist kein Bild."
        }
    }

    private func uebernehmen(_ daten: Data?) async {
        guard let daten else {
            fehler = "Das lässt sich nicht als Bild lesen."
            return
        }
        fehler = nil
        bilder.abbrechen(ergebnis.id)
        ergebnis.bildSetzen(daten)
    }
}

/// Titel, Urheber, Lizenz und Quelle eines Bildes aus dem Netz.
struct QuellenText: View {
    let quelle: BildQuelle
    var ausrichtung = HorizontalAlignment.trailing

    var body: some View {
        VStack(alignment: ausrichtung, spacing: 2) {
            Text("„\(quelle.titel)“ von \(quelle.urheber)").lineLimit(2)
            HStack(spacing: 4) {
                if let url = quelle.lizenzURL { Link(quelle.lizenz, destination: url) } else { Text(quelle.lizenz) }
                Text("·")
                if let url = quelle.seiteURL { Link(quelle.quelle, destination: url) } else { Text(quelle.quelle) }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .multilineTextAlignment(ausrichtung == .leading ? .leading : .trailing)
        .frame(maxWidth: 320, alignment: Alignment(horizontal: ausrichtung, vertical: .center))
    }
}
