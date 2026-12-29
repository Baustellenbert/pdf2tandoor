import SwiftUI

/// Browser, aus dem yt-dlp die Anmeldung bei Instagram und Co. übernehmen kann.
enum VideoBrowser: String, CaseIterable, Identifiable {
    case keiner = "", safari, chrome, firefox, edge, brave

    static let schluessel = "videoBrowser"
    static var gewaehlt: VideoBrowser { UserDefaults.standard.string(forKey: schluessel).flatMap(VideoBrowser.init(rawValue:)) ?? .keiner }

    var id: String { rawValue }
    var name: String { self == .keiner ? "Keine" : rawValue.capitalized }
}

/// Fragt nach Links zu Kochvideos oder Rezeptseiten.
struct LinkAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    @Environment(\.dismiss) private var schliessen
    @AppStorage(VideoBrowser.schluessel) private var browser = VideoBrowser.keiner
    @State private var eingabe = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rezepte aus Links").font(.title2.bold())
            Text("Instagram Reel, YouTube Short, TikTok, Facebook Reel oder eine Rezeptseite. Mehrere Links gehen auf einmal, am besten je Zeile einer. Du kannst sie auch einfach ins Fenster ziehen.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Links", text: $eingabe, prompt: Text(verbatim: "https://…"), axis: .vertical).labelsHidden().lineLimit(1...10).onSubmit(lesen)
                PasteButton(payloadType: String.self) { texte in
                    Task { @MainActor in eingabe += (eingabe.isEmpty ? "" : "\n") + texte.joined(separator: "\n") }
                }
            }
            Picker("Anmeldung übernehmen aus", selection: $browser) {
                ForEach(VideoBrowser.allCases) { Text($0.name).tag($0) }
            }
            Text("Nur nötig, wenn eine Plattform das Video sonst nicht zeigt. Die Anmeldung geht nur an die Plattform selbst. Safari braucht dafür in den Systemeinstellungen „Festplattenvollzugriff“ für diese App.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button(links.count > 1 ? "\(links.count) Links lesen" : "Lesen", action: lesen).keyboardShortcut(.defaultAction).disabled(links.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var links: [URL] { Links.liste(in: eingabe) }

    private func lesen() {
        guard !links.isEmpty else { return }
        ablage.linksAnnehmen(links)
        schliessen()
    }
}
