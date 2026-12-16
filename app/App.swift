import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static let ablage = Ablage()

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.ablage.annehmen(urls)
    }
    func applicationWillTerminate(_ notification: Notification) { Self.ablage.aufraeumen() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.ablage.offen > 0 || (Self.ablage.ungesichert && Self.ablage.anzahlRezepte > 0) else { return .terminateNow }
        let frage = NSAlert()
        frage.messageText = "Wirklich beenden?"
        frage.informativeText = "Die gelesenen Rezepte sind noch nicht für Tandoor gespeichert und gehen sonst verloren."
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
        }
        .defaultSize(width: 980, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Tandoor verbinden …") { AppDelegate.ablage.zugangOffen = true }.keyboardShortcut(",")
            }
            CommandGroup(after: .newItem) {
                Button("Kochbuch wählen …") { AppDelegate.ablage.kochbuchOffen = true }.keyboardShortcut("k")
                Button("Bilder für Tandoor …") { AppDelegate.ablage.bilder.offen = true }.keyboardShortcut("b")
                Button("Openverse-Konto …") { AppDelegate.ablage.bilder.kontoOffen = true }
                Toggle("Bilder im Netz suchen", isOn: Binding(get: { AppDelegate.ablage.bilder.imNetz }, set: { AppDelegate.ablage.bilder.imNetz = $0 }))
            }
        }
    }
}

struct Hauptfenster: View {
    @EnvironmentObject var ablage: Ablage
    @EnvironmentObject var bilder: BildSucher
    @State private var oeffnen = false
    @State private var darueber = false

    var body: some View {
        NavigationSplitView {
            List(selection: $ablage.auswahl) {
                ForEach(ablage.auftraege) { auftrag in
                    AuftragZeile(auftrag: auftrag)
                        .contextMenu { Button("Entfernen") { ablage.entfernen(auftrag.id) } }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .safeAreaInset(edge: .top) { KochbuchKnopf() }
            .safeAreaInset(edge: .bottom) { OllamaHinweis() }
        } detail: {
            if let i = ablage.auftraege.firstIndex(where: { $0.id == ablage.auswahl }) {
                AuftragAnsicht(auftrag: $ablage.auftraege[i]).id(ablage.auftraege[i].id)
            } else {
                ContentUnavailableView {
                    Label("Rezepte hierher ziehen", systemImage: "square.and.arrow.down")
                } description: {
                    Text("PDFs, Scans oder Fotos")
                } actions: {
                    Button("Dateien auswählen …") { oeffnen = true }.buttonStyle(.borderedProminent)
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
            ToolbarItem { Button("Bilder für Tandoor", systemImage: "photo.on.rectangle") { bilder.offen = true }.help("Rezepte in Tandoor ohne Bild finden und mit Bildern versehen") }
            ToolbarItem {
                Button("Als ZIP sichern", systemImage: "square.and.arrow.down") { ablage.sichern() }
                    .disabled(nichtBereit)
                    .help(nichtBereit ? wartegrund : "Alle Rezepte in eine Importdatei schreiben")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { ablage.senden() } label: {
                    Label(ablage.sendet ? "Wird gesendet …" : "An Tandoor senden", systemImage: "paperplane").labelStyle(.titleAndIcon)
                }
                .disabled(nichtBereit)
                .help(nichtBereit ? wartegrund : "Alle Rezepte direkt in dein Tandoor importieren")
            }
        }
        .navigationSubtitle(untertitel)
        .sheet(isPresented: $ablage.zugangOffen) { ZugangAnsicht() }
        .sheet(isPresented: $ablage.kochbuchOffen) { KochbuchAnsicht() }
        .sheet(isPresented: $bilder.offen) { NachruestAnsicht() }
        .sheet(isPresented: $bilder.kontoOffen) { OpenverseAnsicht() }
        .bildHinweise(bilder)
        .alert(sendeTitel, isPresented: .init(get: { ablage.gesendet != nil }, set: { if !$0 { ablage.gesendet = nil } })) {
            Button("Tandoor öffnen") { if let url = Zugang.gemerkteAdresse { NSWorkspace.shared.open(url) } }
            Button("OK", role: .cancel) {}
        } message: { Text(sendeText) }
        .fileImporter(isPresented: $oeffnen, allowedContentTypes: Ablage.typen, allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { ablage.annehmen(urls) }
        }
        .task { await ablage.ollamaPruefen() }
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
        ablage.sendet ? "Die Rezepte werden gerade gesendet" : ablage.offen > 0 ? "Erst müssen alle Dateien ausgewertet sein"
            : bilder.suchtFuerNeue ? "Erst muss die Bildsuche fertig sein, oder du brichst sie bei den Rezepten ab" : "Noch keine Rezepte"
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
        if let fehler = ergebnis.fehler { teile.append("Tandoor meldet einen Fehler:\n\(fehler)") }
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
                if auftrag.ergebnisse.contains(where: { !$0.hints.isEmpty }) {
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
        case .laeuft: "Wird gelesen …"
        case .fehler: "Nicht verarbeitet"
        case .fertig: auftrag.titel
        }
    }
}

struct OllamaHinweis: View {
    @EnvironmentObject var ablage: Ablage

    var body: some View {
        switch ablage.ollama {
        case .aus:
            VStack(alignment: .leading) {
                Label("Ollama läuft nicht", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("Ollama starten") { ablage.ollamaStarten() }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        case .ohneModell:
            Text("In Ollama fehlt das Modell. Im Terminal ausführen:\nollama pull \(Ablage.modell)")
                .font(.callout).textSelection(.enabled).padding()
        default: EmptyView()
        }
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
                Text("Wird gelesen, das dauert etwa 1 bis 2 Minuten").foregroundStyle(.secondary)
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
                ForEach($auftrag.ergebnisse) { $ergebnis in
                    RezeptFelder(ergebnis: $ergebnis, original: auftrag.kopien) {
                        let id = ergebnis.id
                        if auftrag.ergebnisse.count == 1 { ablage.entfernen(auftrag.id) }
                        else { auftrag.ergebnisse.removeAll { $0.id == id } }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

struct RezeptFelder: View {
    @Binding var ergebnis: Ergebnis
    let original: [URL]
    let entfernen: () -> Void

    var body: some View {
        Section {
            TextField("Name", text: $ergebnis.recipe.name)
            LabeledContent("Portionen") {
                HStack {
                    TextField("Anzahl", value: $ergebnis.recipe.servings, format: .number).frame(width: 60)
                    TextField("Einheit", text: $ergebnis.recipe.servings_text, prompt: Text("z. B. Personen")).frame(width: 160)
                }.labelsHidden()
            }
            LabeledContent("Minuten") {
                HStack {
                    Text("Arbeit").foregroundStyle(.secondary)
                    TextField("Arbeitszeit", value: $ergebnis.recipe.working_time, format: .number).frame(width: 60)
                    Text("Warten").foregroundStyle(.secondary)
                    TextField("Wartezeit", value: $ergebnis.recipe.waiting_time, format: .number).frame(width: 60)
                }.labelsHidden()
            }
            TagFeld(rezept: $ergebnis.recipe, info: ergebnis.tag_info)
            BildFeld(ergebnis: $ergebnis)
        } header: {
            HStack {
                Text(ergebnis.recipe.name).font(.title2.bold())
                Spacer()
                Button("Original ansehen") { original.forEach { NSWorkspace.shared.open($0) } }
                Button("Entfernen", role: .destructive, action: entfernen)
            }
        }
        if !ergebnis.hints.isEmpty {
            Section("Bitte prüfen") {
                ForEach(ergebnis.hints, id: \.self) { hinweis in
                    Label { Text(hinweis) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
        }
        if !ergebnis.recipe.steps.isEmpty {
            // Stehen alle Zutaten im ersten Schritt, bleibt es bei einer einzigen Liste
            if ergebnis.recipe.zutatenGetrennt {
                ForEach(ergebnis.recipe.steps.indices, id: \.self) { schritt in
                    ZutatenAbschnitt(ergebnis: $ergebnis, schritt: schritt, getrennt: true)
                }
            } else {
                ZutatenAbschnitt(ergebnis: $ergebnis, schritt: 0, getrennt: false)
            }
        }
        Section("Zubereitung") {
            ForEach($ergebnis.recipe.steps) { $schritt in
                VStack(alignment: .leading) {
                    if !schritt.name.isEmpty { Text(schritt.name).font(.headline) }
                    TextField("Schritt", text: $schritt.instruction, axis: .vertical).labelsHidden()
                }
            }
        }
    }
}

struct TagFeld: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var rezept: Rezept
    let info: String
    @State private var eigener = ""

    var body: some View {
        LabeledContent("Tags") {
            VStack(alignment: .trailing, spacing: 8) {
                Umbruch {
                    ForEach(rezept.keywords, id: \.name) { tag in
                        HStack(spacing: 4) {
                            Text(tag.name)
                            Button("\(tag.name) entfernen", systemImage: "xmark") { rezept.tagEntfernen(tag.name) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.small)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    }
                }
                HStack {
                    if !ablage.tagAuswahl.isEmpty {
                        Menu("Tag hinzufügen") {
                            ForEach(ablage.tagAuswahl) { gruppe in
                                Menu(gruppe.name) {
                                    ForEach(gruppe.tags.filter { tag in !rezept.keywords.contains { $0.name == tag } }, id: \.self) { tag in
                                        Button(tag) { rezept.tagHinzufuegen(tag) }
                                    }
                                }
                            }
                        }.fixedSize()
                    }
                    TextField("Eigener Tag", text: $eigener, prompt: Text("Eigener Tag"))
                        .labelsHidden().frame(width: 130)
                        .onSubmit {
                            rezept.tagHinzufuegen(eigener)
                            eigener = ""
                        }
                }
                if !info.isEmpty {
                    Text(info).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

/// Ordnet die Tags nebeneinander an und bricht in die nächste Zeile um, rechtsbündig wie die übrigen Felder.
struct Umbruch: Layout {
    var abstand: CGFloat = 6

    private func zeilen(_ subviews: Subviews, breite: CGFloat) -> [(inhalt: [(LayoutSubview, CGSize)], breite: CGFloat, hoehe: CGFloat)] {
        var ergebnis: [(inhalt: [(LayoutSubview, CGSize)], breite: CGFloat, hoehe: CGFloat)] = []
        for ansicht in subviews {
            let groesse = ansicht.sizeThatFits(.unspecified)
            if let letzte = ergebnis.last, letzte.breite + abstand + groesse.width <= breite {
                let i = ergebnis.count - 1
                ergebnis[i].inhalt.append((ansicht, groesse))
                ergebnis[i].breite += abstand + groesse.width
                ergebnis[i].hoehe = max(letzte.hoehe, groesse.height)
            } else {
                ergebnis.append(([(ansicht, groesse)], groesse.width, groesse.height))
            }
        }
        return ergebnis
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let alle = zeilen(subviews, breite: proposal.width ?? .infinity)
        return CGSize(width: alle.map(\.breite).max() ?? 0,
                      height: alle.map(\.hoehe).reduce(0, +) + abstand * CGFloat(max(0, alle.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for zeile in zeilen(subviews, breite: bounds.width) {
            var x = bounds.maxX - zeile.breite
            for (ansicht, groesse) in zeile.inhalt {
                ansicht.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(groesse))
                x += groesse.width + abstand
            }
            y += zeile.hoehe + abstand
        }
    }
}

/// Die Zutaten eines Schritts. Mit mehreren Schritten gibt es je Schritt einen Abschnitt, auf den man Zutaten ziehen kann.
struct ZutatenAbschnitt: View {
    @Binding var ergebnis: Ergebnis
    let schritt: Int
    let getrennt: Bool

    var body: some View {
        if ergebnis.recipe.steps.indices.contains(schritt) {
            Section {
                ForEach($ergebnis.recipe.steps[schritt].ingredients) { $zutat in
                    let liste = ergebnis.recipe.steps[schritt].ingredients
                    let i = liste.firstIndex { $0.id == zutat.id } ?? 0
                    let id = zutat.id
                    ZutatZeile(zutat: $zutat, aktuell: schritt, schritte: schritte,
                               kannHoch: i > 0, kannRunter: i < liste.count - 1,
                               verschieben: { ergebnis.recipe.zutatVerschieben(id, nach: $0) },
                               ruecken: { ergebnis.recipe.zutatRuecken(id, um: $0) },
                               entfernen: { ergebnis.recipe.steps[schritt].ingredients.removeAll { $0.id == id } })
                }
                Button("Zutat hinzufügen", systemImage: "plus") { ergebnis.recipe.zutatAnlegen(in: schritt) }
                    .buttonStyle(.borderless)
            } header: {
                Text(getrennt ? "Zutaten · \(ergebnis.recipe.schrittTitel(schritt))" : "Zutaten")
            }
            .dropDestination(for: ZutatZiehen.self) { zuege, _ in
                guard let zug = zuege.first, ergebnis.recipe.schrittVon(zutat: zug.id) != schritt else { return false }
                ergebnis.recipe.zutatVerschieben(zug.id, nach: schritt)
                return true
            }
        }
    }

    private var schritte: [String] {
        (ergebnis.recipe.steps.indices).map { ergebnis.recipe.schrittTitel($0) }
    }
}

/// Eine Zutat beim Ziehen von einem Schritt in einen anderen. Gezogen wird nur ihre Kennung.
struct ZutatZiehen: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}

struct ZutatZeile: View {
    @Binding var zutat: Zutat
    let aktuell: Int
    let schritte: [String]
    let kannHoch: Bool
    let kannRunter: Bool
    let verschieben: (Int) -> Void
    let ruecken: (Int) -> Void
    let entfernen: () -> Void
    @State private var menge = ""

    var body: some View {
        HStack {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .help("Ziehen, um die Zutat in einen anderen Schritt zu legen")
                .draggable(ZutatZiehen(id: zutat.id))
            if zutat.is_header {
                TextField("Überschrift", text: $zutat.note).font(.headline)
            } else {
                TextField("Menge", text: $menge, prompt: Text("Menge"))
                    .frame(width: 60)
                    .onAppear { menge = zutat.mengeText }
                    .onChange(of: menge) { zutat.mengeText = menge }
                TextField("Einheit", text: $zutat.einheitText, prompt: Text("Einheit")).frame(width: 100)
                TextField("Zutat", text: $zutat.nameText, prompt: Text("Zutat"))
                TextField("Notiz", text: $zutat.note, prompt: Text("Notiz")).foregroundStyle(.secondary)
            }
            Menu {
                Button("Nach oben", systemImage: "arrow.up") { ruecken(-1) }.disabled(!kannHoch)
                Button("Nach unten", systemImage: "arrow.down") { ruecken(1) }.disabled(!kannRunter)
                if schritte.count > 1 {
                    Divider()
                    Menu("In anderen Schritt") {
                        ForEach(schritte.indices.filter { $0 != aktuell }, id: \.self) { s in
                            Button(schritte[s]) { verschieben(s) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Verschieben und sortieren")
            Button("Zutat entfernen", systemImage: "minus.circle", action: entfernen)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .labelsHidden()
        .multilineTextAlignment(.leading)
    }
}
