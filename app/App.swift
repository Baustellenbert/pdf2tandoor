import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static let ablage = Ablage()

    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.servicesProvider = self }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.ablage.annehmen(urls)
    }
    /// Menü „Dienste“ in jeder App, siehe NSServices in Info.plist.
    @MainActor @objc func rezeptLesen(_ inhalt: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        Self.ablage.linkAnnehmen(inhalt.string(forType: .URL) ?? inhalt.string(forType: .string) ?? "")
    }
    func applicationWillTerminate(_ notification: Notification) { Self.ablage.aufraeumen() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Die Liste steht nach dem nächsten Start wieder da, Angefangenes liest die App dann neu
        guard !Self.ablage.listeSichern(), !Self.ablage.auftraege.isEmpty else { return .terminateNow }
        let frage = NSAlert()
        frage.messageText = "Wirklich beenden?"
        frage.informativeText = "Die Liste lässt sich nicht sichern. Die gelesenen Rezepte gehen sonst verloren."
        frage.addButton(withTitle: "Abbrechen")
        frage.addButton(withTitle: "Trotzdem beenden")
        return frage.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

@main
struct Rezept2TandoorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Rezept2Tandoor", id: "haupt") {
            Hauptfenster().environmentObject(AppDelegate.ablage)
                .environmentObject(AppDelegate.ablage.bilder).environmentObject(AppDelegate.ablage.nachruesten)
                .environmentObject(AppDelegate.ablage.sammlung)
        }
        .defaultSize(width: 980, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Tandoor verbinden …") { AppDelegate.ablage.zugangOffen = true }.keyboardShortcut(",")
            }
            CommandGroup(after: .newItem) {
                Button("Links hinzufügen …") { AppDelegate.ablage.linkOffen = true }.keyboardShortcut("l")
                Button("Kochbuch wählen …") { AppDelegate.ablage.kochbuchOffen = true }.keyboardShortcut("k")
                Button("Gesendete aus der Liste entfernen") { AppDelegate.ablage.gesendeteEntfernen() }
                Button("Bilder für Tandoor …") { AppDelegate.ablage.bilder.offen = true }.keyboardShortcut("b")
                Button("Rezepte in Tandoor prüfen …") { AppDelegate.ablage.sammlung.offen = true }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Openverse-Konto …") { AppDelegate.ablage.bilder.kontoOffen = true }
                Toggle("Bilder im Netz suchen", isOn: Binding(get: { AppDelegate.ablage.bilder.imNetz }, set: { AppDelegate.ablage.bilder.imNetz = $0 }))
            }
        }
    }
}

struct Hauptfenster: View {
    @EnvironmentObject var ablage: Ablage
    @EnvironmentObject var bilder: BildSucher
    @EnvironmentObject var sammlung: Sammlung
    @State private var oeffnen = false
    @State private var darueber = false

    var body: some View {
        NavigationSplitView {
            List(selection: $ablage.auswahl) {
                ForEach(ablage.auftraege) { auftrag in
                    AuftragZeile(auftrag: auftrag, schonDa: auftrag.ergebnisse.contains { !ablage.vorhandene($0).isEmpty })
                        .contextMenu {
                            if auftrag.gesendet { Button("Noch einmal senden") { ablage.erneutSenden(auftrag.id) }.disabled(ablage.sendet) }
                            Button("Entfernen") { ablage.entfernen(auftrag.id) }
                        }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .safeAreaInset(edge: .top) { KochbuchKnopf() }
            .safeAreaInset(edge: .bottom) { ModellLeiste() }
        } detail: {
            if let i = ablage.auftraege.firstIndex(where: { $0.id == ablage.auswahl }) {
                AuftragAnsicht(auftrag: $ablage.auftraege[i]).id(ablage.auftraege[i].id)
            } else {
                ContentUnavailableView {
                    Label("Rezepte hierher ziehen", systemImage: "square.and.arrow.down")
                } description: {
                    Text("PDFs, Scans, Fotos oder Links zu Reels, Shorts, TikToks und Rezeptseiten")
                } actions: {
                    Button("Dateien auswählen …") { oeffnen = true }.buttonStyle(.borderedProminent)
                    Button("Links hinzufügen …") { ablage.linkOffen = true }
                }
            }
        }
        .overlay {
            if darueber {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 4).padding(4).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            ablage.annehmen(urls)
            return !urls.isEmpty
        } isTargeted: { darueber = $0 }
        .toolbar {
            ToolbarItem { Button("Hinzufügen", systemImage: "plus") { oeffnen = true }.help("PDFs oder Bilder hinzufügen") }
            ToolbarItem { Button("Links hinzufügen", systemImage: "link") { ablage.linkOffen = true }.help("Reels, Shorts, TikToks oder Rezeptseiten lesen") }
            ToolbarItem { Button("Rezepte in Tandoor prüfen", systemImage: "checklist") { sammlung.offen = true }.help("Lücken und Doppeltes in Tandoor finden, Nährwerte ergänzen") }
            ToolbarItem { Button("Bilder für Tandoor", systemImage: "photo.on.rectangle") { bilder.offen = true }.help("Rezepte in Tandoor ohne Bild finden und mit Bildern versehen") }
            ToolbarItem {
                Button("Als ZIP sichern", systemImage: "square.and.arrow.down") { ablage.sichern() }
                    .disabled(nichtBereit)
                    .help(nichtBereit ? wartegrund : "Alle Rezepte in eine Importdatei schreiben")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { ablage.senden() } label: {
                    Label(ablage.sendet ? sendeFortschritt : "An Tandoor senden", systemImage: "paperplane").labelStyle(.titleAndIcon)
                }
                .disabled(nichtBereit)
                .help(nichtBereit ? wartegrund : "Alle Rezepte, die noch nicht dort sind, in dein Tandoor importieren")
            }
        }
        .navigationSubtitle(untertitel)
        .sheet(isPresented: $ablage.zugangOffen) { ZugangAnsicht() }
        .sheet(isPresented: $ablage.linkOffen) { LinkAnsicht() }
        .sheet(isPresented: $ablage.kochbuchOffen) { KochbuchAnsicht() }
        .sheet(isPresented: $bilder.offen) { NachruestAnsicht() }
        .sheet(isPresented: $bilder.kontoOffen) { OpenverseAnsicht() }
        .sheet(isPresented: $sammlung.offen) { SammlungAnsicht() }
        .confirmationDialog("Gibt es schon in Tandoor?", isPresented: .init(get: { ablage.doppeltFrage != nil }, set: { if !$0 { ablage.doppeltFrage = nil } })) {
            Button("Trotzdem senden") { ablage.senden(auchDoppelte: true) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Zu diesen Rezepten gibt es dort etwas mit gleichem oder ähnlichem Namen: \((ablage.doppeltFrage ?? []).joined(separator: ", ")). Das vorhandene steht oben beim jeweiligen Rezept.")
        }
        .sheet(item: .init(get: { ablage.seitenFragen.first }, set: { _ in })) { SeitenAnsicht(frage: $0).interactiveDismissDisabled() }
        .bildHinweise(bilder)
        .alert(sendeTitel, isPresented: .init(get: { ablage.gesendet != nil }, set: { if !$0 { ablage.gesendet = nil } })) {
            Button("Tandoor öffnen") { if let url = Zugang.gemerkteAdresse { NSWorkspace.shared.open(url) } }
            Button("OK", role: .cancel) {}
        } message: { Text(sendeText) }
        .fileImporter(isPresented: $oeffnen, allowedContentTypes: Ablage.typen, allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { ablage.annehmen(urls) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await ablage.modellPruefen() }       // in LM Studio kann ein Modell dazugekommen sein
        }
        .task {
            await ablage.modellPruefen()
            ablage.fortsetzen()
        }
        .confirmationDialog("Gehören die \(ablage.bilderFrage?.count ?? 0) Bilder zu einem Rezept?",
                            isPresented: .init(get: { ablage.bilderFrage != nil }, set: { if !$0 { ablage.bilderFrage = nil } })) {
            Button("Jedes Bild ist ein Rezept") { ablage.bilderUebernehmen(zusammen: false) }
            Button("Alle zusammen sind eins") { ablage.bilderUebernehmen(zusammen: true) }
            Button("Abbrechen", role: .cancel) { ablage.bilderFrage = nil }
        }
        .alert("Hinweis", isPresented: .init(get: { ablage.meldung != nil }, set: { if !$0 { ablage.meldung = nil } })) {
            Button("OK") {}
        } message: { Text(ablage.meldung ?? "") }
        .alert("Importdatei gespeichert", isPresented: .init(get: { ablage.gesichert != nil }, set: { if !$0 { ablage.gesichert = nil } })) {
            Button("Im Finder zeigen") { [url = ablage.gesichert] in
                if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("In Tandoor auf „Importieren“ gehen, erst „App“, dann „Tandoor“ wählen und das ZIP hochladen, ohne es zu entpacken.\(schlagwortText)")
        }
    }

    private var nichtBereit: Bool { ablage.anzahlRezepte == 0 || ablage.offen > 0 || ablage.sendet || bilder.suchtFuerNeue }
    private var wartegrund: String {
        ablage.sendet ? "Die Rezepte werden gerade gesendet" : ablage.offen > 0 ? "Erst muss alles ausgewertet sein"
            : bilder.suchtFuerNeue ? "Erst muss die Bildsuche fertig sein, oder du brichst sie bei den Rezepten ab" : "Noch keine Rezepte"
    }

    private var sendeFortschritt: String {
        guard let stand = ablage.sendeStand, stand.gesamt > 1 else { return "Wird gesendet …" }
        return "\(stand.fertig) von \(stand.gesamt) gesendet …"
    }

    private var sendeTitel: String {
        switch ablage.gesendet?.neu ?? 0 {
        case 0: ablage.gesendet?.kochbuecher.contains { $0.dazu > 0 } == true ? "Kochbuch ergänzt" : "Nichts importiert"
        case 1: "1 Rezept importiert"
        case let anzahl: "\(anzahl) Rezepte importiert"
        }
    }
    private var sendeText: String {
        guard let ergebnis = ablage.gesendet else { return "" }
        var teile: [String] = []
        if !ergebnis.vorhanden.isEmpty {
            teile.append("In Tandoor gibt es schon Rezepte mit diesem Namen, sie wurden übersprungen: \(ergebnis.vorhanden.joined(separator: ", "))")
        }
        if let fehler = ergebnis.fehler { teile.append("Nicht alles hat geklappt:\n\(fehler)") }
        teile += ergebnis.kochbuecher.map(buchText)
        return teile.joined(separator: "\n\n")
    }
    private func buchText(_ stand: Einsortiert) -> String {
        var zahlen: [String] = []
        if stand.dazu > 0 { zahlen.append("\(stand.dazu) Rezept\(stand.dazu == 1 ? "" : "e") einsortiert") }
        if stand.schonDrin > 0 { zahlen.append("\(stand.schonDrin) \(stand.schonDrin == 1 ? "war" : "waren") schon drin") }
        var text = zahlen.isEmpty ? "" : "Kochbuch „\(stand.buch.name)“\(stand.angelegt ? " (neu angelegt)" : ""): \(zahlen.joined(separator: ", "))."
        if !stand.offen.isEmpty {
            text += (text.isEmpty ? "" : "\n") + "Nicht ins Kochbuch „\(stand.buch.name)“ gelegt: \(stand.offen.joined(separator: ", "))."
        }
        if let fehler = stand.fehler {
            text += "\n\(fehler)\nDie Rezepte selbst sind in Tandoor. Sende sie einfach noch einmal, dann holt die App nur das Einsortieren nach."
        }
        return text
    }
    private var schlagwortText: String {
        let woerter = Set(ablage.auftraege.filter { !$0.ergebnisse.isEmpty }.compactMap { $0.kochbuch?.schlagwort }).sorted()
        return woerter.isEmpty ? "" : "\n\nDas ZIP-Format kennt keine Kochbücher. Die Rezepte tragen stattdessen das Schlagwort \(woerter.map { "„\($0)“" }.joined(separator: " oder "))."
    }

    private var untertitel: String {
        if ablage.offen > 0 { return "Noch \(ablage.offen) in Arbeit, etwa 1 bis 2 Minuten pro Rezept" }
        if bilder.suchtFuerNeue { return "\(ablage.anzahlRezepte) Rezept\(ablage.anzahlRezepte == 1 ? "" : "e") · Bilder werden gesucht" }
        return ablage.anzahlRezepte == 0 ? "" : "\(ablage.anzahlRezepte) Rezept\(ablage.anzahlRezepte == 1 ? "" : "e")"
    }
}

struct AuftragZeile: View {
    let auftrag: Auftrag
    let schonDa: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(auftrag.ergebnisse.isEmpty ? auftrag.titel : auftrag.ergebnisse.map(\.recipe.name).joined(separator: ", "))
                    .lineLimit(1)
                Text(untertitel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let buch = auftrag.kochbuch {
                    Label(buch.name, systemImage: "book.closed").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            switch auftrag.stand {
            case .wartet: Image(systemName: "clock").foregroundStyle(.secondary)
            case .laeuft: ProgressView().controlSize(.small)
            case .fehler: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            case .fertig:
                if auftrag.erledigt {
                    Image(systemName: "paperplane.circle.fill").foregroundStyle(.green)
                } else if schonDa {
                    Image(systemName: "doc.on.doc.fill").foregroundStyle(.orange).help("Gibt es wohl schon in Tandoor")
                } else if auftrag.ergebnisse.contains(where: { !$0.hints.isEmpty }) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
        }
    }

    private var untertitel: String {
        switch auftrag.stand {
        case .wartet: "Wartet"
        case .laeuft: auftrag.fortschritt ?? "Wird gelesen …"
        case .fehler: "Nicht verarbeitet"
        case .fertig: auftrag.ergebnisse.contains(where: \.mussGesendetWerden) ? auftrag.titel : "In Tandoor · \(auftrag.titel)"
        }
    }
}

/// Fragt bei langen PDFs, welche Seiten gelesen werden sollen.
struct SeitenAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    let frage: SeitenFrage
    @State private var eingabe = ""

    private var auswahl: String? { SeitenFrage.auswahl(eingabe, anzahl: frage.anzahl) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welche Seiten lesen?").font(.title2.bold())
            Text("„\(frage.datei.lastPathComponent)“ hat \(frage.anzahl) Seiten. Pro Rezept dauert das Lesen etwa 1 bis 2 Minuten, ein ganzes Kochbuch also Stunden.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Seiten", text: $eingabe, prompt: Text("z. B. 12-15, 20")).labelsHidden()
            Text(eingabe.isEmpty || auswahl != nil ? "Gemeint ist die Seite in der PDF, nicht die gedruckte Seitenzahl." : "Bitte Seiten von 1 bis \(frage.anzahl) angeben, z. B. 12-15, 20.")
                .font(.caption).foregroundStyle(eingabe.isEmpty || auswahl != nil ? Color.secondary : Color.orange)
            HStack {
                Button("Alle Seiten lesen") { ablage.seitenBeantwortet(frage, seiten: nil) }
                Spacer()
                Button("Abbrechen") { ablage.seitenFragen.removeAll { $0 == frage } }.keyboardShortcut(.cancelAction)
                Button("Lesen") { ablage.seitenBeantwortet(frage, seiten: auswahl) }
                    .keyboardShortcut(.defaultAction).disabled(auswahl == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

struct AuftragAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var auftrag: Auftrag

    var body: some View {
        switch auftrag.stand {
        case .wartet:
            ContentUnavailableView(auftrag.titel, systemImage: "clock", description: Text("Kommt gleich dran"))
        case .laeuft:
            VStack(spacing: 12) {
                ProgressView()
                Text(auftrag.titel).font(.headline)
                Text(auftrag.fortschritt ?? "Wird gelesen").foregroundStyle(.secondary)
                Text("Das dauert etwa 1 bis 3 Minuten").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .fehler(let text):
            ContentUnavailableView {
                Label(auftrag.titel, systemImage: "xmark.octagon")
            } description: { Text(text) } actions: {
                Button("Erneut versuchen") { ablage.wiederholen(auftrag.id) }
                Button("Entfernen") { ablage.entfernen(auftrag.id) }
            }
        case .fertig:
            Form {
                Section { anderesModell }
                ForEach($auftrag.ergebnisse) { $ergebnis in
                    RezeptFelder(ergebnis: $ergebnis, original: auftrag.originale) {
                        let id = ergebnis.id
                        if auftrag.ergebnisse.count == 1 { ablage.entfernen(auftrag.id) }
                        else { auftrag.ergebnisse.removeAll { $0.id == id } }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private var anderesModell: some View {
        LabeledContent(auftrag.ergebnisse.first?.modell.map { "Gelesen mit \(name($0))" } ?? "Gelesen") {
            HStack {
                if let andere = auftrag.vorher.first {
                    Button(andere.modell.map { "Zur Fassung von \(name($0))" } ?? "Zur anderen Fassung") { auftrag.tauschen() }
                }
                Menu("Mit anderem Modell lesen") {
                    ForEach(ablage.modelle.filter { $0.geeignet && $0.schluessel != auftrag.ergebnisse.first?.modell }) { modell in
                        Button(modell.zusatz.isEmpty ? modell.name : "\(modell.name) (\(modell.zusatz))") { ablage.neuLesen(auftrag.id, mit: modell.schluessel) }
                    }
                }
                .fixedSize()
                .help("Die bisherige Fassung bleibt, du kannst danach zwischen beiden wechseln")
            }
            .disabled(ablage.sendet)
        }
    }

    private func name(_ schluessel: String) -> String { ablage.modelle.first { $0.schluessel == schluessel }?.name ?? schluessel }
}
