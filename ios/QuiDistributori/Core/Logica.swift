import Foundation

/// Logica pura, tradotta da core.js della web app: distanze, prezzi, fasce, testi.
/// Se cambi una regola in core.js, cambiala anche qui (i test in QuiDistributoriTests aiutano).
enum Logica {
    static let raggioTerra = 6_371_000.0

    static func distanza(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad
        let dLon = (lon2 - lon1) * rad
        let a = pow(sin(dLat / 2), 2) + cos(lat1 * rad) * cos(lat2 * rad) * pow(sin(dLon / 2), 2)
        return 2 * raggioTerra * asin(sqrt(a))
    }

    static func formattaDistanza(_ m: Double) -> String {
        if m < 1000 { return "\(Int((m / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", locale: Locale(identifier: "en_US_POSIX"), m / 1000)
            .replacingOccurrences(of: ".", with: ",")
    }

    static func formattaPrezzo(_ p: Double?) -> String {
        guard let p else { return "–" }
        return String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), p)
            .replacingOccurrences(of: ".", with: ",")
    }

    /// Minuti in auto, stima prudente in città (circa 30 km/h)
    static func minutiInAuto(_ m: Double) -> Int { max(1, Int((m / 500).rounded())) }

    // MARK: Prezzi

    static func prezzo(di impianto: Impianto, carburante: Carburante, modo: Modo) -> VocePrezzo? {
        let vuoleSelf = modo != .servito
        if let v = impianto.prezzi.first(where: { $0.categoria == carburante.rawValue && $0.isSelf == vuoleSelf }) { return v }
        // GPL e metano si fanno quasi sempre al servito: se manca il prezzo nel modo scelto, usa l'altro
        guard carburante == .gpl || carburante == .metano else { return nil }
        return impianto.prezzi.first { $0.categoria == carburante.rawValue }
    }

    /// true se il distributore ha almeno un prezzo per quel carburante (self o servito).
    static func vende(_ impianto: Impianto, _ carburante: Carburante) -> Bool {
        impianto.prezzi.contains { $0.categoria == carburante.rawValue }
    }

    /// Chi non comunica prezzi di GPL o metano non li vende: non lo mostriamo (come core.js).
    static func daMostrare(_ impianto: Impianto, _ carburante: Carburante) -> Bool {
        (carburante != .gpl && carburante != .metano) || vende(impianto, carburante)
    }

    /// Un prezzo più vecchio di questi giorni va sempre in fondo alle classifiche (config.js giorniInFondo).
    static let giorniInFondo = 10
    /// Un prezzo non aggiornato da più di questi giorni viene segnalato (config.js giorniPrezzoVecchio).
    static let giorniPrezzoVecchio = 7

    static func inFondo(_ d: Distributore, oggi: Date = Date()) -> Bool {
        guard let g = giorniDa(d.dataPrezzo, oggi: oggi) else { return false }
        return g > giorniInFondo
    }

    static func vecchio(_ d: Distributore, oggi: Date = Date()) -> Bool {
        guard let g = giorniDa(d.dataPrezzo, oggi: oggi) else { return false }
        return g > giorniPrezzoVecchio
    }

    static func tabellaPrezzi(_ impianto: Impianto) -> [RigaPrezzi] {
        var righe: [String: RigaPrezzi] = [:]
        var ordineInserimento: [String] = []
        for v in impianto.prezzi {
            let chiave = v.categoria == "X" ? "X:" + v.nome : v.categoria
            if righe[chiave] == nil {
                let nome = v.categoria == "X" ? v.nome : (Carburante(rawValue: v.categoria)?.nome ?? v.nome)
                righe[chiave] = RigaPrezzi(categoria: v.categoria, nome: nome)
                ordineInserimento.append(chiave)
            }
            if v.isSelf { righe[chiave]?.prezzoSelf = v.prezzo } else { righe[chiave]?.prezzoServito = v.prezzo }
            if let d = v.data, (righe[chiave]?.data ?? "") < d { righe[chiave]?.data = d }
        }
        let ordine = ["B", "G", "L", "M", "X"]
        return ordineInserimento.compactMap { righe[$0] }.sorted {
            let a = ordine.firstIndex(of: $0.categoria) ?? ordine.count
            let b = ordine.firstIndex(of: $1.categoria) ?? ordine.count
            return a != b ? a < b : $0.nome.localizedCompare($1.nome) == .orderedAscending
        }
    }

    // MARK: Distributori nel raggio

    static func prepara(_ lista: [Impianto], lat: Double, lon: Double, raggio: Double,
                        carburante: Carburante, modo: Modo) -> [Distributore] {
        var out: [Distributore] = []
        for imp in lista {
            let dist = distanza(lat, lon, imp.lat, imp.lon)
            if dist > raggio || !daMostrare(imp, carburante) { continue }
            let p = prezzo(di: imp, carburante: carburante, modo: modo)
            out.append(Distributore(impianto: imp, distanza: dist, prezzo: p?.prezzo, dataPrezzo: p?.data, fascia: .nd, prezzoSelf: p?.isSelf))
        }
        return classifica(out)
    }

    /// "economico" il terzo più basso, "caro" il terzo più alto, "medio" il resto, "nd" senza prezzo.
    /// Le soglie si calcolano sui prezzi recenti: quelli più vecchi di `giorniInFondo` giorni non le spostano.
    static func classifica(_ lista: [Distributore], oggi: Date = Date()) -> [Distributore] {
        let tutti = lista.filter { $0.prezzo != nil }
        let recenti = tutti.filter { !inFondo($0, oggi: oggi) }
        let prezzi = (recenti.isEmpty ? tutti : recenti).compactMap(\.prezzo).sorted()
        let n = prezzi.count
        guard n > 0 else { return lista }
        let minimo = prezzi[0], massimo = prezzi[n - 1]
        let soglia1 = prezzi[(n - 1) / 3]
        let soglia2 = prezzi[Int((2.0 * Double(n - 1) / 3.0).rounded(.up))]
        return lista.map { d in
            var d = d
            guard let p = d.prezzo else { return d }
            if massimo - minimo < 0.0005 { d.fascia = p <= minimo + 0.0005 ? .economico : .caro }
            else if p <= soglia1 { d.fascia = .economico }
            else if p >= soglia2 && p > soglia1 { d.fascia = .caro }
            else { d.fascia = .medio }
            return d
        }
    }

    // MARK: Pulsanti, Siri e Comandi Rapidi (stesse regole della web app)

    /// Solo i prezzi recenti, se ce ne sono; altrimenti tutti quelli con prezzo (come conPrezzoRecente in app.js).
    static func conPrezzoRecente(_ lista: [Distributore], oggi: Date = Date()) -> [Distributore] {
        let tutti = lista.filter { $0.prezzo != nil }
        let recenti = tutti.filter { !inFondo($0, oggi: oggi) }
        return recenti.isEmpty ? tutti : recenti
    }

    /// Pulsante «Prezzo più basso»: il più economico tra i prezzi recenti; a parità di prezzo il più vicino
    /// (sul percorso: il più vicino alla strada).
    static func piuEconomico(_ lista: [Distributore], oggi: Date = Date()) -> Distributore? {
        conPrezzoRecente(lista, oggi: oggi).min { a, b in a.prezzo! != b.prezzo! ? a.prezzo! < b.prezzo! : a.distanza < b.distanza }
    }

    /// Pulsante «Il più vicino»: il più vicino tra quelli con il prezzo recente del carburante scelto.
    static func piuVicino(_ lista: [Distributore], oggi: Date = Date()) -> Distributore? {
        conPrezzoRecente(lista, oggi: oggi).min { $0.distanza < $1.distanza }
    }

    /// Prezzo detto a voce, come prezzoParlato in app.js: «1 virgola 789», così la voce dice
    /// «uno virgola settecentottantanove» e non «uno virgola sette otto nove».
    static func prezzoParlato(_ p: Double) -> String {
        let testo = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), p)
        let parti = testo.split(separator: ".").map(String.init)
        let intero = parti[0], dec = Array(parti.count > 1 ? parti[1] : "000")
        let resto = String(String(dec).drop(while: { $0 == "0" }))
        if resto.isEmpty { return "\(intero) virgola zero" }
        return "\(intero) virgola " + String(repeating: "zero ", count: dec.count - resto.count) + resto
    }

    /// Distanza detta a voce, come distanzaParlata in app.js: "430 metri", "2,3 chilometri".
    static func distanzaParlata(_ m: Double) -> String {
        if m < 1000 { return "\(Int((m / 10).rounded()) * 10) metri" }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), m / 1000)
            .replacingOccurrences(of: ".", with: ",") + " chilometri"
    }

    /// Il testo letto all'apertura del riquadro del distributore: identico a quello di popupDistributore in app.js.
    /// `km` è il chilometro del percorso, se il distributore è lungo una strada.
    static func voceRiquadro(_ d: Distributore, preferenze: Preferenze, km: Double? = nil, oggi: Date = Date()) -> String {
        var voce = [titolo(d.impianto) + ".", indirizzo(d.impianto) + "."]
        var modoTesto = preferenze.modo == .servito ? "servito" : "self"
        let nome = preferenze.carburante.nome
        if let p = d.prezzo {
            if let s = d.prezzoSelf { modoTesto = s ? "self" : "servito" }
            voce.append("\(nome) \(modoTesto): \(prezzoParlato(p)) euro al \(preferenze.carburante.unita == "kg" ? "chilo" : "litro").")
            if d.fascia == .economico { voce.append("Tra i più economici in zona.") }
            else if d.fascia == .caro { voce.append("Tra i più cari in zona.") }
            if vecchio(d, oggi: oggi), let g = giorniDa(d.dataPrezzo, oggi: oggi) {
                voce.append("Attenzione: prezzo non aggiornato da \(g) giorni.")
            }
        } else {
            voce.append("Nessun prezzo \(modoTesto) per \(nome.lowercased()).")
        }
        if let km {
            voce.append(distanzaParlata(d.distanza) + " dalla strada, al chilometro \(Int(km.rounded())) del percorso.")
        } else {
            voce.append(distanzaParlata(d.distanza) + ".")
        }
        return voce.joined(separator: " ")
    }

    /// Frase letta dopo i pulsanti e da Siri: "Il più economico." + il testo del riquadro, come nella web app.
    static func fraseComando(_ d: Distributore, preferenze: Preferenze, piuVicino: Bool, oggi: Date = Date()) -> String {
        (piuVicino ? introVicino : introEconomico) + " " + voceRiquadro(d, preferenze: preferenze, oggi: oggi)
    }
    /// Come RISPOSTA_SI in app.js: «sì», «si», «certo», «ok», «vai», «andiamo», «portami»…
    static func rispostaSi(_ testo: String) -> Bool {
        let schema = "(^|[^a-zà-ù])(s[iì]|certo|ok|okay|vai|andiamo|portami|perfetto|volentieri)(?![a-zà-ù])"
        return testo.range(of: schema, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let introEconomico = "Il più economico."
    static let introVicino = "Il più vicino."
    static let domanda = "Ti porto lì?"
    static let domandaTappa = "Ti porto lì e poi a destinazione?"
    static let risposta = "Ti porto lì."
    static let rispostaTappa = "Ti porto lì e poi a destinazione."

    /// Come l'elenco della web app ordinato per prezzo: prima i prezzi recenti dal più economico, poi quelli
    /// più vecchi di `giorniInFondo` giorni, in fondo chi non ha il prezzo; a parità di prezzo il più vicino.
    static func ordinaPerPrezzo(_ lista: [Distributore], oggi: Date = Date()) -> [Distributore] {
        lista.sorted { a, b in
            switch (a.prezzo, b.prezzo) {
            case let (pa?, pb?):
                let fa = inFondo(a, oggi: oggi), fb = inFondo(b, oggi: oggi)
                if fa != fb { return !fa }
                return pa != pb ? pa < pb : a.distanza < b.distanza
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a.distanza < b.distanza
            }
        }
    }

    /// Nomi delle tessere del sito che coprono il cerchio di ricerca.
    static func tessereNelRaggio(lat: Double, lon: Double, raggio: Double, passo: Double) -> [String] {
        let dLat = raggio / 111_320
        let dLon = raggio / (111_320 * cos(lat * .pi / 180))
        var nomi: [String] = []
        let i0 = Int(floor((lat - dLat) / passo)), i1 = Int(floor((lat + dLat) / passo))
        let j0 = Int(floor((lon - dLon) / passo)), j1 = Int(floor((lon + dLon) / passo))
        for i in i0...i1 {
            for j in j0...j1 { nomi.append("t_\(i)_\(j).json") }
        }
        return nomi
    }

    // MARK: Date

    private static let formatoData: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Rome")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    static func data(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        return formatoData.date(from: String(iso.prefix(16)))
    }

    /// Giorni di calendario trascorsi dalla data del prezzo a "oggi".
    static func giorniDa(_ iso: String?, oggi: Date = Date()) -> Int? {
        guard let d = data(iso) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Rome") ?? .current
        return cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: oggi)).day
    }

    static func quando(_ iso: String?, oggi: Date = Date()) -> String {
        guard let g = giorniDa(iso, oggi: oggi), let d = data(iso) else { return "data non indicata" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Rome") ?? .current
        let c = cal.dateComponents([.hour, .minute, .day, .month], from: d)
        let ora = "\(c.hour ?? 0):" + String(format: "%02d", c.minute ?? 0)
        if g <= 0 { return "oggi alle " + ora }
        if g == 1 { return "ieri alle " + ora }
        return "\(g) giorni fa (\(c.day ?? 0)/\(c.month ?? 0))"
    }

    // MARK: Marchi

    /// Gruppi del menu MARCHI della web app, nell'ordine del menu (core.js MARCHI).
    static let marchi = ["eni", "ip", "q8", "esso", "tamoil", "bianche", "altri"]

    private static func trova(_ schema: String, in testo: String) -> Bool {
        testo.range(of: schema, options: .regularExpression) != nil
    }

    /// Gruppo del marchio dalla "bandiera" del MIMIT ("Agip Eni" → "eni", "Api-Ip" → "ip"…). Come core.js.
    static func gruppoMarchio(_ bandiera: String) -> String {
        let b = bandiera.trimmingCharacters(in: .whitespaces).lowercased()
        if b.isEmpty || b.contains("pompe bianche") { return "bianche" }
        if trova("\\b(agip|eni|enilive)\\b", in: b) { return "eni" }
        if trova("\\b(api|ip)\\b", in: b) { return "ip" }
        if trova("\\bq8", in: b) { return "q8" }
        if trova("\\besso\\b", in: b) { return "esso" }
        if b.contains("tamoil") { return "tamoil" }
        return "altri"
    }

    /// "eni,ip" → insieme dei gruppi; vuoto o con tutti i gruppi = nessun filtro (nil).
    static func leggiMarchi(_ testo: String?) -> Set<String>? {
        let ids = Set((testo ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { marchi.contains($0) })
        return !ids.isEmpty && ids.count < marchi.count ? ids : nil
    }

    /// Solo i distributori dei marchi scelti. Dopo `classifica`: i colori restano quelli di tutta la zona.
    static func soloMarchi(_ lista: [Distributore], _ scelti: Set<String>?) -> [Distributore] {
        guard let scelti else { return lista }
        return lista.filter { scelti.contains(gruppoMarchio($0.impianto.bandiera)) }
    }

    // MARK: Testi

    /// Nome da mostrare: il marchio, oppure il nome dell'impianto per le "pompe bianche".
    static func titolo(_ imp: Impianto) -> String {
        let b = imp.bandiera.trimmingCharacters(in: .whitespaces)
        if b.isEmpty || b.lowercased().contains("pompe bianche") {
            return capitalizza(imp.nomeImpianto.isEmpty ? "Distributore" : imp.nomeImpianto)
        }
        return b
    }

    private static let paroleMinuscole: Set<String> = [
        "di", "de", "del", "dei", "degli", "della", "delle", "dello", "da", "dal", "dalla",
        "al", "alla", "e", "ed", "in", "sul", "sulla", "per"
    ]

    /// Da "VIA DELLA REPUBBLICA" a "Via della Repubblica"; il testo già misto resta com'è.
    static func capitalizza(_ testo: String) -> String {
        let s = testo.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s == s.uppercased() else { return s }
        let separatori: Set<Character> = ["'", "’", ".", "-", "/", "("]
        var out = ""
        var maiuscola = true
        for ch in s.lowercased() {
            if maiuscola && ch.isLetter { out += String(ch).uppercased() } else { out.append(ch) }
            maiuscola = ch.isWhitespace || separatori.contains(ch)
        }
        var parole = out.components(separatedBy: " ")
        if parole.count > 2 {
            for k in 1..<(parole.count - 1) where paroleMinuscole.contains(parole[k].lowercased()) {
                parole[k] = parole[k].lowercased()
            }
        }
        return parole.joined(separator: " ")
    }

    static func indirizzo(_ imp: Impianto) -> String {
        let via = capitalizza(imp.via)
        let comune = capitalizza(imp.comune) + (imp.provincia.isEmpty ? "" : " (\(imp.provincia))")
        return [via, comune].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ")
    }
}
