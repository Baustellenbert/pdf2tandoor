import SwiftUI

/// Browser, aus dem yt-dlp die Anmeldung bei Instagram und Co. übernehmen kann.
enum VideoBrowser: String, CaseIterable, Identifiable {
    case keiner = "", safari, chrome, firefox, edge, brave

    static let schluessel = "videoBrowser"
    static var gewaehlt: VideoBrowser { UserDefaults.standard.string(forKey: schluessel).flatMap(VideoBrowser.init(rawValue:)) ?? .keiner }

    var id: String { rawValue }
    var name: String { self == .keiner ? "Keine" : rawValue.capitalized }
}

/// Fragt nach einem Link zu einem Kochvideo oder einer Rezeptseite.
struct LinkAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    @Environment(\.dismiss) private var schliessen
    @AppStorage(VideoBrowser.schluessel) private var browser = VideoBrowser.keiner
    @State private var eingabe = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rezept aus einem Link").font(.title2.bold())
            Text("Instagram Reel, YouTube Short, TikTok, Facebook Reel oder eine Rezeptseite. Du kannst Links auch einfach ins Fenster ziehen.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Link", text: $eingabe, prompt: Text(verbatim: "https://…")).labelsHidden().onSubmit(lesen)
                PasteButton(payloadType: String.self) { texte in
                    Task { @MainActor in eingabe = texte.first ?? "" }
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
                Button("Lesen", action: lesen).keyboardShortcut(.defaultAction).disabled(Ablage.link(in: eingabe) == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func lesen() {
        guard Ablage.link(in: eingabe) != nil else { return }
        ablage.linkAnnehmen(eingabe)
        schliessen()
    }
}
