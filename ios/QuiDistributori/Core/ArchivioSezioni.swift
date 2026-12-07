import Foundation

/// Scaricamenti comuni delle sezioni Colonnine e Parcheggi.
enum Rete {
    enum Errore: LocalizedError {
        case http(Int), rispostaNonValida
        var errorDescription: String? {
            switch self {
            case .http(let codice): return "Il server ha risposto con l'errore \(codice)"
            case .rispostaNonValida: return "Risposta non valida"
            }
        }
    }

    static func scarica(_ richiesta: URLRequest) async throws -> Data {
        var r = richiesta
        r.setValue("QuiCar/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (dati, risposta) = try await URLSession.shared.data(for: r)
        if let http = risposta as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Errore.http(http.statusCode) }
        return dati
    }

    static func scarica(_ url: URL, timeout: TimeInterval) async throws -> Data {
        var r = URLRequest(url: url)
        r.timeoutInterval = timeout
        r.cachePolicy = .reloadRevalidatingCacheData
        return try await scarica(r)
    }
}

/// Colonnine pubblicate dalla web app Qui Colonnine, con la stessa strategia di ArchivioPrezzi.
actor ArchivioColonnine {
    static let condiviso = ArchivioColonnine()

    private var indice: Indice?
    private var indiceLetto = Date.distantPast
    private var tessere: [String: [Colonnina]] = [:]

    func colonnine(lat: Double, lon: Double, raggio: Double) async throws -> [Colonnina] {
        if indice == nil || Date().timeIntervalSince(indiceLetto) > 15 * 60 {
            let dati = try await Rete.scarica(Colonnine.dati.appendingPathComponent("indice.json"), timeout: 10)
            let nuovo = try JSONDecoder().decode(Indice.self, from: dati)
            if indice == nil || nuovo.aggiornato != indice?.aggiornato { tessere.removeAll() }
            indice = nuovo
            indiceLetto = Date()
        }
        let esistenti = Set(indice?.tessere ?? [])
        let nomi = Logica.tessereNelRaggio(lat: lat, lon: lon, raggio: raggio, passo: indice?.passo ?? 0.25)
            .filter { esistenti.contains($0) }
        for nome in nomi where tessere[nome] == nil {
            let dati = try await Rete.scarica(Colonnine.dati.appendingPathComponent(nome), timeout: 15)
            tessere[nome] = try Colonnine.tessera(dati)
        }
        return nomi.flatMap { tessere[$0] ?? [] }
    }
}

/// Parcheggi di OpenStreetMap (server Overpass) e posti liberi segnalati con Qui Parking.
actor ArchivioParcheggi {
    static let condiviso = ArchivioParcheggi()

    private var serverBuono = 0
    private var ultimo: (chiave: String, quando: Date, dati: Data)?

    func cerca(lat: Double, lon: Double, raggio: Double) async throws -> ([Parcheggio], [Segnalazione]) {
        var segnalazioni: [Segnalazione] = []
        if let url = Parcheggi.indirizzoSegnalazioni(lat: lat, lon: lon, raggio: raggio) {
            var r = URLRequest(url: url)
            r.timeoutInterval = 10
            r.setValue(Parcheggi.supabaseChiave, forHTTPHeaderField: "apikey")
            if let dati = try? await Rete.scarica(r) {
                segnalazioni = (try? Parcheggi.segnalazioni(dati, lat: lat, lon: lon, raggio: raggio)) ?? []
            }
        }
        let dati = try await overpass(lat: lat, lon: lon, raggio: raggio + 150)
        return (try Parcheggi.analizza(dati, lat: lat, lon: lon, raggio: raggio), segnalazioni)
    }

    /// Prova i server uno dopo l'altro, partendo da quello che ha risposto l'ultima volta.
    private func overpass(lat: Double, lon: Double, raggio: Double) async throws -> Data {
        let chiave = String(format: "%.3f,%.3f,%.0f", lat, lon, raggio)
        if let u = ultimo, u.chiave == chiave, Date().timeIntervalSince(u.quando) < 600 { return u.dati }
        let query = Parcheggi.query(lat: lat, lon: lon, raggio: raggio)
        var permessi = CharacterSet.alphanumerics
        permessi.insert(charactersIn: "-._~")
        let corpo = "data=" + (query.addingPercentEncoding(withAllowedCharacters: permessi) ?? "")
        var errore: Error = Rete.Errore.rispostaNonValida
        let n = Parcheggi.overpass.count
        for k in 0..<n {
            let i = (serverBuono + k) % n
            guard let url = URL(string: Parcheggi.overpass[i]) else { continue }
            var r = URLRequest(url: url)
            r.httpMethod = "POST"
            r.timeoutInterval = 25
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = corpo.data(using: .utf8)
            do {
                let dati = try await Rete.scarica(r)
                guard let o = try JSONSerialization.jsonObject(with: dati) as? [String: Any], o["elements"] is [Any] else {
                    throw Rete.Errore.rispostaNonValida
                }
                serverBuono = i
                ultimo = (chiave, Date(), dati)
                return dati
            } catch {
                errore = error
            }
        }
        throw errore
    }
}
