import Foundation

/// Distributori lungo un percorso: traduzione della parte "Percorso" di core.js
/// (indicizzaPercorso, vicinoAlPercorso, tesserePercorso, preparaPercorso).
struct Percorso {
    struct Punto: Equatable { let lat: Double; let lon: Double }

    let punti: [Punto]
    /// Metri dalla partenza di ogni punto
    let cum: [Double]
    var lunghezza: Double { cum.last ?? 0 }

    init(_ punti: [Punto]) {
        self.punti = punti
        var cum: [Double] = [0]
        for i in punti.indices.dropFirst() {
            cum.append(cum[i - 1] + Logica.distanza(punti[i - 1].lat, punti[i - 1].lon, punti[i].lat, punti[i].lon))
        }
        self.cum = cum
    }

    /// Distanza del punto dalla strada e a che punto del percorso si trova (metri dalla partenza).
    /// nil se è più lontano di `max` metri.
    func vicino(lat: Double, lon: Double, max: Double) -> (dist: Double, lungo: Double)? {
        guard punti.count > 1 else { return nil }
        let kLat = 111_320.0, kLon = 111_320.0 * cos(lat * .pi / 180)
        let dLat = max / kLat, dLon = max / kLon
        var migliore: (dist: Double, lungo: Double)?
        for i in 0..<(punti.count - 1) {
            let a = punti[i], b = punti[i + 1]
            // scarta in fretta i tratti lontani
            if Swift.max(a.lat, b.lat) < lat - dLat || Swift.min(a.lat, b.lat) > lat + dLat { continue }
            if Swift.max(a.lon, b.lon) < lon - dLon || Swift.min(a.lon, b.lon) > lon + dLon { continue }
            // coordinate piane in metri attorno al distributore
            let x0 = (a.lon - lon) * kLon, y0 = (a.lat - lat) * kLat
            let x1 = (b.lon - lon) * kLon, y1 = (b.lat - lat) * kLat
            let dx = x1 - x0, dy = y1 - y0, l2 = dx * dx + dy * dy
            var t = l2 > 0 ? -(x0 * dx + y0 * dy) / l2 : 0
            t = Swift.max(0, Swift.min(1, t))
            let d = hypot(x0 + t * dx, y0 + t * dy)
            if d <= max && (migliore == nil || d < migliore!.dist) {
                migliore = (d, cum[i] + t * (cum[i + 1] - cum[i]))
            }
        }
        return migliore
    }

    /// Tessere del sito che coprono la striscia larga `fascia` metri attorno al percorso.
    func tessere(fascia: Double, passo: Double) -> [String] {
        var nomi = Set<String>()
        func aggiungi(_ lat: Double, _ lon: Double) {
            Logica.tessereNelRaggio(lat: lat, lon: lon, raggio: fascia + 1000, passo: passo).forEach { nomi.insert($0) }
        }
        guard let primo = punti.first else { return [] }
        aggiungi(primo.lat, primo.lon)
        var resto = 0.0
        for i in punti.indices.dropFirst() {
            let a = punti[i - 1], b = punti[i]
            let l = Logica.distanza(a.lat, a.lon, b.lat, b.lon)
            var s = 1000 - resto
            while s <= l {
                let t = s / l
                aggiungi(a.lat + t * (b.lat - a.lat), a.lon + t * (b.lon - a.lon))
                s += 1000
            }
            resto = l - (s - 1000)
        }
        if let ultimo = punti.last, punti.count > 1 { aggiungi(ultimo.lat, ultimo.lon) }
        return Array(nomi)
    }

    /// Distributori entro `fascia` metri dalla strada: `distanza` = quanto sono lontani dalla strada,
    /// `km` = a che chilometro del percorso si trovano.
    func distributori(_ lista: [Impianto], fascia: Double, carburante: Carburante, modo: Modo) -> [(d: Distributore, km: Double)] {
        var visti = Set<String>()
        var out: [(Distributore, Double)] = []
        for imp in lista where !visti.contains(imp.id) {
            guard let v = vicino(lat: imp.lat, lon: imp.lon, max: fascia) else { continue }
            visti.insert(imp.id)
            let p = Logica.prezzo(di: imp, carburante: carburante, modo: modo)
            out.append((Distributore(impianto: imp, distanza: v.dist, prezzo: p?.prezzo, dataPrezzo: p?.data, fascia: .nd), v.lungo / 1000))
        }
        let classificati = Logica.classifica(out.map(\.0))
        return zip(classificati, out).map { ($0, $1.1) }
    }
}

extension Logica {
    /// Frase letta da Siri per il distributore sul percorso.
    static func fraseSulPercorso(_ d: Distributore, km: Double, verso: String, preferenze: Preferenze) -> String {
        let unita = preferenze.carburante.unita == "kg" ? "al chilo" : "al litro"
        var frase = "Verso \(verso), il più economico sulla strada è \(titolo(d.impianto)), \(indirizzo(d.impianto)): "
        frase += "\(preferenze.descrizione.lowercased()) \(formattaPrezzo(d.prezzo)) euro \(unita), "
        frase += "a \(formattaDistanza(d.distanza)) dalla strada, al chilometro \(Int(km.rounded()))."
        if let g = giorniDa(d.dataPrezzo), g >= 3 { frase += " Il prezzo è di \(g) giorni fa." }
        return frase
    }
}
