// Prüft Mengen, Mehrzahl, unsichere Zahlen und das Verschieben, Anlegen, Sortieren und Entfernen von Zutaten gegen dieselben Modelle wie die App.
// Ausführen (aus dem Ordner app):
//   xcrun swiftc -swift-version 5 -o "$TMPDIR/zutaten-test" Modelle.swift Stellen.swift Versand.swift tests/zutaten/main.swift
//   "$TMPDIR/zutaten-test"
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

func zutat(_ name: String, header: Bool = false) -> Zutat {
    Zutat(food: Benannt(name: name), unit: nil, amount: 1, note: "", order: 0, is_header: header, no_amount: false)
}

func schritt(_ name: String, _ zutaten: [Zutat] = [], anweisung: String = "Anweisung") -> Schritt {
    Schritt(name: name, instruction: anweisung, ingredients: zutaten, time: 0, order: 0,
            show_as_header: !name.isEmpty, show_ingredients_table: true)
}

func rezept(_ schritte: [Schritt]) -> Rezept {
    Rezept(name: "Testrezept", description: "", keywords: [], steps: schritte, working_time: 0, waiting_time: 0,
            internal: false, servings: 2, servings_text: "")
}

func namen(_ r: Rezept, _ s: Int) -> [String] { r.steps[s].ingredients.map(\.nameText) }

// 1. Getrennte Ansicht erst, wenn eine Zutat nicht im ersten Schritt steht
var einfach = rezept([schritt("", [zutat("Mehl"), zutat("Eier")]), schritt("Soße")])
pruefe(!einfach.zutatenGetrennt, "Alle Zutaten im ersten Schritt: keine getrennte Ansicht")
var leerVorn = rezept([schritt("", []), schritt("", [zutat("Milch")])])
pruefe(leerVorn.zutatenGetrennt, "Zutat nur im zweiten Schritt: getrennte Ansicht")

// 2. Verschieben: Zutat wandert ans Ende des Ziels, Reihenfolge stimmt, nichts geht verloren
var r = rezept([
    schritt("Teig", [zutat("Mehl"), zutat("Eier"), zutat("Zucker")]),
    schritt("Guss", [zutat("Milch")]),
    schritt("Glasur"),
])
let eier = r.steps[0].ingredients[1].id
r.zutatVerschieben(eier, nach: 2)
pruefe(namen(r, 0) == ["Mehl", "Zucker"], "Verschieben: Quelle ohne Eier, war \(namen(r, 0))")
pruefe(namen(r, 2) == ["Eier"], "Verschieben: Eier stehen in Schritt 3, war \(namen(r, 2))")
pruefe(r.steps[2].ingredients.first?.id == eier, "Verschieben: gleiche Zutat-Kennung")
pruefe(r.steps[0].ingredients.map(\.order) == [0, 1], "Verschieben: Quelle neu nummeriert \(r.steps[0].ingredients.map(\.order))")
pruefe(r.steps[2].ingredients.map(\.order) == [0], "Verschieben: Ziel nummeriert")
pruefe(r.steps.map(\.order) == [0, 1, 2], "Schritte nummeriert")
pruefe(r.steps.reduce(0) { $0 + $1.ingredients.count } == 4, "Verschieben: Anzahl bleibt gleich")

// Ans Ende eines bestehenden Schritts
r.zutatVerschieben(eier, nach: 1)
pruefe(namen(r, 1) == ["Milch", "Eier"], "Verschieben ans Ende: \(namen(r, 1))")
pruefe(namen(r, 2).isEmpty, "Verschieben: leerer Schritt bleibt leer")

// Kein Effekt: gleicher Schritt, unbekannte Zutat, ungültiges Ziel
let vorher = r
r.zutatVerschieben(eier, nach: 1)
pruefe(r == vorher, "Gleicher Schritt: keine Änderung")
r.zutatVerschieben(UUID(), nach: 0)
pruefe(r == vorher, "Unbekannte Zutat: keine Änderung")
r.zutatVerschieben(eier, nach: 9)
pruefe(r == vorher, "Ungültiges Ziel: keine Änderung")

// 3. Sortieren innerhalb eines Schritts
var s = rezept([schritt("", [zutat("A"), zutat("B"), zutat("C")])])
let b = s.steps[0].ingredients[1].id
s.zutatRuecken(b, um: -1)
pruefe(namen(s, 0) == ["B", "A", "C"], "Nach oben: \(namen(s, 0))")
pruefe(s.steps[0].ingredients.map(\.order) == [0, 1, 2], "Nach oben: Nummern")
s.zutatRuecken(b, um: 1)
s.zutatRuecken(b, um: 1)
pruefe(namen(s, 0) == ["A", "C", "B"], "Nach unten zweimal: \(namen(s, 0))")
let vorOben = s
s.zutatRuecken(b, um: 1)
pruefe(s == vorOben, "Ganz unten: keine Änderung")
s.zutatRuecken(s.steps[0].ingredients[0].id, um: -1)
pruefe(s == vorOben, "Ganz oben: keine Änderung")

// 4. Anlegen in jedem Schritt
var a = rezept([schritt("", [zutat("Mehl")]), schritt("Soße")])
a.zutatAnlegen(in: 1)
pruefe(a.steps[1].ingredients.count == 1, "Anlegen im leeren Schritt")
let neu = a.steps[1].ingredients[0]
pruefe(neu.nameText.isEmpty && neu.no_amount && !neu.is_header, "Neue Zutat ist leer mit Menge leer")
pruefe(neu.order == 0, "Neue Zutat Nummer 0")
a.zutatAnlegen(in: 0)
pruefe(a.steps[0].ingredients.map(\.order) == [0, 1], "Anlegen am Ende: Nummern")
a.zutatAnlegen(in: 5)
pruefe(a.steps[0].ingredients.count == 2 && a.steps[1].ingredients.count == 1, "Anlegen in fehlendem Schritt: keine Änderung")
pruefe(a.zutatenGetrennt, "Nach Anlegen im zweiten Schritt: getrennte Ansicht")

// 5. Schritt entfernen: Zutaten bleiben erhalten
var e = rezept([
    schritt("Teig", [zutat("Mehl")]),
    schritt("Vorschlag: vegetarisch möglich", [zutat("Tofu")]),
    schritt("Ende", [zutat("Salz")]),
])
pruefe(e.schrittEntfernen(1), "Mittleren Schritt entfernen gelingt")
pruefe(e.steps.map(\.name) == ["Teig", "Ende"], "Schritt weg: \(e.steps.map(\.name))")
pruefe(namen(e, 0) == ["Mehl", "Tofu"], "Zutaten gehen an den davorliegenden Schritt: \(namen(e, 0))")
pruefe(e.steps.map(\.order) == [0, 1], "Schritte nach Entfernen nummeriert")

var f = rezept([schritt("Erster", [zutat("Eier")]), schritt("Zweiter", [zutat("Mehl")])])
pruefe(f.schrittEntfernen(0), "Ersten Schritt entfernen gelingt")
pruefe(namen(f, 0) == ["Eier", "Mehl"], "Erster Schritt weg: Zutaten vorne angehängt, war \(namen(f, 0))")

var g = rezept([schritt("Einzig", [zutat("Salz")])])
pruefe(!g.schrittEntfernen(0), "Einzigen Schritt entfernen wird verweigert")
pruefe(namen(g, 0) == ["Salz"], "Einziger Schritt bleibt mit Zutat")
pruefe(!g.schrittEntfernen(3), "Fehlender Schritt: nichts")

// 6. Vorschlag-Schritt: Tag weg, Zutaten bleiben
var t = rezept([
    schritt("", [zutat("Speck")]),
    schritt("Vorschlag: vegetarisch möglich", [], anweisung: "Räuchertofu"),
])
t.keywords = [Benannt(name: Rezept.vorschlag)]
t.tagEntfernen(Rezept.vorschlag)
pruefe(t.steps.count == 1 && t.keywords.isEmpty, "Leerer Vorschlag-Schritt verschwindet mit dem Tag")

var u = rezept([
    schritt("", [zutat("Speck")]),
    schritt("Vorschlag: vegetarisch möglich", [zutat("Räuchertofu")]),
])
u.keywords = [Benannt(name: Rezept.vorschlag)]
u.tagEntfernen(Rezept.vorschlag)
pruefe(u.steps.count == 1, "Vorschlag mit Zutat: Schritt verschwindet")
pruefe(namen(u, 0) == ["Speck", "Räuchertofu"], "Vorschlag mit Zutat: Zutat bleibt, war \(namen(u, 0))")

var w = rezept([schritt("Eins", [zutat("X")]), schritt("Vorschlag: vegetarisch möglich")])
w.tagEntfernen("anderer Tag")
pruefe(w.steps.count == 2, "Anderer Tag: Schritte bleiben")

// 7. Export: leere Zutaten raus, Überschriften bleiben, Nummern stimmen, Zutaten bleiben am Schritt
var ex = rezept([
    schritt("Teig", [zutat("Mehl"), Zutat(food: Benannt(name: ""), unit: nil, amount: 0, note: "", order: 0, is_header: false, no_amount: true),
                     zutat("Für die Soße", header: true)]),
    schritt("Soße", [zutat("Butter"), zutat("Sahne")]),
])
ex.zutatAnlegen(in: 1)
let ergebnis = Ergebnis(recipe: ex, photo: nil, hints: [], tag_info: "")
let sauber = ergebnis.bereinigt.recipe
pruefe(namen(sauber, 0) == ["Mehl", "Für die Soße"], "Export: leere Zutat entfernt, Überschrift bleibt: \(namen(sauber, 0))")
pruefe(sauber.steps[0].ingredients.map(\.order) == [0, 1], "Export: Nummern Schritt 1")
pruefe(sauber.steps[1].ingredients.map(\.order) == [0, 1], "Export: Nummern Schritt 2 (ohne leere Zutat)")
pruefe(namen(sauber, 1) == ["Butter", "Sahne"], "Export: Schritt 2 unverändert: \(namen(sauber, 1))")

// Export als JSON: Zutaten stehen im richtigen Schritt, Felder wie Tandoor sie erwartet
let json = try JSONEncoder().encode([ergebnis.bereinigt])
let objekt = try JSONSerialization.jsonObject(with: json) as? [[String: Any]]
let schritte = (objekt?.first?["recipe"] as? [String: Any])?["steps"] as? [[String: Any]] ?? []
pruefe(schritte.count == 2, "JSON: zwei Schritte")
let zweite = schritte.last?["ingredients"] as? [[String: Any]] ?? []
pruefe(zweite.count == 2 && (zweite.first?["food"] as? [String: Any])?["name"] as? String == "Butter", "JSON: Butter im zweiten Schritt")
pruefe(zweite.allSatisfy { $0["food"] != nil && $0["unit"] != nil }, "JSON: food und unit immer vorhanden")

// 8. Mengen
for (text, betrag, notiz) in [("1", 1, nil), ("1/2", 0.5, nil), ("½", 0.5, nil), ("1 1/2", 1.5, nil), ("1½", 1.5, nil), ("1 ½", 1.5, nil), ("1-1/2", 1.5, nil),
                              ("1,5", 1.5, nil), ("1.5", 1.5, nil), ("1.500", 1500, nil), ("12.500,5", 12500.5, nil), ("0.500", 0.5, nil), ("1/3", 0.3333, nil),
                              ("2-3", 2, "2-3"), ("2 – 3", 2, "2 – 3"), ("2 bis 3", 2, "2 bis 3"), ("3-2", 2, "3-2"), ("1/2-1", 0.5, "1/2-1"), ("ca. 200", 200, nil), (" 3 ", 3, nil),
                              ("1/ 2", 0.5, nil), ("0", 0, nil)] as [(String, Double, String?)] {
    let gelesen = Menge.lesen(text)
    pruefe(gelesen?.betrag == betrag && gelesen?.notiz == notiz, "Menge „\(text)“: \(String(describing: gelesen))")
}
for text in ["", "abc", "1/0", "1/", "-3", "2-", "1-2-3", "1,2,3", "etwas", "1 2", "1/2/3", String(repeating: "9", count: 400)] {
    pruefe(Menge.lesen(text) == nil, "Keine Menge: „\(text.prefix(10))“")
}
pruefe(Menge.gueltig(" ") && Menge.gueltig("½") && !Menge.gueltig("1/"), "Was ins Mengenfeld darf")
do {
    var z = zutat("Mehl")
    z.note = "gesiebt"
    z.mengeText = "½"
    pruefe(z.amount == 0.5 && z.mengeText == "0,5", "Bruch: \(z.amount)")
    z.mengeText = "1/"
    pruefe(z.amount == 0.5, "Ungültiges ändert nichts")
    // Wie beim Tippen, Zeichen für Zeichen
    for text in ["2", "2-", "2-3", "2-35"] { z.mengeText = text }
    pruefe(z.amount == 2 && z.note == "2-35, gesiebt" && z.mengeText == "2-35", "Spanne steht einmal in der Notiz: \(z.note)")
    let vorher = z
    z.mengeText = z.mengeText
    pruefe(z == vorher, "Unverändertes Setzen ändert nichts")
    z.mengeText = "2"
    pruefe(z.amount == 2 && z.note == "gesiebt", "Spanne wieder weg: \(z.note)")
    z.mengeText = ""
    pruefe(z.no_amount && z.amount == 0 && z.mengeText == "" && z.note == "gesiebt", "Ohne Menge")
    z.mengeText = "1.500"
    pruefe(z.amount == 1500 && z.mengeText == "1500" && !z.no_amount, "Tausenderpunkt")
}

// 9. Einzahl und Mehrzahl
do {
    let json = #"{"food": {"name": "Zwiebel", "plural_name": "Zwiebeln", "ignore_shopping": false}, "unit": {"name": "Dose", "plural_name": "Dosen"}, "amount": 2, "note": "", "order": 0, "is_header": false, "no_amount": false}"#
    var z = try JSONDecoder().decode(Zutat.self, from: Data(json.utf8))
    pruefe(z.nameText == "Zwiebeln" && z.einheitText == "Dosen", "Mehrzahl bei Menge 2")
    z.nameText = "Zwiebeln"
    pruefe(z.food == Benannt(name: "Zwiebel", plural_name: "Zwiebeln"), "Unveränderter Text ändert nichts")
    z.mengeText = "1"
    pruefe(z.nameText == "Zwiebel" && z.einheitText == "Dose", "Einzahl bei Menge 1")
    z.mengeText = ""
    pruefe(z.nameText == "Zwiebel", "Einzahl ohne Menge, wie in Tandoor")
    z.mengeText = "2"
    for text in ["Zwiebeln,", "Zwiebeln, r", "Zwiebeln, rot"] {
        z.nameText = text
        pruefe(z.nameText == text, "Beim Tippen springt nichts: \(z.nameText)")
    }
    pruefe(z.food == Benannt(name: "Zwiebeln, rot"), "Neuer Name ohne alte Mehrzahl")
    z.einheitText = ""
    pruefe(z.unit == nil, "Einheit geleert")
    z.food = Benannt(name: "Ei", plural_name: "Eier")
    let text = String(decoding: try JSONEncoder().encode(z), as: UTF8.self)
    pruefe(text.contains(#""plural_name":"Eier""#), "Mehrzahl geht mit an Tandoor")
    pruefe(try !String(decoding: JSONEncoder().encode(Benannt(name: "Tag")), as: UTF8.self).contains("plural"), "Nicht bei Schlagwörtern")
}

// 10. Unsichere Zahlen beantworten
do {
    func zutat(_ name: String, _ menge: Double, _ notiz: String = "") -> Zutat {
        Zutat(food: Benannt(name: name), unit: nil, amount: menge, note: notiz, order: 0, is_header: false, no_amount: false)
    }
    func stelle(_ alt: String, _ neu: String, _ zeile: String, _ hinweis: String = "Zahl prüfen") -> Stelle { Stelle(hinweis: hinweis, alt: alt, neu: neu, zeile: zeile) }
    func ergebnis(_ zutaten: [Zutat], _ anleitung: String, _ stellen: [Stelle]) -> Ergebnis {
        Ergebnis(recipe: rezept([schritt("", zutaten, anweisung: anleitung)]), hints: ["Anderes", "Zahl prüfen"], tag_info: "", stellen: stellen)
    }
    let mehl = stelle("125", "175", "125 g Mehl")
    let start = ergebnis([zutat("Mandelmehl", 125), zutat("Mehl", 125), zutat("Milch", 125)], "125 Minuten warten.", [mehl])

    var a = start
    pruefe(a.beantworten(mehl, mit: "175") && a.recipe.steps[0].ingredients.map(\.amount) == [125, 175, 125], "Nur das Mehl: \(a.recipe.steps[0].ingredients.map(\.amount))")
    pruefe(a.offeneHinweise == ["Anderes"] && a.hints.count == 2 && a.stellen == [], "Hinweis abgehakt")
    a.hinweisSetzen("Zahl prüfen", geprueft: false)
    pruefe(a.offeneHinweise.count == 2, "Und wieder offen")

    var b = start
    pruefe(b.beantworten(mehl, mit: "125") && b.recipe == start.recipe && b.offeneHinweise == ["Anderes"], "Die Zahl stimmte schon")

    var c = ergebnis([zutat("Mehl", 125), zutat("Mehl", 125)], "", [mehl])
    let davor = c
    pruefe(!c.beantworten(mehl, mit: "175") && c == davor, "Zweimal Mehl: nichts geändert, Hinweis bleibt")

    var plural = ergebnis([Zutat(food: Benannt(name: "Zwiebel", plural_name: "Zwiebeln"), unit: nil, amount: 3, note: "", order: 0, is_header: false, no_amount: false), zutat("Ei", 3)], "", [])
    pruefe(plural.beantworten(stelle("3", "8", "3 Zwiebeln"), mit: "8") && plural.recipe.steps[0].ingredients.map(\.amount) == [8, 3], "Mehrzahl in der Zeile")

    var ofen = ergebnis([zutat("Butter", 180)], "Bei 180 Grad backen. Das dauert 1800 Sekunden.", [])
    pruefe(ofen.beantworten(stelle("180", "160", "Bei 180 Grad backen"), mit: "160") && ofen.recipe.steps[0].instruction == "Bei 160 Grad backen. Das dauert 1800 Sekunden." && ofen.recipe.steps[0].ingredients[0].amount == 180, "In der Anleitung: \(ofen.recipe.steps[0].instruction)")

    var notiz = ergebnis([zutat("Tomaten", 1, "Dose, 400 g")], "Kochen.", [])
    pruefe(notiz.beantworten(stelle("400", "480", "1 Dose (400 g) Tomaten"), mit: "480") && notiz.recipe.steps[0].ingredients[0].note == "Dose, 480 g", "In der Notiz: \(notiz.recipe.steps[0].ingredients[0].note)")

    var bruch = ergebnis([zutat("Zitrone", 0.5)], "", [])
    pruefe(bruch.beantworten(stelle("1/2", "1 1/2", "1/2 Zitrone"), mit: "1 1/2") && bruch.recipe.steps[0].ingredients[0].amount == 1.5, "Brüche")

    var zwei = ergebnis([zutat("Mehl", 125), zutat("Milch", 300)], "", [mehl, stelle("300", "800", "300 ml Milch")])
    pruefe(zwei.zutat(zu: mehl) == zwei.recipe.steps[0].ingredients[0].id && davor.zutat(zu: mehl) == nil && ofen.zutat(zu: stelle("160", "180", "Bei 160 Grad backen")) == nil, "Betroffene Zutat, nur wenn eindeutig")
    pruefe(zwei.beantworten(mehl, mit: "175") && zwei.offeneHinweise.count == 2 && zwei.beantworten(zwei.stellen![0], mit: "800") && zwei.offeneHinweise == ["Anderes"], "Zwei Stellen zum selben Hinweis")
}

// Das Mengenfeld übernimmt Änderungen von außen, ohne beim Tippen dazwischenzufunken
do {
    var z = zutat("Mehl")
    z.mengeText = "1/2"
    pruefe(z.entspricht(menge: "1/2") && z.entspricht(menge: "0,5") && !z.entspricht(menge: "0,7") && !z.entspricht(menge: "1/") && !z.entspricht(menge: ""), "Bruch")
    z.mengeText = "2-3"
    pruefe(z.entspricht(menge: "2-3") && !z.entspricht(menge: "2"), "Spanne")
    z.mengeText = ""
    pruefe(z.entspricht(menge: "") && !z.entspricht(menge: "1"), "Ohne Menge")
    var r = rezept([schritt("", [zutat("A"), zutat("B")]), schritt("", [zutat("C")])])
    r.zutatEntfernen(r.steps[1].ingredients[0].id)
    pruefe(r.steps.map { $0.ingredients.map(\.nameText) } == [["A", "B"], []], "Nur die eine Zutat entfernt")
}

// Mit einem Pfad als Argument schreibt das Programm ein Beispiel-Rezept als JSON, das die App
// in die Engine gibt (--packen). So lässt sich der ZIP-Export mit verschobenen und neuen Zutaten prüfen.
if let ziel = CommandLine.arguments.dropFirst().first {
    var beispiel = rezept([
        schritt("", [zutat("Mehl"), zutat("Butter"), zutat("Eier")], anweisung: "Mehl und Eier verrühren."),
        schritt("Soße", [], anweisung: "Butter schmelzen."),
        schritt("Ende", [], anweisung: "Servieren."),
    ])
    beispiel.name = "Zutaten-Testrezept"
    let butter = beispiel.steps[0].ingredients[1].id
    beispiel.zutatVerschieben(butter, nach: 1)
    beispiel.steps[1].ingredients.insert(zutat("Für die Soße", header: true), at: 0)
    beispiel.zutatAnlegen(in: 2)
    beispiel.steps[2].ingredients[0].nameText = "Salz"
    beispiel.steps[2].ingredients[0].mengeText = "1"
    beispiel.steps[2].ingredients[0].einheitText = "Prise"
    beispiel.zutatAnlegen(in: 2)   // bleibt leer und fliegt beim Export raus
    let ergebnis = Ergebnis(recipe: beispiel, photo: nil, hints: [], tag_info: "")
    try JSONEncoder().encode([ergebnis.bereinigt]).write(to: URL(fileURLWithPath: ziel))
    print("Beispiel geschrieben: \(ziel)")
}

if fehler == 0 {
    print("Alle \(pruefungen) Prüfungen bestanden.")
} else {
    print("\(fehler) von \(pruefungen) Prüfungen fehlgeschlagen.")
    exit(1)
}
