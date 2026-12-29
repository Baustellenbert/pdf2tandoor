import SwiftUI
import UniformTypeIdentifiers

struct Hauptfenster: View {
    @EnvironmentObject var ablage: Ablage
    @EnvironmentObject var bilder: BildSucher
    @EnvironmentObject var sammlung: Sammlung
    @Environment(\.undoManager) private var undoManager
    @State private var darueber = false

    var body: some View {
        NavigationSplitView {
            AuftragListe()
        } detail: {
            detail
        }
        .overlay {
            if darueber {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 4).padding(4).allowsHitTesting(false)
            }
        }
        .modifier(Annahme(darueber: $darueber))
        .toolbar { symbolleiste }
        .navigationSubtitle(untertitel)
        .modifier(Blaetter())
        .modifier(Fragen())
        .onChange(of: undoManager, initial: true) { _, neu in ablage.undoManager = neu }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await ablage.modellPruefen() }       // in LM Studio kann ein Modell dazugekommen sein
        }
        .task {
            await ablage.modellPruefen()
            ablage.fortsetzen()
        }
    }

    @ViewBuilder private var detail: some View {
        if let auftrag = ablage.auftraege.first(where: { $0.id == ablage.auswahl }) {
            AuftragAnsicht(auftrag: auftrag).id(auftrag.id)
        } else {
            ContentUnavailableView {
                Label("Rezepte hierher ziehen", systemImage: "square.and.arrow.down")
            } description: {
                Text("PDFs, Scans, Fotos, Textdateien oder Links zu Reels, Shorts, TikToks und Rezeptseiten. Kopiertes fügst du mit ⌘V ein.")
            } actions: {
                Button("Dateien auswählen …") { ablage.dateienOffen = true }.buttonStyle(.borderedProminent)
                Button("Links oder Text hinzufügen …") { ablage.linkOffen = true }
            }
        }
    }

    // MARK: Symbolleiste

    @ToolbarContentBuilder private var symbolleiste: some ToolbarContent {
        ToolbarItem { Button("Dateien hinzufügen", systemImage: "plus") { ablage.dateienOffen = true }.help("PDFs, Bilder oder Textdateien hinzufügen (⌘O)") }
        ToolbarItem { Button("Links hinzufügen", systemImage: "link") { ablage.linkOffen = true }.help("Reels, Shorts, TikToks, Rezeptseiten oder einen Rezepttext lesen (⌘L)") }
        ToolbarItem { Button("Rezepte in Tandoor prüfen", systemImage: "checklist") { sammlung.offen = true }.help("Lücken und Doppeltes in Tandoor finden, Nährwerte ergänzen (⇧⌘P)") }
        ToolbarItem { Button("Bilder für Tandoor", systemImage: "photo.on.rectangle") { bilder.offen = true }.help("Rezepte in Tandoor ohne Bild finden und mit Bildern versehen (⌘B)") }
        ToolbarItem { zipKnopf }
        ToolbarItem(placement: .primaryAction) { sendeKnopf }
    }

    private var zipKnopf: some View {
        Button("Als ZIP sichern", systemImage: "doc.zipper") { ablage.zipNachEingabe() }
            .disabled(ablage.anzahlRezepte == 0 || ablage.sendet)
            .help(ablage.anzahlRezepte == 0 ? "Noch keine Rezepte" : "Alle fertig gelesenen Rezepte in eine Importdatei schreiben (⌘S)")
    }

    private var sendeKnopf: some View {
        let plan = Sendeplan(ablage.auftraege, .alle)
        return Button { ablage.sendenNachEingabe() } label: {
            Label(ablage.sendet ? sendeFortschritt : plan.beschriftung(offen: ablage.offen), systemImage: "paperplane").labelStyle(.titleAndIcon)
        }
        .disabled(plan.leer || ablage.sendet)
        .help(sendeHilfe(plan))
    }

    private func sendeHilfe(_ plan: Sendeplan) -> String {
        if ablage.sendet { return "Die Rezepte werden gerade gesendet" }
        if plan.leer { return ablage.anzahlRezepte == 0 ? "Noch keine Rezepte" : "Alles ist schon in Tandoor" }
        return "Alle fertigen Rezepte, die noch nicht dort sind, in dein Tandoor importieren (⌘⏎)"
    }

    private var sendeFortschritt: String {
        guard let stand = ablage.sendeStand, stand.gesamt > 1 else { return "Wird gesendet …" }
        return "\(stand.fertig) von \(stand.gesamt) gesendet …"
    }

    private var untertitel: String {
        let anzahl = ablage.anzahlRezepte
        var teile = anzahl == 0 ? [] : [anzahl == 1 ? "1 Rezept" : "\(anzahl) Rezepte"]
        if ablage.pausiert != nil { teile.append("wartet auf LM Studio") }
        else if ablage.offen > 0 { teile.append("noch \(ablage.offen) zu lesen") }
        else if bilder.suchtFuerNeue { teile.append("Bilder werden gesucht") }
        return teile.joined(separator: " · ")
    }
}

/// Alle Wege, auf denen etwas ins Fenster kommt: hineinziehen, einfügen, vom iPhone, Dateiauswahl.
private struct Annahme: ViewModifier {
    @EnvironmentObject var ablage: Ablage
    @Binding var darueber: Bool

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                ablage.annehmen(urls)
                return !urls.isEmpty
            } isTargeted: { darueber = $0 }
            .onPasteCommand(of: Ablage.einfuegbar) { _ in ablage.einfuegen() }
            .importsItemProviders([.pdf, .image]) { ablage.annehmen(anbieter: $0) }
            .fileImporter(isPresented: $ablage.dateienOffen, allowedContentTypes: Ablage.typen, allowsMultipleSelection: true) {
                if case .success(let urls) = $0 { ablage.annehmen(urls) }
            }
    }
}
