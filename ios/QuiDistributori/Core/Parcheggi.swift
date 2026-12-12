import Foundation

// Sezione «Parcheggi»: parcheggi di OpenStreetMap (come la web app Qui Parking, core.js
// analizzaOverpass) e posti liberi segnalati dagli utenti (tabella "segnalazioni" di Supabase,
// la stessa della web app). Stessa logica di android/core/…/Parcheggi.kt.

enum Tariffa {
    case gratuito, pagamento, sconosciuto

    var nome: String {
        switch self {
        case .gratuito: return "Gratuito"
        case .pagamento: return "A pagamento"
        case .sconosciuto: return "Tariffa non indicata"
        }
    }
}

/// Filtro della sezione Parcheggi in auto.
enum FiltroParcheggi: String, CaseIterable {
    case tutti, gratuiti, coperti

    var nome: String {
        switch self {
        case .tutti: return "Tutti"
        case .gratuiti: return "Solo gratuiti"
        case .coperti: return "Solo coperti (multipiano, interrati)"
        }
    }
}

struct Parcheggio {
    var id: String
    var nome: String?
    var tipo: String
    var lat: Double
    var lon: Double
    var distanza: Double
    var capienza: Int?
    var capienzaStimata: Bool
    var tariffa: Tariffa
    var coperto: Bool
    var disabili: Int
    var orari: String?
    var sostaMassima: String?
}

/// Un posto libero segnalato da chi usa Qui Parking.
struct Segnalazione {
    var lat: Double
    var lon: Double
    var distanza: Double
    var minutiFa: Int
}

enum Parcheggi {
    /// Server Overpass di config.js della web app: se il primo non risponde si prova il successivo.
    static let overpass = [
        "https://overpass.private.coffee/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter"
    ]
    /// Parcheggi di OpenStreetMap salvati ogni settimana nel sito di Qui Parking (tutta Italia), come su Android Auto.
    static let sitoOSM = URL(string: "https://quivicino.github.io/Parking/osm/")!

    /// Una zona dell'indice del sito: riquadro [sud, ovest, nord, est], cartella e tessere presenti.
    struct ZonaSito { let cartella: String?; let bbox: [Double]; let tessere: Set<String> }
    /// L'indice del sito, letto una volta sola (per tutta Italia sono decine di migliaia di tessere).
    struct IndiceSito { let passo: Double; let versione: String; let zone: [ZonaSito] }

    static func leggiIndiceSito(_ dati: Data) throws -> IndiceSito {
        guard let ind = try JSONSerialization.jsonObject(with: dati) as? [String: Any] else { throw Rete.Errore.rispostaNonValida }
        var zone: [ZonaSito] = []
        for v in (ind["zone"] as? [String: Any] ?? [:]).values {
            guard let z = v as? [String: Any],
                  let b = (z["bbox"] as? [Any])?.compactMap(numero), b.count == 4 else { continue }
            zone.append(ZonaSito(cartella: z["cartella"] as? String, bbox: b,
                                 tessere: Set((z["tessere"] as? [Any])?.compactMap { $0 as? String } ?? [])))
        }
        let versione = (ind["dati_osm"] as? String) ?? String(dati.count)
        return IndiceSito(passo: numero(ind["passo"]) ?? 0.02, versione: versione, zone: zone)
    }

    /// Le tessere (percorsi dentro osm/) da scaricare per il cerchio, o nil se la zona non è coperta.
    static func tessereDalSito(_ ind: IndiceSito, lat: Double, lon: Double, raggio: Double) -> [String]? {
        let dLat = raggio / 111_320
        let dLon = raggio / (111_320 * cos(lat * .pi / 180))
        let s = lat - dLat, n = lat + dLat, w = lon - dLon, e = lon + dLon
        guard let zona = ind.zone.first(where: { z in
            let b = z.bbox
            if z.cartella == nil { return s >= b[0] && n <= b[2] && w >= b[1] && e <= b[3] }   // vecchio formato
            return lat >= b[0] && lat <= b[2] && lon >= b[1] && lon <= b[3]
        }) else { return nil }
        let cella = { (x: Double) in Int(floor(x / ind.passo)) }
        let cartella = zona.cartella.map { $0 + "/" } ?? ""
        var nomi: [String] = []
        for i in cella(s)...cella(n) {
            for j in cella(w)...cella(e) {
                let t = "t_\(i)_\(j).json"
                if zona.tessere.contains(t) { nomi.append(cartella + t) }
            }
        }
        return nomi
    }

    /// Unisce le tessere (ognuna {"elements": [...]}) in un'unica risposta come quella di Overpass.
    static func unisciTessere(_ tessere: [Data]) throws -> Data {
        var elementi: [Any] = []
        for t in tessere {
            if let o = try? JSONSerialization.jsonObject(with: t) as? [String: Any], let e = o["elements"] as? [Any] {
                elementi.append(contentsOf: e)
            }
        }
        return try JSONSerialization.data(withJSONObject: ["elements": elementi])
    }

    static let supabaseURL = "https://hjaqdjmoajeztqflyeus.supabase.co"
    static let supabaseChiave = "sb_publishable_AWGYr2EPmOG9W-qu9UwK0A_S0sAa0Aj"
    /// Dopo quanti minuti una segnalazione non viene più mostrata (durataSegnalazioneMinuti)
    static let durataSegnalazioneMin = 120
    static let m2PerPosto = 25.0

    private static let tipi = [
        "surface": "Area di sosta", "multi-storey": "Multipiano", "underground": "Interrato",
        "rooftop": "Sul tetto", "street_side": "Bordo strada", "lane": "Bordo strada",
        "carports": "Posti coperti", "garage_boxes": "Garage"
    ]
    private static let nonAccessibili: Set<String> = ["private", "no", "customers", "permit", "delivery", "residents"]

    /// Solo le aree di parcheggio (in auto non servono i singoli stalli né la sosta lungo le strade).
    static func query(lat: Double, lon: Double, raggio: Double) -> String {
        let a = String(format: "(around:%d,%.6f,%.6f)", Int(raggio.rounded()), lat, lon)
        return "[out:json][timeout:25];nwr[\"amenity\"=\"parking\"]\(a);out tags bb;"
    }

    private static func numero(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    static func analizza(_ dati: Data, lat: Double, lon: Double, raggio: Double) throws -> [Parcheggio] {
        guard let o = try JSONSerialization.jsonObject(with: dati) as? [String: Any],
              let elementi = o["elements"] as? [[String: Any]] else { return [] }
        var visti = Set<String>()
        var out: [Parcheggio] = []
        for el in elementi {
            let tags = (el["tags"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
            guard tags["amenity"] == "parking" else { continue }
            let id = "\(el["type"] ?? "")/\(el["id"] ?? "")"
            guard visti.insert(id).inserted else { continue }
            let b = el["bounds"] as? [String: Any]
            var pLat: Double, pLon: Double
            if let la = numero(el["lat"]), let lo = numero(el["lon"]) { pLat = la; pLon = lo }
            else if let c = el["center"] as? [String: Any], let la = numero(c["lat"]), let lo = numero(c["lon"]) { pLat = la; pLon = lo }
            else if let b, let s = numero(b["minlat"]), let n = numero(b["maxlat"]), let w = numero(b["minlon"]), let e = numero(b["maxlon"]) {
                pLat = (s + n) / 2; pLon = (w + e) / 2
            } else { continue }
            let d = Logica.distanza(lat, lon, pLat, pLon)
            guard d <= raggio, !nonAccessibili.contains((tags["access"] ?? "").lowercased()) else { continue }

            var capienza = intero(tags["capacity"])
            var stimata = false
            let parking = tags["parking"]
            if capienza == nil && (parking == nil || parking == "surface"), let b {
                capienza = stimaPosti(b)
                stimata = capienza != nil
            }
            let nome = [tags["name"], tags["operator"]].compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            out.append(Parcheggio(
                id: id, nome: nome, tipo: tipi[parking ?? ""] ?? "Parcheggio",
                lat: pLat, lon: pLon, distanza: d, capienza: capienza, capienzaStimata: stimata,
                tariffa: tariffa(tags),
                coperto: ["multi-storey", "underground", "carports"].contains(parking ?? "") || tags["covered"] == "yes",
                disabili: intero(tags["capacity:disabled"]) ?? (tags["capacity:disabled"] == "yes" ? 1 : 0),
                orari: tags["opening_hours"], sostaMassima: tags["maxstay"] ?? tags["parking:maxstay"]))
        }
        return out.sorted { $0.distanza < $1.distanza }
    }

    static func filtra(_ lista: [Parcheggio], _ filtro: FiltroParcheggi) -> [Parcheggio] {
        switch filtro {
        case .tutti: return lista
        case .gratuiti: return lista.filter { $0.tariffa == .gratuito }
        case .coperti: return lista.filter(\.coperto)
        }
    }

    static func tariffa(_ tags: [String: String]) -> Tariffa {
        let fee = (tags["fee"] ?? "").lowercased()
        if fee == "no" { return .gratuito }
        if fee == "yes" || tags["charge"] != nil || tags["parking:fee"] == "yes" { return .pagamento }
        if fee.range(of: "^(mo|tu|we|th|fr|sa|su|[0-9])", options: .regularExpression) != nil { return .pagamento }
        return .sconosciuto
    }

    private static func intero(_ v: String?) -> Int? {
        guard let cifre = v?.filter(\.isNumber), !cifre.isEmpty else { return nil }
        return Int(cifre)
    }

    /// Circa 25 m² per auto sul rettangolo che contiene il parcheggio, ridotto del 30% (come la web app).
    private static func stimaPosti(_ b: [String: Any]) -> Int? {
        guard let s = numero(b["minlat"]), let n = numero(b["maxlat"]), let w = numero(b["minlon"]), let e = numero(b["maxlon"]) else { return nil }
        let alto = (n - s) * 111_320
        let largo = (e - w) * 111_320 * cos((s + n) / 2 * .pi / 180)
        let area = alto * largo * 0.7
        guard area > 0 else { return nil }
        return max(1, Int((area / m2PerPosto).rounded()))
    }

    // MARK: Segnalazioni

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoSemplice = ISO8601DateFormatter()

    static func dataISO(_ s: String) -> Date? { iso.date(from: s) ?? isoSemplice.date(from: s) }

    /// Indirizzo della richiesta a Supabase (come segnalazioni.js della web app).
    static func indirizzoSegnalazioni(lat: Double, lon: Double, raggio: Double, adesso: Date = Date()) -> URL? {
        let dLat = raggio / 111_320
        let dLon = raggio / (111_320 * cos(lat * .pi / 180))
        let da = isoSemplice.string(from: adesso.addingTimeInterval(-Double(durataSegnalazioneMin) * 60))
        var c = URLComponents(string: supabaseURL + "/rest/v1/segnalazioni")
        let f = { (x: Double) in String(format: "%.6f", x) }
        c?.queryItems = [
            URLQueryItem(name: "select", value: "id,lat,lon,stato,created_at"),
            URLQueryItem(name: "created_at", value: "gte." + da),
            URLQueryItem(name: "lat", value: "gte." + f(lat - dLat)), URLQueryItem(name: "lat", value: "lte." + f(lat + dLat)),
            URLQueryItem(name: "lon", value: "gte." + f(lon - dLon)), URLQueryItem(name: "lon", value: "lte." + f(lon + dLon)),
            URLQueryItem(name: "order", value: "created_at.desc"), URLQueryItem(name: "limit", value: "300")
        ]
        return c?.url
    }

    /// Posti liberi segnalati di recente entro il raggio (filtraSegnalazioni di core.js): se nello stesso
    /// punto (~15 m) c'è una segnalazione più recente, conta quella (anche se dice «occupato»).
    static func segnalazioni(_ dati: Data, lat: Double, lon: Double, raggio: Double, adesso: Date = Date()) throws -> [Segnalazione] {
        guard let lista = try JSONSerialization.jsonObject(with: dati) as? [[String: Any]] else { return [] }
        let limite = Double(durataSegnalazioneMin) * 60
        struct Voce { var lat: Double; var lon: Double; var libero: Bool; var quando: Date }
        let recenti: [Voce] = lista.compactMap { o in
            guard let la = numero(o["lat"]), let lo = numero(o["lon"]),
                  let s = o["created_at"] as? String, let quando = dataISO(s) else { return nil }
            let eta = adesso.timeIntervalSince(quando)
            guard eta <= limite, eta >= -60, Logica.distanza(lat, lon, la, lo) <= raggio else { return nil }
            return Voce(lat: la, lon: lo, libero: o["stato"] as? String == "libero", quando: quando)
        }.sorted { $0.quando > $1.quando }
        var tenute: [Voce] = []
        for s in recenti where !tenute.contains(where: { Logica.distanza($0.lat, $0.lon, s.lat, s.lon) < 15 }) {
            tenute.append(s)
        }
        return tenute.filter(\.libero).map {
            Segnalazione(lat: $0.lat, lon: $0.lon, distanza: Logica.distanza(lat, lon, $0.lat, $0.lon),
                         minutiFa: max(0, Int(adesso.timeIntervalSince($0.quando) / 60)))
        }.sorted { $0.distanza < $1.distanza }
    }

    static func eta(_ minuti: Int) -> String {
        if minuti < 1 { return "adesso" }
        return minuti == 1 ? "1 min fa" : "\(minuti) min fa"
    }

    /// Minuti a piedi (circa 4,8 km/h), come la web app.
    static func minutiAPiedi(_ m: Double) -> Int { max(1, Int((m / 80).rounded())) }

    static func titolo(_ p: Parcheggio) -> String { p.nome ?? p.tipo }

    static func posti(_ p: Parcheggio) -> String? {
        guard let c = p.capienza else { return nil }
        return (p.capienzaStimata ? "circa " : "") + (c == 1 ? "1 posto" : "\(c) posti")
    }

    /// «Gratuito · 120 posti · coperto»
    static func riassunto(_ p: Parcheggio) -> String {
        var parti = [p.tariffa.nome]
        if let s = posti(p) { parti.append(s) }
        if p.nome != nil && p.tipo != "Parcheggio" { parti.append(p.tipo.lowercased()) }
        return parti.joined(separator: " · ")
    }
}
