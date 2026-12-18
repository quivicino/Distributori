import CarPlay
import MapKit

/// Ricerca «Dove vai?» di CarPlay, comune alle tre sezioni: «Lungo il percorso» di Distributori e Colonnine,
/// «A destinazione» di Parcheggi. Cerca i luoghi con le mappe di Apple, preferendo quelli vicini.
@MainActor
final class RicercaDestinazione: NSObject, CPSearchTemplateDelegate {
    let template = CPSearchTemplate()
    /// Il luogo scelto nella lista dei risultati
    var scelto: ((MKMapItem) -> Void)?

    override init() {
        super.init()
        template.delegate = self
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                                    completionHandler: @escaping ([CPListItem]) -> Void) {
        Task { @MainActor in completionHandler(await Self.luoghi(searchText)) }
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                                    completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            if let luogo = item.userInfo as? MKMapItem { self.scelto?(luogo) }
            completionHandler()
        }
    }

    private static func luoghi(_ testo: String) async -> [CPListItem] {
        let testo = testo.trimmingCharacters(in: .whitespaces)
        guard testo.count >= 3 else { return [] }
        let richiesta = MKLocalSearch.Request()
        richiesta.naturalLanguageQuery = testo
        if let qui = Posizione.condivisa.ultima {
            richiesta.region = MKCoordinateRegion(center: qui.coordinate, latitudinalMeters: 300_000, longitudinalMeters: 300_000)
        }
        guard let risposta = try? await MKLocalSearch(request: richiesta).start() else { return [] }
        return risposta.mapItems.prefix(8).map { luogo in
            let p = luogo.placemark
            let dettaglio = [p.thoroughfare, p.locality, p.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            let voce = CPListItem(text: luogo.name ?? testo, detailText: dettaglio.isEmpty ? nil : dettaglio)
            voce.userInfo = luogo
            return voce
        }
    }

    /// Percorso in auto dalle mappe di Apple, come tracciato per cercare lungo la strada. nil se non si trova.
    static func tracciato(da qui: CLLocation, verso luogo: MKMapItem) async -> Percorso? {
        let richiesta = MKDirections.Request()
        richiesta.source = MKMapItem(placemark: MKPlacemark(coordinate: qui.coordinate))
        richiesta.destination = luogo
        richiesta.transportType = .automobile
        if Preferenze.evitaAutostrade { richiesta.highwayPreference = .avoid }
        guard let strada = try? await MKDirections(request: richiesta).calculate().routes.first else { return nil }
        let linea = strada.polyline
        var coordinate = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: linea.pointCount)
        linea.getCoordinates(&coordinate, range: NSRange(location: 0, length: linea.pointCount))
        return Percorso(coordinate.map { Percorso.Punto(lat: $0.latitude, lon: $0.longitude) })
    }
}

/// Pagina iniziale delle sezioni su CarPlay (scelta in «Scelte», uguale per le tre sezioni).
enum PaginaIniziale: String, CaseIterable {
    /// Mappa + menu sugli schermi grandi, Elenco sugli altri
    case automatica
    case elenco
    case mappa

    var nome: String {
        switch self {
        case .automatica: return "Automatica"
        case .elenco: return "Elenco"
        case .mappa: return "Mappa + menu"
        }
    }

    private static let chiave = "carplay.paginaIniziale"

    static var scelta: PaginaIniziale {
        get { PaginaIniziale(rawValue: UserDefaults.standard.string(forKey: chiave) ?? "") ?? .automatica }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: chiave) }
    }

    /// Larghezza minima dello schermo dell'auto, in pixel, per la Mappa + menu in automatico.
    static let pixelSchermoGrande: CGFloat = 1600

    /// Larghezza e altezza dello schermo dell'auto in pixel (il lato lungo prima).
    @MainActor static func pixel(_ scena: CPTemplateApplicationScene) -> (Int, Int) {
        let s = scena.carWindow.screen.nativeBounds.size
        return (Int(max(s.width, s.height)), Int(min(s.width, s.height)))
    }

    /// true: la sezione parte dalla Mappa con i punti numerati (Elenco e Scelte dal menu in alto).
    @MainActor static func conMappa(_ scena: CPTemplateApplicationScene) -> Bool {
        switch scelta {
        case .elenco: return false
        case .mappa: return true
        case .automatica: return CGFloat(pixel(scena).0) >= pixelSchermoGrande
        }
    }

    /// Sezione «Pagina iniziale» della pagina Scelte. `cambiata(true)`: la sezione va riaperta con l'altra pagina;
    /// `cambiata(false)`: basta aggiornare le spunte.
    @MainActor static func sezioneScelte(_ scena: CPTemplateApplicationScene, cambiata: @escaping (Bool) -> Void) -> CPListSection {
        let (larghezza, altezza) = pixel(scena)
        let voci = allCases.map { p -> CPListItem in
            let dettaglio: String? = p == .automatica
                ? "Ora \(conMappaAutomatica(larghezza) ? "Mappa + menu" : "Elenco") · schermo \(larghezza)×\(altezza)"
                : nil
            let v = CPListItem(text: p.nome, detailText: dettaglio, image: Disegni.spunta(scelta == p))
            v.handler = { _, fatto in
                Task { @MainActor in
                    let prima = conMappa(scena)
                    scelta = p
                    fatto()
                    cambiata(prima != conMappa(scena))
                }
            }
            return v
        }
        return CPListSection(items: voci, header: "Pagina iniziale", sectionIndexTitle: nil)
    }

    private static func conMappaAutomatica(_ larghezza: Int) -> Bool { CGFloat(larghezza) >= pixelSchermoGrande }
}
