import ActivityKit

// PROVA (solo simulatore): attività in tempo reale «Eni · 1,829 € · 900 m» dopo la scelta di un distributore.
// Questo file è compilato sia nell'app sia nel widget (che la disegna su iPhone e CarPlay).
@available(iOS 16.1, *)
struct AttivitaDistributore: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var distanza: String       // "900 m"
    }
    var nome: String               // "Eni"
    var prezzo: String             // "1,829"
    var carburante: String         // "Benzina self"
}
