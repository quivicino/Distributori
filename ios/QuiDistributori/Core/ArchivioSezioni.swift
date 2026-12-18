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
        try await colonnine { passo in Logica.tessereNelRaggio(lat: lat, lon: lon, raggio: raggio, passo: passo) }
    }

    /// Colonnine delle tessere scelte in base al passo della griglia (per esempio quelle lungo un percorso).
    func colonnine(scegli: (Double) -> [String]) async throws -> [Colonnina] {
        if indice == nil || Date().timeIntervalSince(indiceLetto) > 15 * 60 {
            let dati = try await Rete.scarica(Colonnine.dati.appendingPathComponent("indice.json"), timeout: 10)
            let nuovo = try JSONDecoder().decode(Indice.self, from: dati)
            if indice == nil || nuovo.aggiornato != indice?.aggiornato { tessere.removeAll() }
            indice = nuovo
            indiceLetto = Date()
        }
        let esistenti = Set(indice?.tessere ?? [])
        let nomi = scegli(indice?.passo ?? 0.25).filter { esistenti.contains($0) }
        for nome in nomi where tessere[nome] == nil {
            let dati = try await Rete.scarica(Colonnine.dati.appendingPathComponent(nome), timeout: 15)
            tessere[nome] = try Colonnine.tessera(dati)
        }
        return nomi.flatMap { tessere[$0] ?? [] }
    }
}

/// Parcheggi di OpenStreetMap (tessere del sito di Qui Parking, Overpass di riserva) e posti liberi segnalati.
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
        // Prima i parcheggi salvati ogni settimana nel sito di Qui Parking (come Android Auto), poi Overpass
        let dati: Data
        do {
            guard let dalSito = try await dalSito(lat: lat, lon: lon, raggio: raggio + 150) else { throw Rete.Errore.rispostaNonValida }
            dati = dalSito
        } catch {
            dati = try await overpass(lat: lat, lon: lon, raggio: raggio + 150)
        }
        return (try Parcheggi.analizza(dati, lat: lat, lon: lon, raggio: raggio), segnalazioni)
    }

    // MARK: Tessere del sito di Qui Parking

    private var indiceSito: Parcheggi.IndiceSito?
    private var indiceLetto = Date.distantPast
    private var tessereSito: [String: Data] = [:]
    private let seiOre: TimeInterval = 6 * 3600

    /// Copia sul telefono (cartella Caches): indice e tessere non si riscaricano a ogni avvio.
    private lazy var cartella: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let c = base.appendingPathComponent("parcheggi", isDirectory: true)
        try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
        return c
    }()

    private func fileDisco(_ nome: String) -> URL? {
        cartella?.appendingPathComponent(nome.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression))
    }

    private func leggiDisco(_ nome: String, piuRecenteDi eta: TimeInterval? = nil) -> Data? {
        guard let f = fileDisco(nome) else { return nil }
        if let eta, let data = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(data) > eta { return nil }
        return try? Data(contentsOf: f)
    }

    private func scriviDisco(_ nome: String, _ dati: Data) {
        guard let f = fileDisco(nome) else { return }
        try? dati.write(to: f, options: .atomic)
    }

    /// Tiene solo l'indice e le tessere della versione attuale.
    private func tieniVersione(_ versione: String) {
        guard let c = cartella, let prefisso = fileDisco(versione + "_")?.lastPathComponent,
              let file = try? FileManager.default.contentsOfDirectory(atPath: c.path) else { return }
        for f in file where !f.hasPrefix("indice") && !f.hasPrefix(prefisso) {
            try? FileManager.default.removeItem(at: c.appendingPathComponent(f))
        }
    }

    /// L'indice di tutta Italia è grande: si legge una volta, si tiene sul telefono e si riscarica dopo 6 ore.
    private func leggiIndiceSito() async throws -> Parcheggi.IndiceSito {
        if let i = indiceSito, Date().timeIntervalSince(indiceLetto) < seiOre { return i }
        let dati: Data
        if indiceSito == nil, let salvato = leggiDisco("indice.json", piuRecenteDi: seiOre) {
            dati = salvato
        } else {
            do {
                dati = try await Rete.scarica(Parcheggi.sitoOSM.appendingPathComponent("indice.json"), timeout: 20)
                scriviDisco("indice.json", dati)
            } catch {
                if let i = indiceSito { indiceLetto = Date(); return i }
                guard let vecchio = leggiDisco("indice.json") else { throw error }
                dati = vecchio
            }
        }
        let nuovo = try Parcheggi.leggiIndiceSito(dati)
        if nuovo.versione != indiceSito?.versione {
            tessereSito.removeAll()
            tieniVersione(nuovo.versione)
        }
        indiceSito = nuovo
        indiceLetto = Date()
        return nuovo
    }

    /// Parcheggi dal sito di Qui Parking, o nil se il punto è fuori dalle zone salvate.
    private func dalSito(lat: Double, lon: Double, raggio: Double) async throws -> Data? {
        let ind = try await leggiIndiceSito()
        guard let nomi = Parcheggi.tessereDalSito(ind, lat: lat, lon: lon, raggio: raggio) else { return nil }
        var daScaricare: [(nome: String, file: String)] = []
        for nome in nomi where tessereSito[nome] == nil {
            let file = ind.versione + "_" + nome
            if let d = leggiDisco(file) { tessereSito[nome] = d } else { daScaricare.append((nome, file)) }
        }
        // Tutte insieme, non una dopo l'altra (un raggio di 5 km sono decine di tessere)
        let base = Parcheggi.sitoOSM
        let arrivate = try await withThrowingTaskGroup(of: (String, String, Data).self) { gruppo in
            for (nome, file) in daScaricare {
                gruppo.addTask { (nome, file, try await Rete.scarica(base.appendingPathComponent(nome), timeout: 12)) }
            }
            var tutte: [(String, String, Data)] = []
            for try await t in gruppo { tutte.append(t) }
            return tutte
        }
        for (nome, file, dati) in arrivate {
            tessereSito[nome] = dati
            scriviDisco(file, dati)
        }
        return try Parcheggi.unisciTessere(nomi.compactMap { tessereSito[$0] })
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
