import CarPlay
import MapKit

/// Ricerca «Dove vai?» di CarPlay, comune alle tre sezioni: «Lungo il percorso» di Distributori e Colonnine,
/// «A destinazione» di Parcheggi. Cerca i luoghi con le mappe di Apple, preferendo quelli vicini.
@MainActor
final class RicercaDestinazione: NSObject, CPSearchTemplateDelegate {
    /// Una schermata di ricerca nuova a ogni apertura (riusare la stessa a volte lasciava la tastiera senza risposta).
    /// Nota: con l'auto in movimento CarPlay limita la tastiera per sicurezza, è una regola di Apple.
    private(set) var template = CPSearchTemplate()
    /// Il luogo scelto nella lista dei risultati
    var scelto: ((MKMapItem) -> Void)?
    private var ricerca: Task<Void, Never>?

    override init() {
        super.init()
        template.delegate = self
    }

    /// La schermata da aprire: sempre nuova, con la casella vuota.
    func nuova() -> CPSearchTemplate {
        ricerca?.cancel()
        template = CPSearchTemplate()
        template.delegate = self
        return template
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                                    completionHandler: @escaping ([CPListItem]) -> Void) {
        Task { @MainActor in
            // conta solo l'ultima lettera scritta: le ricerche precedenti si fermano
            self.ricerca?.cancel()
            self.ricerca = Task { @MainActor in
                let voci = await Self.luoghi(searchText)
                completionHandler(Task.isCancelled ? [] : voci)
            }
        }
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
        // Nelle app CarPlay a modelli carWindow e il suo schermo valgono 0×0: si cerca lo schermo CarPlay
        // fra quelli collegati all'iPhone; se manca, la finestra dell'auto.
        let carplay = UIScreen.screens.first { $0.traitCollection.userInterfaceIdiom == .carPlay }
        let schermo = carplay.map { CGSize(width: $0.bounds.width * $0.scale, height: $0.bounds.height * $0.scale) }
        let scala = max(1, scena.interfaceController.carTraitCollection.displayScale)
        let finestra = CGSize(width: scena.carWindow.bounds.width * scala, height: scena.carWindow.bounds.height * scala)
        NSLog("QUICAR_SCHERMO carplay=\(String(describing: schermo)) finestra=\(finestra) schermi=\(UIScreen.screens.map { "\($0.bounds) x\($0.scale) \($0.traitCollection.userInterfaceIdiom.rawValue)" })")
        let s = (schermo?.width ?? 0) > 0 ? schermo! : finestra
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
            // la pagina attuale nel testo della riga (il testo piccolo sotto non sempre si vede)
            let testo = p == .automatica ? "Automatica (ora \(conMappaAutomatica(larghezza) ? "Mappa + menu" : "Elenco"))" : p.nome
            let v = CPListItem(text: testo, detailText: nil, image: Disegni.spunta(scelta == p))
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
        return CPListSection(items: voci, header: "Pagina iniziale · schermo \(larghezza)×\(altezza)", sectionIndexTitle: nil)
    }

    private static func conMappaAutomatica(_ larghezza: Int) -> Bool { CGFloat(larghezza) >= pixelSchermoGrande }
}
