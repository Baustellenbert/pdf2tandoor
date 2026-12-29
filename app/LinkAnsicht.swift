import SwiftUI

/// Browser, aus dem yt-dlp die Anmeldung bei Instagram und Co. übernehmen kann.
enum VideoBrowser: String, CaseIterable, Identifiable {
    case keiner = "", safari, chrome, firefox, edge, brave

    static let schluessel = "videoBrowser"
    static var gewaehlt: VideoBrowser { UserDefaults.standard.string(forKey: schluessel).flatMap(VideoBrowser.init(rawValue:)) ?? .keiner }

    var id: String { rawValue }
    var name: String { self == .keiner ? "Keine" : rawValue.capitalized }
}

/// Aus welchem Browser die Anmeldung kommt. Steht im Fenster für Links und direkt bei einem Link, der daran gescheitert ist.
struct BrowserWahl: View {
    @AppStorage(VideoBrowser.schluessel) private var browser = VideoBrowser.keiner

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Anmeldung übernehmen aus", selection: $browser) {
                ForEach(VideoBrowser.allCases) { Text($0.name).tag($0) }
            }
            Text(browser == .safari ? "Safari braucht in den Systemeinstellungen „Festplattenvollzugriff“ für diese App."
                 : "Nur nötig, wenn eine Plattform das Video sonst nicht zeigt.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Fragt nach Links zu Kochvideos oder Rezeptseiten oder nach einem Rezept als Text.
struct LinkAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    @Environment(\.dismiss) private var schliessen
    @State private var eingabe = ""
    @State private var download = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Links oder Rezepttext").font(.title2.bold())
            Text("Reels, Shorts, TikToks, Rezeptseiten oder ein ganzes Rezept als Text. Mehrere Links gehen auf einmal.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                TextField("Links oder Rezepttext", text: $eingabe, prompt: Text(verbatim: "https://…"), axis: .vertical).labelsHidden().lineLimit(3...12).onSubmit(lesen)
                PasteButton(payloadType: String.self) { texte in
                    Task { @MainActor in eingabe += (eingabe.isEmpty ? "" : "\n") + texte.joined(separator: "\n") }
                }
            }
            if deutung == .zuKurz, !leer { HinweisText("Darin steckt weder ein Link noch ein ganzes Rezept mit Zutaten und Zubereitung.").font(.caption) }
            BrowserWahl()
            if download {
                Text("Beim ersten Video lädt die App einmalig etwa 1,5 GB, um Gesprochenes zu verstehen.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button(aufschrift, action: lesen).keyboardShortcut(.defaultAction).disabled(deutung == .zuKurz)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { download = !Spracherkennung.vorhanden(in: NachruestListe.ordner) }
    }

    private var leer: Bool { eingabe.allSatisfy(\.isWhitespace) }
    private var deutung: Eingabe { Eingabe.deuten(eingabe) }
    private var aufschrift: String {
        switch deutung {
        case .links(let links) where links.count > 1: "\(links.count) Links lesen"
        case .rezept: "Rezept lesen"
        default: "Lesen"
        }
    }

    private func lesen() {
        guard deutung != .zuKurz else { return }
        ablage.annehmen(text: eingabe)
        eingabe = ""        // Die Eingabetaste kann Feld und Knopf zugleich auslösen
        schliessen()
    }
}
