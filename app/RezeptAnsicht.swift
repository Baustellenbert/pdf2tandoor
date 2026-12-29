import SwiftUI

/// Ein gelesenes Rezept: erst, was der Nutzer wissen muss, dann alle Felder zum Ändern.
struct RezeptFelder: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var ergebnis: Ergebnis
    let auftrag: Auftrag

    var body: some View {
        let vorhandene = ablage.vorhandene(ergebnis)
        RezeptKopf(ergebnis: ergebnis, auftrag: auftrag)
        if !ergebnis.inTandoor { PruefAbschnitt(ergebnis: $ergebnis) }
        if !vorhandene.isEmpty { VorhandeneAbschnitt(rezepte: vorhandene) }
        Group {
            angaben
            ZutatenTeil(ergebnis: $ergebnis)
            zubereitung
        }
        .disabled(ergebnis.inTandoor || ablage.sendet)      // was sich beim Senden noch ändert, käme nicht an
        BerichtigtAbschnitt(texte: ergebnis.berichtigt ?? [])
    }

    private var angaben: some View {
        Section("Angaben") {
            TextField("Name", text: $ergebnis.recipe.name)
                .task(id: ergebnis.recipe.name) {
                    try? await Task.sleep(for: .seconds(1))     // erst zu Ende tippen lassen
                    if !Task.isCancelled { await ablage.vorhandeneSuchen([ergebnis]) }
                }
            TextField("Beschreibung", text: $ergebnis.recipe.description, prompt: Text("Ein paar Worte zum Rezept"), axis: .vertical)
                .lineLimit(1...8).multilineTextAlignment(.leading)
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
            SchlagwortFeld(rezept: $ergebnis.recipe, info: ergebnis.tag_info)
            BildFeld(ergebnis: $ergebnis)
        }
    }

    private var zubereitung: some View {
        Section("Zubereitung") {
            ForEach(ergebnis.recipe.steps) { schritt in
                VStack(alignment: .leading) {
                    if !schritt.name.isEmpty { Text(schritt.name).font(.headline) }
                    TextField("Schritt", text: $ergebnis.recipe.steps.element(schritt).instruction, axis: .vertical).labelsHidden()
                }
            }
        }
    }
}

/// Name, die Knöpfe für dieses eine Rezept und ob es schon in Tandoor ist.
private struct RezeptKopf: View {
    @EnvironmentObject var ablage: Ablage
    let ergebnis: Ergebnis
    let auftrag: Auftrag

    var body: some View {
        Section {
            Text(ergebnis.recipe.name.isEmpty ? "Unbenanntes Rezept" : ergebnis.recipe.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if ergebnis.inTandoor { inTandoor }
            if ergebnis.uebersprungen { HinweisText("Übersprungen, den Namen gibt es schon in Tandoor. Mit einem anderen Namen lässt es sich senden.") }
            HStack {
                if !Sendeplan([auftrag], .rezept(ergebnis.id)).leer {
                    Button("Dieses senden") { ablage.sendenNachEingabe(.rezept(ergebnis.id)) }.help("Nur dieses Rezept an Tandoor senden")
                }
                if auftrag.gesendet {
                    Button("Noch einmal senden") { ablage.erneutSenden(auftrag.id) }
                        .help("Falls es in Tandoor gelöscht ist: Danach lässt es sich wieder ändern und senden")
                }
                OriginalKnopf(originale: ablage.vorlage(auftrag))
                Spacer()
                Button("Entfernen", role: .destructive) { ablage.rezeptEntfernen(ergebnis.id) }.help("Aus der Liste nehmen, mit ⌘Z kommt es zurück")
            }
            .disabled(ablage.sendet)
        }
    }

    private var inTandoor: some View {
        HStack(alignment: .firstTextBaseline) {
            HinweisText("Schon in Tandoor. Änderungen hier kommen dort nicht mehr an.", art: .erfolg)
            Spacer()
            if let tandoor = Zugang.gemerkteAdresse, let adresse = ergebnis.versand?.adresse(in: tandoor) {
                Link("In Tandoor öffnen", destination: adresse)
            }
        }
    }
}
