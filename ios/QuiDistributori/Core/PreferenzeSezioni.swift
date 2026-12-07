import Foundation

// Ogni sezione di Qui Car ricorda le sue scelte (chiavi separate sul telefono).
// Quale sezione si è aperta l'ultima volta invece non si ricorda: si riparte sempre da «Cosa cerchi?».
// Valori iniziali presi da config.js delle web app Qui Colonnine e Qui Parking.

/// Scelte della sezione Colonnine di ricarica.
struct PreferenzeColonnine: Equatable {
    var potenza: Potenza
    var raggioMetri: Double
    var perPrezzo: Bool

    static let raggiDisponibili: [Double] = [2_000, 5_000, 10_000, 20_000]
    private static let archivio = UserDefaults.standard

    static var attuali: PreferenzeColonnine {
        get {
            let r = archivio.double(forKey: "colonnine.raggioMetri")
            return PreferenzeColonnine(
                potenza: Potenza(rawValue: archivio.string(forKey: "colonnine.potenza") ?? "") ?? .tutte,
                raggioMetri: r > 0 ? r : 5_000,
                perPrezzo: archivio.object(forKey: "colonnine.perPrezzo") as? Bool ?? true)
        }
        set {
            archivio.set(newValue.potenza.rawValue, forKey: "colonnine.potenza")
            archivio.set(newValue.raggioMetri, forKey: "colonnine.raggioMetri")
            archivio.set(newValue.perPrezzo, forKey: "colonnine.perPrezzo")
        }
    }

    var descrizione: String { potenza == .tutte ? "Colonnine" : "Colonnine · \(potenza.nome)" }
}

/// Scelte della sezione Parcheggi.
struct PreferenzeParcheggi: Equatable {
    var filtro: FiltroParcheggi
    var raggioMetri: Double

    static let raggiDisponibili: [Double] = [500, 1_000, 2_000, 5_000]
    private static let archivio = UserDefaults.standard

    static var attuali: PreferenzeParcheggi {
        get {
            let r = archivio.double(forKey: "parcheggi.raggioMetri")
            return PreferenzeParcheggi(
                filtro: FiltroParcheggi(rawValue: archivio.string(forKey: "parcheggi.filtro") ?? "") ?? .tutti,
                raggioMetri: r > 0 ? r : 1_000)
        }
        set {
            archivio.set(newValue.filtro.rawValue, forKey: "parcheggi.filtro")
            archivio.set(newValue.raggioMetri, forKey: "parcheggi.raggioMetri")
        }
    }

    var descrizione: String {
        switch filtro {
        case .tutti: return "Parcheggi"
        case .gratuiti: return "Parcheggi gratuiti"
        case .coperti: return "Parcheggi coperti"
        }
    }
}
