import Foundation

/// Scelte dell'utente, salvate sul telefono e condivise tra iPhone e CarPlay.
/// I valori iniziali sono quelli di config.js della web app.
struct Preferenze: Equatable {
    var carburante: Carburante
    var modo: Modo
    var raggioMetri: Double

    static let raggiDisponibili: [Double] = [2_000, 5_000, 10_000, 20_000]

    private static let archivio = UserDefaults.standard

    static var attuali: Preferenze {
        get {
            let raggio = archivio.double(forKey: "raggioMetri")
            return Preferenze(
                carburante: Carburante(rawValue: archivio.string(forKey: "carburante") ?? "") ?? .benzina,
                modo: Modo(rawValue: archivio.string(forKey: "modo") ?? "") ?? .selfService,
                raggioMetri: raggio > 0 ? raggio : 5_000
            )
        }
        set {
            archivio.set(newValue.carburante.rawValue, forKey: "carburante")
            archivio.set(newValue.modo.rawValue, forKey: "modo")
            archivio.set(newValue.raggioMetri, forKey: "raggioMetri")
        }
    }

    // MARK: Allineamento con la web app dell'iPhone
    // La web app salva le scelte nel suo localStorage (chiavi "distributori.*"). Ogni volta che cambiano le
    // manda qui (WebAppViewController, "quiCarPreferenze"), così Siri, i Comandi Rapidi e CarPlay usano
    // lo stesso carburante, modo, raggio, pausa e distanza dalla strada dei pulsanti dell'app. Al contrario,
    // quando la pagina si apre, `scriptPerWebApp` le riporta nel localStorage (per le scelte fatte su CarPlay).

    /// Pausa in secondi prima di «Ti porto lì?» scelta nell'app (menu «Ti porto lì?»: no, 0, 3, 5, 10).
    static var pausaDomanda: Int {
        let v = archivio.string(forKey: "domanda") ?? "3"
        return Int(v) ?? 3     // "no": nell'app non chiede; nei comandi la domanda c'è sempre, con la pausa standard
    }

    /// Distanza massima dalla strada scelta nel modulo Percorso dell'app (metri).
    static var fasciaPercorso: Double {
        let v = archivio.double(forKey: "fasciaPercorso")
        return v > 0 ? v : 1_000
    }

    /// CarPlay: legge ad alta voce la scheda dopo «€ Più basso» e «Più vicino» (scelta nella lista Carburante).
    static var letturaCarPlay: Bool {
        get { archivio.object(forKey: "letturaCarPlay") as? Bool ?? true }
        set { archivio.set(newValue, forKey: "letturaCarPlay") }
    }

    /// Marchi scelti nel menu MARCHI della web app (nil = tutti). Valgono per Siri, Comandi Rapidi e CarPlay.
    static var marchi: Set<String>? { Logica.leggiMarchi(archivio.string(forKey: "marchi")) }

    /// «Evita autostrade» del modulo Percorso dell'app.
    static var evitaAutostrade: Bool { archivio.bool(forKey: "evitaAutostrade") }

    /// Riceve le scelte dalla web app.
    static func daWebApp(_ dati: [String: Any]) {
        var pref = attuali
        if let c = (dati["carburante"] as? String).flatMap(Carburante.init(rawValue:)) { pref.carburante = c }
        if let m = (dati["modo"] as? String).flatMap(Modo.init(rawValue:)) { pref.modo = m }
        if let r = Double("\(dati["raggio"] ?? "")"), r > 0 { pref.raggioMetri = r }
        if pref != attuali { attuali = pref }
        if let d = dati["domanda"] as? String { archivio.set(d, forKey: "domanda") }
        if let f = Double("\(dati["percFascia"] ?? "")"), f > 0 { archivio.set(f, forKey: "fasciaPercorso") }
        if let e = dati["percEvita"] { archivio.set("\(e)" == "1" || "\(e)" == "true", forKey: "evitaAutostrade") }
        if let m = dati["marchi"] as? String { archivio.set(m, forKey: "marchi") }
    }

    /// Script eseguito prima della web app: le dà le scelte salvate qui (se ce ne sono).
    static var scriptPerWebApp: String {
        guard archivio.string(forKey: "carburante") != nil else { return "" }
        let pref = attuali
        var valori = ["carburante": pref.carburante.rawValue, "modo": pref.modo.rawValue]
        // Il menu del raggio della web app ha 1, 2, 5 e 10 km; CarPlay ha anche 20 km.
        if [1_000, 2_000, 5_000, 10_000].contains(pref.raggioMetri) { valori["raggio"] = String(Int(pref.raggioMetri)) }
        let righe = valori.map { "localStorage.setItem('distributori.\($0.key)', '\($0.value)');" }.joined(separator: " ")
        return "try { \(righe) } catch (e) {}"
    }

    /// Per esempio "Benzina self"
    var descrizione: String { "\(carburante.nome) \(modo.nome.lowercased())" }
}
