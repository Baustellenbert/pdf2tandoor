// Prüft, was die App aus den Antworten der Engine zu Rezepten in Tandoor macht: Nährwerte je 100 g, Mehrzahl, Zusammenführen, Prüfliste.
// Ausführen (aus dem Ordner app):
//   xcrun swiftc -swift-version 5 -o "$TMPDIR/naehrwerte-test" TandoorDaten.swift tests/naehrwerte/main.swift
//   "$TMPDIR/naehrwerte-test"
import Foundation

var fehler = 0
var pruefungen = 0

func pruefe(_ bedingung: Bool, _ beschreibung: String, line: Int = #line) {
    pruefungen += 1
    if !bedingung {
        fehler += 1
        print("FEHLER (Zeile \(line)): \(beschreibung)")
    }
}

func lies<T: Decodable>(_ typ: T.Type = T.self, _ json: String) throws -> T { try JSONDecoder().decode(typ, from: Data(json.utf8)) }

func json(_ wert: some Encodable) throws -> NSDictionary { try JSONSerialization.jsonObject(with: JSONEncoder().encode(wert)) as! NSDictionary }

// 1. Angaben je Stück auf 100 g umrechnen
do {
    var vorschlag = try lies(NaehrwertVorschlag.self, """
    {"rezept": {"id": 1, "name": "x"}, "neue_arten": [], "zutaten": [], "gewichte": [], "teilweise": [], "werte": [], "grenze": "Genug für heute",
     "umrechnungen": [{"food": 7, "name": "Zwiebel", "menge": 1, "einheit": "Stück", "gramm": 80, "geschaetzt": true, "werte": [{"name": "Preis", "einheit": "€", "vorher": 0.3}]},
                      {"food": 8, "name": "Mehl", "menge": 2, "einheit": "kg", "gramm": 1000, "geschaetzt": false, "werte": [{"name": "Preis", "einheit": "€", "vorher": 1.8}]},
                      {"food": 9, "name": "Hefe", "menge": 1, "einheit": "Päckchen", "gramm": null, "geschaetzt": true, "werte": [{"name": "Kalorien", "einheit": "kcal", "vorher": 20}]}]}
    """)
    pruefe(vorschlag.grenze == "Genug für heute" && !vorschlag.leer, "Grenze der Datenbank, und nur Umrechnungen sind auch etwas")
    var alle = vorschlag.umrechnungen!
    let preis = alle[0].werte[0]
    pruefe(alle[0].text(preis) == "Zwiebel: 0,30 € je Stück → 0,38 € je 100 g (1 Stück = 80 g)", alle[0].text(preis))
    pruefe(alle[1].text(alle[1].werte[0]) == "Mehl: 1,80 € je 2 kg → 0,09 € je 100 g (1 kg = 1000 g)", alle[1].text(alle[1].werte[0]))
    pruefe(alle[2].nachher(alle[2].werte[0]) == nil && alle[2].text(alle[2].werte[0]) == "Hefe: 20 kcal je Päckchen, ohne Gewicht nicht umzurechnen", "Ohne Gewicht")
    alle[0].gramm = 100
    pruefe(alle[0].nachherText(preis) == "0,30 € je 100 g", "Neues Gewicht gilt sofort")

    pruefe(vorschlag.auftrag(rezept: 1).leer, "Unbestätigt wird nichts umgerechnet")
    vorschlag.umrechnungen![0].bestaetigt = true
    vorschlag.umrechnungen![0].gramm = 90
    vorschlag.umrechnungen![2].bestaetigt = true
    let auftrag = vorschlag.auftrag(rezept: 1)
    pruefe(auftrag.umrechnungen == [.init(food: 7, gramm: 90, einheit: "Stück")], "Nur Bestätigtes mit Gewicht: \(auftrag)")
    pruefe(try json(auftrag) == ["id": 1, "zutaten": [], "gewichte": [], "umrechnungen": [["food": 7, "gramm": 90, "einheit": "Stück"]]] as NSDictionary, "Auftrag für die Engine")
    vorschlag.umrechnungen![0].gramm = nil
    vorschlag.umrechnungen![0].gramm = 5
    pruefe(vorschlag.auftrag(rezept: 1).leer, "Wer das Gewicht löscht, muss neu bestätigen")
}

// 2. Zahlen lesen und schreiben
do {
    for (eingabe, soll) in [("80", 80), ("1,03", 1.03), ("1.03", 1.03), ("1.500", 1500), ("1.500,5", 1500.5), ("0.500", 0.5), (" 12 ", 12),
                            ("", nil), ("0", nil), ("-3", nil), ("nan", nil), ("viel", nil)] as [(String, Double?)] {
        pruefe(Zahl.lesen(eingabe) == soll, "Eingabe „\(eingabe)“: \(String(describing: Zahl.lesen(eingabe)))")
    }
    for (zahl, einheit, soll) in [(0.3, "€", "0,30 €"), (0.0042, "€", "0,0042 €"), (52, "kcal", "52 kcal"), (1.126, "g", "1,13 g"), (0.004, "g", "0,004 g"), (3, "", "3")] {
        pruefe(Zahl.text(zahl, einheit) == soll, "\(soll) statt \(Zahl.text(zahl, einheit))")
    }
}

// 3. Mehrzahl und Zusammenführen
do {
    var namen = try lies(Namen.self, """
    {"mehrzahl": [{"art": "zutat", "id": 3, "name": "Zwiebel", "plural": "Zwiebeln"}, {"art": "einheit", "id": 3, "name": "Dose", "plural": " Dosen "},
                  {"art": "zutat", "id": 5, "name": "Reis", "plural": ""}],
     "zusammen": [{"art": "zutat", "ziel": {"id": 3, "name": "Zwiebel"}, "weg": {"id": 9, "name": "Zwiebeln"}, "plural": "Zwiebeln"},
                  {"art": "zutat", "ziel": {"id": 3, "name": "Zwiebel"}, "weg": {"id": 11, "name": "zwiebel"}, "plural": null},
                  {"art": "zutat", "ziel": {"id": 9, "name": "Zwiebeln"}, "weg": {"id": 11, "name": "zwiebel"}, "plural": null},
                  {"art": "einheit", "ziel": {"id": 9, "name": "EL"}, "weg": {"id": 2, "name": "Esslöffel"}, "plural": "EL"}]}
    """)
    pruefe(Set(namen.mehrzahl.map(\.id)).count == 3 && Set(namen.zusammen.map(\.id)).count == 4, "Zutat 3 und Einheit 3 sind verschieden")
    pruefe(namen.gewaehlte.isEmpty, "Nichts ist von selbst angehakt")
    for i in namen.mehrzahl.indices { namen.mehrzahl[i].gewaehlt = true }
    pruefe(namen.gewaehlte.map(\.name) == ["Zwiebel", "Dose"], "Ohne Mehrzahl gibt es nichts einzutragen")
    pruefe(try json(namen.mehrzahl[1].auftrag) == ["art": "einheit", "id": 3, "name": "Dose", "plural": "Dosen"] as NSDictionary, "Auftrag Mehrzahl")
    let paar = namen.zusammen[0]
    pruefe(try json(paar.auftrag) == ["art": "zutat", "ziel": 3, "weg": 9, "ziel_name": "Zwiebel", "weg_name": "Zwiebeln", "plural": "Zwiebeln"] as NSDictionary, "Auftrag Zusammenführen")
    namen.zusammengefuehrt(paar)
    pruefe(namen.zusammen.map(\.id) == ["zutat-3-11", "einheit-9-2"], "Der verschwundene Eintrag steht in keinem Paar mehr: \(namen.zusammen.map(\.id))")
    pruefe(namen.mehrzahl.map(\.id) == ["einheit-3", "zutat-5"], "Die Mehrzahl von „Zwiebel“ ist erledigt")

    // Bleibt „Eier“ wegen seiner Nährwerte, heißt es danach „Ei“. Das nächste Paar muss den neuen Namen nennen
    var eier = try lies(Namen.self, """
    {"mehrzahl": [], "hinweise": ["Etwas ist zu klären"], "zusammen": [
      {"art": "zutat", "ziel": {"id": 1, "name": "Eier"}, "weg": {"id": 2, "name": "Ei"}, "plural": "Eier", "name": "Ei", "hinweis": null},
      {"art": "zutat", "ziel": {"id": 1, "name": "Eier"}, "weg": {"id": 3, "name": "ei"}, "plural": "Eier", "name": "Ei", "hinweis": "Die Angaben entfallen"}]}
    """)
    eier.zusammengefuehrt(eier.zusammen[0])
    pruefe(eier.zusammen.map(\.auftrag.ziel_name) == ["Ei"] && eier.zusammen[0].hinweis == "Die Angaben entfallen", "Neuer Name im nächsten Paar")
    eier.zusammengefuehrt(eier.zusammen[0])
    pruefe(!eier.leer, "Hinweise bleiben sichtbar")

    var pruefung = Pruefung(anzahl: 1, rezepte: [], zutaten: [["Zwiebel", "Zwiebeln"], ["Ei", "Eier", "eier"]], einheiten: [["Zwiebel", "Zwiebeln"]])
    pruefung.entfernen(paar)
    pruefe(pruefung.zutaten == [["Ei", "Eier", "eier"]] && pruefung.einheiten.count == 1, "Eine Schreibweise weniger")
}

// 4. Prüfliste: Wichtiges zuerst, Zeile nach dem Eintragen auffrischen
do {
    var pruefung = try lies(Pruefung.self, """
    {"anzahl": 3, "zutaten": [], "einheiten": [], "rezepte": [
      {"id": 1, "name": "Suppe", "funde": [{"art": "doppelt", "text": "d"}, {"art": "bild", "text": "b"}, {"art": "menge", "text": "m1"}, {"art": "menge", "text": "m2"}, {"art": "neu", "text": "n"}]},
      {"id": 2, "name": "Brot", "funde": [{"art": "bild", "text": "b"}, {"art": "naehrwerte", "text": "w"}]}]}
    """)
    pruefe(pruefung.arten.map(\.art) == ["menge", "doppelt", "naehrwerte", "bild", "neu"], "Reihenfolge: \(pruefung.arten)")
    pruefe(pruefung.arten.map(\.anzahl) == [1, 1, 1, 2, 1], "Gezählt werden Rezepte, nicht Funde")
    pruefe(!pruefung.ordentlich && Pruefung(anzahl: 3, rezepte: [], zutaten: [], einheiten: []).ordentlich, "Nichts gefunden heißt ordentlich")
    let neu = try lies(VorhandenesRezept.self, """
    {"id": 1, "name": "Suppe neu", "gleich": false, "adresse": "https://t.example/recipe/1", "bild_daten": null, "portionen": 2, "minuten": 0, "zutaten": [], "schritte": [], "funde": []}
    """)
    pruefung.auffrischen(neu)
    pruefe(pruefung.rezepte[0].funde.map(\.art) == ["doppelt"] && pruefung.rezepte[0].name == "Suppe neu" && pruefung.rezepte[1].funde.count == 2, "Zeile aufgefrischt")
}

// 5. Entdoppeln und Kürzen
do {
    struct Eintrag: Identifiable, Equatable { var id: Int; var name: String }
    pruefe([Eintrag(id: 1, name: "a"), .init(id: 2, name: "b"), .init(id: 1, name: "c")].entdoppelt() == [.init(id: 1, name: "a"), .init(id: 2, name: "b")], "Entdoppeln")
    let namen = (1...25).map { "\($0)" }
    pruefe(namen.gekuerzt(2) == "1, 2 … und 23 weitere" && Array(namen.prefix(3)).gekuerzt(2) == "1, 2, 3" && [String]().gekuerzt() == "", "Kürzen: \(namen.gekuerzt(2))")
}

if fehler == 0 {
    print("Alle \(pruefungen) Prüfungen bestanden.")
} else {
    print("\(fehler) von \(pruefungen) Prüfungen fehlgeschlagen.")
    exit(1)
}
