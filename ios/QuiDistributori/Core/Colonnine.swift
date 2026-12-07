import Foundation

// Sezione «Colonnine di ricarica»: legge i file pubblicati dalla web app Qui Colonnine
// (quivicino.github.io/Colonnine/dati/, prodotti da aggiorna_colonnine.py) e ripete le regole
// di core.js di quella web app. Stessa logica di android/core/…/Colonnine.kt.

/// Filtro di potenza, come il menu in alto della web app.
enum Potenza: String, CaseIterable {
    case tutte, ac, dc, hpc

    var nome: String {
        switch self {
        case .tutte: return "Tutte le potenze"
        case .ac: return "Lenta AC"
        case .dc: return "Veloce DC"
        case .hpc: return "Ultra 150+ kW"
        }
    }

    var breve: String {
        switch self {
        case .tutte: return "tutte le potenze"
        case .ac: return "ricarica lenta"
        case .dc: return "ricarica veloce"
        case .hpc: return "ricarica ultraveloce"
        }
    }
}

/// Gruppo di posti uguali: [kW, "AC"/"DC", connettore, posti, guasti, €/kWh, fonte, € attivazione, €/min].
struct GruppoPrese: Equatable {
    var kw: Double
    var corrente: String
    var connettore: String
    var posti: Int
    var guasti: Int
    var prezzo: Double?
    var attivazione: Double?
    var minuto: Double?
}

/// Una colonnina come sta nelle tessere del sito Qui Colonnine.
struct Colonnina: Equatable {
    var id: String
    var operatore: String
    var via: String
    var comune: String
    var lat: Double
    var lon: Double
    var gruppi: [GruppoPrese]
    var h24: Bool
}

/// Una colonnina entro il raggio, riassunta per la potenza scelta.
struct ColonninaVicina {
    var colonnina: Colonnina
    var distanza: Double
    var gruppi: [GruppoPrese]
    var posti: Int
    var guasti: Int
    var kw: Double
    var prezzo: Double?
    var fascia: Fascia = .nd
}

enum Colonnine {
    static let dati = URL(string: "https://quivicino.github.io/Colonnine/dati/")!
    static let ultraKw = 150.0

    /// File "dati/t_<i>_<j>.json": { "d": [ colonnine… ] }
    static func tessera(_ dati: Data) throws -> [Colonnina] {
        guard let o = try JSONSerialization.jsonObject(with: dati) as? [String: Any],
              let lista = o["d"] as? [[String: Any]] else { return [] }
        return lista.compactMap(colonnina)
    }

    private static func numero(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func colonnina(_ o: [String: Any]) -> Colonnina? {
        guard let id = (o["i"] as? String) ?? (o["i"] as? NSNumber)?.stringValue,
              let lat = numero(o["la"]), let lon = numero(o["lo"]) else { return nil }
        let gruppi: [GruppoPrese] = ((o["e"] as? [[Any]]) ?? []).compactMap { a in
            guard a.count >= 5 else { return nil }
            func n(_ i: Int) -> Double? { i < a.count ? numero(a[i]) : nil }
            func t(_ i: Int) -> String? { i < a.count ? a[i] as? String : nil }
            return GruppoPrese(kw: n(0) ?? 0, corrente: t(1) ?? "AC", connettore: t(2) ?? "",
                               posti: Int(n(3) ?? 0), guasti: Int(n(4) ?? 0),
                               prezzo: n(5), attivazione: n(7), minuto: n(8))
        }
        return Colonnina(id: id, operatore: o["o"] as? String ?? "", via: o["a"] as? String ?? "",
                         comune: o["c"] as? String ?? "", lat: lat, lon: lon, gruppi: gruppi,
                         h24: (o["h"] as? NSNumber)?.intValue == 1)
    }

    static func passa(_ g: GruppoPrese, _ filtro: Potenza) -> Bool {
        switch filtro {
        case .ac: return g.corrente == "AC"
        case .dc: return g.corrente == "DC"
        case .hpc: return g.corrente == "DC" && g.kw >= ultraKw
        case .tutte: return true
        }
    }

    /// Colonnine entro il raggio con almeno un posto della potenza scelta (preparaColonnine di core.js).
    static func prepara(_ lista: [Colonnina], lat: Double, lon: Double, raggio: Double, filtro: Potenza) -> [ColonninaVicina] {
        var visti = Set<String>()
        var out: [ColonninaVicina] = []
        for c in lista where visti.insert(c.id).inserted {
            let dist = Logica.distanza(lat, lon, c.lat, c.lon)
            guard dist <= raggio else { continue }
            let gruppi = c.gruppi.filter { passa($0, filtro) }
            guard !gruppi.isEmpty else { continue }
            out.append(ColonninaVicina(colonnina: c, distanza: dist, gruppi: gruppi,
                                       posti: gruppi.reduce(0) { $0 + $1.posti },
                                       guasti: gruppi.reduce(0) { $0 + $1.guasti },
                                       kw: gruppi.map(\.kw).max() ?? 0,
                                       prezzo: gruppi.compactMap(\.prezzo).min()))
        }
        return classifica(out)
    }

    /// Fasce come in core.js: terzo più basso economico, terzo più alto caro (soglie al centesimo).
    static func classifica(_ lista: [ColonninaVicina]) -> [ColonninaVicina] {
        let prezzi = lista.compactMap(\.prezzo).sorted()
        guard let minimo = prezzi.first, let massimo = prezzi.last else { return lista }
        let n = prezzi.count
        let soglia1 = prezzi[(n - 1) / 3]
        let soglia2 = prezzi[Int((2.0 * Double(n - 1) / 3.0).rounded(.up))]
        return lista.map { c in
            var c = c
            guard let p = c.prezzo else { c.fascia = .nd; return c }
            if massimo - minimo < 0.005 { c.fascia = p <= minimo + 0.005 ? .economico : .caro }
            else if p <= soglia1 { c.fascia = .economico }
            else if p >= soglia2 && p > soglia1 { c.fascia = .caro }
            else { c.fascia = .medio }
            return c
        }
    }

    /// Per prezzo: chi ha il prezzo prima, dal più economico; a parità la più vicina. Altrimenti per distanza.
    static func ordina(_ lista: [ColonninaVicina], perPrezzo: Bool) -> [ColonninaVicina] {
        guard perPrezzo else { return lista.sorted { $0.distanza < $1.distanza } }
        return lista.sorted { a, b in
            switch (a.prezzo, b.prezzo) {
            case let (pa?, pb?): return pa != pb ? pa < pb : a.distanza < b.distanza
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a.distanza < b.distanza
            }
        }
    }

    /// 0,519 €/kWh → "52" (centesimi, come le etichette della web app)
    static func centesimi(_ p: Double?) -> String {
        guard let p else { return "–" }
        return String(Int((p * 100).rounded()))
    }

    static func euro(_ p: Double) -> String { String(format: "%.2f", p).replacingOccurrences(of: ".", with: ",") }

    static func kw(_ kw: Double) -> String {
        if kw <= 0 { return "? kW" }
        if kw == kw.rounded() { return "\(Int(kw)) kW" }
        return String(format: "%.1f kW", kw).replacingOccurrences(of: ".", with: ",")
    }

    static func titolo(_ c: Colonnina) -> String {
        let o = c.operatore.trimmingCharacters(in: .whitespaces)
        return o.isEmpty ? "Colonnina" : o
    }

    static func indirizzo(_ c: Colonnina) -> String {
        [Logica.capitalizza(c.via), Logica.capitalizza(c.comune)]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ")
    }

    static func testoPosti(_ n: Int) -> String { n == 1 ? "1 posto" : "\(n) posti" }

    /// «52 c/kWh» oppure «prezzo non comunicato»
    static func testoPrezzo(_ p: Double?) -> String { p == nil ? "prezzo non comunicato" : "\(centesimi(p)) c/kWh" }

    /// Righe dei posti per i dettagli: «150 kW DC · CCS2 · 2 posti · 0,59 €/kWh»
    static func righeGruppi(_ c: ColonninaVicina) -> [String] {
        c.gruppi.map { g in
            var parti = ["\(kw(g.kw)) \(g.corrente)"]
            if !g.connettore.trimmingCharacters(in: .whitespaces).isEmpty { parti.append(g.connettore) }
            parti.append(testoPosti(g.posti) + (g.guasti > 0 ? " (\(g.guasti) guasti)" : ""))
            if let p = g.prezzo { parti.append("\(euro(p)) €/kWh") }
            if let a = g.attivazione, a > 0 { parti.append("attivazione \(euro(a)) €") }
            if let m = g.minuto, m > 0 { parti.append("\(euro(m)) €/min") }
            return parti.joined(separator: " · ")
        }
    }
}
