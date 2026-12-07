import CarPlay
import CoreLocation
import MapKit

/// «500 m», «2 km»: per i raggi di ricerca.
func testoRaggio(_ m: Double) -> String { m < 1000 ? "\(Int(m)) m" : "\(Int(m / 1000)) km" }

/// Un punto da mostrare nelle sezioni Parcheggi e Colonnine (mappa, elenco e dettagli).
struct PuntoVicino {
    var titolo: String
    var testoElenco: String
    var testoMappa: String
    var etichetta: String
    var colore: UIColor
    var lat: Double
    var lon: Double
    var dettagli: [(String, String)]
    /// false: toccando la riga si apre subito il navigatore (posti liberi segnalati)
    var conDettagli = true
}

/// Base delle sezioni Parcheggi e Colonnine su CarPlay. Tre schede: Mappa (al massimo 12 punti,
/// limite di Apple), Elenco e Scelte. Segue la posizione e ricarica quando ti sposti o cambi le scelte.
@MainActor
class SezioneCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate {
    let scena: CPTemplateApplicationScene
    let controller: CPInterfaceController
    private let torna: () -> Void

    private var mappa: CPPointOfInterestTemplate!
    private var elenco: CPListTemplate!
    private(set) var scelte: CPListTemplate!
    private var osservatore: UUID?
    private var caricamento: Task<Void, Never>?
    private var centroRicerca: CLLocation?

    // Da riempire nelle sottoclassi
    var titolo: String { "" }
    var nomeElenco: String { "Elenco" }
    var iconaElenco: String { "list.bullet" }
    var nomeScelte: String { "Scelte" }
    var iconaScelte: String { "slider.horizontal.3" }
    var ricaricaDopoMetri: Double { 300 }
    var testoSenzaPosizione: String { "" }
    var testoErrore: String { "Dati non raggiungibili" }
    /// Scarica i punti attorno al centro; il testo è il messaggio da mostrare se non ce ne sono.
    func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) { ([], "") }
    func sezioniScelte() -> [CPListSection] { [] }

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController, torna: @escaping () -> Void) {
        self.scena = scena
        self.controller = controller
        self.torna = torna
        super.init()
    }

    func avvia() {
        mappa = CPPointOfInterestTemplate(title: titolo, pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self
        mappa.tabTitle = "Mappa"
        mappa.tabImage = UIImage(systemName: "map")
        mappa.leadingNavigationBarButtons = [SceltaCarPlay.pulsanteScelta(torna)]
        mappa.trailingNavigationBarButtons = [CPBarButton(title: "Qui") { [weak self] _ in
            Task { @MainActor in self?.ricarica() }
        }]

        elenco = CPListTemplate(title: titolo, sections: [])
        elenco.tabTitle = nomeElenco
        elenco.tabImage = UIImage(systemName: iconaElenco)
        elenco.emptyViewTitleVariants = ["Cerco…"]
        elenco.leadingNavigationBarButtons = [SceltaCarPlay.pulsanteScelta(torna)]

        scelte = CPListTemplate(title: nomeScelte, sections: [])
        scelte.tabTitle = nomeScelte
        scelte.tabImage = UIImage(systemName: iconaScelte)
        scelte.leadingNavigationBarButtons = [SceltaCarPlay.pulsanteScelta(torna)]
        scelte.updateSections(sezioniScelte())

        controller.setRootTemplate(CPTabBarTemplate(templates: [mappa, elenco, scelte]), animated: true, completion: nil)
        osservatore = Posizione.condivisa.osserva { [weak self] in self?.posizioneCambiata() }
        posizioneCambiata()
    }

    func ferma() {
        if let osservatore { Posizione.condivisa.smetti(osservatore) }
        osservatore = nil
        caricamento?.cancel()
    }

    nonisolated func pointOfInterestTemplate(_ pointOfInterestTemplate: CPPointOfInterestTemplate,
                                             didChangeMapRegion region: MKCoordinateRegion) {}

    private func posizioneCambiata() {
        let pos = Posizione.condivisa
        if pos.negata {
            mostraMessaggio("Posizione non disponibile", "Sull'iPhone: Impostazioni › Qui Car › Posizione › Mentre usi l'app.")
            return
        }
        guard let qui = pos.ultima else {
            if !pos.autorizzata { mostraMessaggio("Apri Qui Car sull'iPhone", testoSenzaPosizione) }
            return
        }
        if let c = centroRicerca, c.distance(from: qui) < ricaricaDopoMetri { return }
        cerca(attorno: qui)
    }

    /// Ricarica attorno alla posizione attuale (pulsante «Qui» e scelte cambiate).
    func ricarica() {
        centroRicerca = nil
        scelte.updateSections(sezioniScelte())
        mappa.title = titolo
        elenco.title = titolo
        if let qui = Posizione.condivisa.ultima { cerca(attorno: qui) }
    }

    private func cerca(attorno centro: CLLocation) {
        centroRicerca = centro
        caricamento?.cancel()
        let lat = centro.coordinate.latitude, lon = centro.coordinate.longitude
        caricamento = Task { [weak self] in
            guard let self else { return }
            do {
                let (punti, vuoto) = try await self.carica(lat: lat, lon: lon)
                guard !Task.isCancelled else { return }
                self.mostra(punti, vuoto: vuoto)
            } catch {
                guard !Task.isCancelled else { return }
                self.centroRicerca = nil   // al prossimo spostamento si riprova
                self.mostraMessaggio(self.testoErrore, "Controlla la connessione dell'iPhone e riprova.")
            }
        }
    }

    private func mostra(_ punti: [PuntoVicino], vuoto: String) {
        mappa.setPointsOfInterest(punti.prefix(12).map(puntoDiInteresse), selectedIndex: NSNotFound)
        let voci = punti.prefix(min(CPListTemplate.maximumItemCount, 30)).map(voceElenco)
        elenco.updateSections(voci.isEmpty ? [] : [CPListSection(items: Array(voci))])
        if voci.isEmpty {
            elenco.emptyViewTitleVariants = [vuoto]
            elenco.emptyViewSubtitleVariants = ["Prova un raggio più grande nella scheda \(nomeScelte)."]
        }
    }

    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        elenco?.updateSections([])
        elenco?.emptyViewTitleVariants = [titolo]
        elenco?.emptyViewSubtitleVariants = [sottotitolo]
    }

    private func puntoDiInteresse(_ p: PuntoVicino) -> CPPointOfInterest {
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
        luogo.name = p.titolo
        let punto = CPPointOfInterest(location: luogo, title: p.titolo, subtitle: p.testoMappa, summary: nil,
                                      detailTitle: p.titolo, detailSubtitle: p.testoMappa, detailSummary: p.testoElenco,
                                      pinImage: Disegni.spillo(testo: p.etichetta, colore: p.colore))
        punto.selectedPinImage = Disegni.spillo(testo: p.etichetta, colore: p.colore, selezionato: true)
        punto.primaryButton = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(p) }
        }
        if p.conDettagli {
            punto.secondaryButton = CPTextButton(title: "Dettagli", textStyle: .normal) { [weak self] _ in
                Task { @MainActor in self?.mostraDettagli(p) }
            }
        }
        return punto
    }

    private func voceElenco(_ p: PuntoVicino) -> CPListItem {
        let v = CPListItem(text: p.titolo, detailText: p.testoElenco, image: Disegni.etichetta(p.etichetta, colore: p.colore))
        v.accessoryType = p.conDettagli ? .disclosureIndicator : .none
        v.handler = { [weak self] _, fatto in
            Task { @MainActor in
                if p.conDettagli { self?.mostraDettagli(p) } else { self?.naviga(p) }
                fatto()
            }
        }
        return v
    }

    private func mostraDettagli(_ p: PuntoVicino) {
        let righe = p.dettagli.prefix(10).map { CPInformationItem(title: $0.0, detail: $0.1) }
        let naviga = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(p) }
        }
        controller.pushTemplate(CPInformationTemplate(title: p.titolo, layout: .leading, items: Array(righe), actions: [naviga]),
                                animated: true, completion: nil)
    }

    /// Apre Mappe di Apple sul cruscotto con il percorso verso il punto.
    private func naviga(_ p: PuntoVicino) {
        guard let url = URL(string: "maps://?daddr=\(p.lat),\(p.lon)&dirflg=d") else { return }
        scena.open(url, options: nil, completionHandler: nil)
    }

    /// Voce di una lista di scelte con la spunta.
    func voceScelta(_ testo: String, attiva: Bool, cambia: @escaping () -> Void) -> CPListItem {
        let v = CPListItem(text: testo, detailText: nil, image: Disegni.spunta(attiva))
        v.handler = { [weak self] _, fatto in
            Task { @MainActor in
                cambia()
                self?.ricarica()
                fatto()
            }
        }
        return v
    }
}

// MARK: - Colonnine di ricarica

/// Sezione Colonnine: dati PUN pubblicati da Qui Colonnine, colorati per fascia di prezzo.
final class InterfacciaColonnine: SezioneCarPlay {
    override var titolo: String { PreferenzeColonnine.attuali.descrizione }
    override var nomeElenco: String { PreferenzeColonnine.attuali.perPrezzo ? "Più economiche" : "Più vicine" }
    override var iconaScelte: String { "bolt.car" }
    override var testoSenzaPosizione: String { "e consenti l'accesso alla posizione per vedere le colonnine vicine." }
    override var testoErrore: String { "Colonnine non raggiungibili" }

    override func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) {
        let pref = PreferenzeColonnine.attuali
        let lista = try await ArchivioColonnine.condiviso.colonnine(lat: lat, lon: lon, raggio: pref.raggioMetri)
        let vicine = Colonnine.ordina(Colonnine.prepara(lista, lat: lat, lon: lon, raggio: pref.raggioMetri, filtro: pref.potenza),
                                      perPrezzo: pref.perPrezzo)
        return (vicine.map(punto), "Nessuna colonnina (\(pref.potenza.breve)) entro \(testoRaggio(pref.raggioMetri))")
    }

    private func punto(_ c: ColonninaVicina) -> PuntoVicino {
        let col = c.colonnina
        let distanza = Logica.formattaDistanza(c.distanza)
        var dettagli: [(String, String)] = [
            ("Prezzo", Colonnine.testoPrezzo(c.prezzo)),
            ("Distanza", "\(distanza) · circa \(Logica.minutiInAuto(c.distanza)) min in auto"),
            ("Indirizzo", Colonnine.indirizzo(col).isEmpty ? "non indicato" : Colonnine.indirizzo(col)),
            ("Posti", Colonnine.testoPosti(c.posti) + (c.guasti > 0 ? " · \(c.guasti) guasti" : "") + (col.h24 ? " · aperta 24 ore" : ""))
        ]
        for (i, riga) in Colonnine.righeGruppi(c).enumerated() { dettagli.append((i == 0 ? "Prese" : "", riga)) }
        return PuntoVicino(
            titolo: Colonnine.titolo(col),
            testoElenco: "\(Colonnine.testoPrezzo(c.prezzo)) · \(distanza) · \(Colonnine.kw(c.kw)) · \(Colonnine.testoPosti(c.posti))",
            testoMappa: "\(Colonnine.testoPrezzo(c.prezzo)) · \(distanza)",
            etichetta: Colonnine.centesimi(c.prezzo), colore: Disegni.colore(c.fascia),
            lat: col.lat, lon: col.lon, dettagli: dettagli)
    }

    override func sezioniScelte() -> [CPListSection] {
        let pref = PreferenzeColonnine.attuali
        let potenze = Potenza.allCases.map { p in
            voceScelta(p.nome, attiva: pref.potenza == p) { PreferenzeColonnine.attuali.potenza = p }
        }
        let ordine = [
            voceScelta("Prima le più economiche", attiva: pref.perPrezzo) { PreferenzeColonnine.attuali.perPrezzo = true },
            voceScelta("Prima le più vicine", attiva: !pref.perPrezzo) { PreferenzeColonnine.attuali.perPrezzo = false }
        ]
        let raggi = PreferenzeColonnine.raggiDisponibili.map { r in
            voceScelta("Entro \(testoRaggio(r))", attiva: pref.raggioMetri == r) { PreferenzeColonnine.attuali.raggioMetri = r }
        }
        return [
            CPListSection(items: potenze, header: "Potenza", sectionIndexTitle: nil),
            CPListSection(items: ordine, header: "Ordine", sectionIndexTitle: nil),
            CPListSection(items: raggi, header: "Raggio di ricerca", sectionIndexTitle: nil)
        ]
    }
}

// MARK: - Parcheggi

/// Sezione Parcheggi: posti liberi segnalati con Qui Parking (verdi) e parcheggi di OpenStreetMap
/// (blu i gratuiti, gialli quelli a pagamento).
final class InterfacciaParcheggi: SezioneCarPlay {
    static let verde = UIColor(red: 0x15 / 255, green: 0x80 / 255, blue: 0x5a / 255, alpha: 1)
    static let blu = UIColor(red: 0x0d / 255, green: 0x0c / 255, blue: 0xf2 / 255, alpha: 1)
    static let giallo = UIColor(red: 0xb8 / 255, green: 0x79 / 255, blue: 0x00 / 255, alpha: 1)

    override var titolo: String { PreferenzeParcheggi.attuali.descrizione }
    override var nomeElenco: String { "Più vicini" }
    override var iconaScelte: String { "parkingsign.circle" }
    override var ricaricaDopoMetri: Double { 200 }
    override var testoSenzaPosizione: String { "e consenti l'accesso alla posizione per vedere i parcheggi vicini." }
    override var testoErrore: String { "OpenStreetMap non raggiungibile" }

    override func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) {
        let pref = PreferenzeParcheggi.attuali
        let (parcheggi, segnalazioni) = try await ArchivioParcheggi.condiviso.cerca(lat: lat, lon: lon, raggio: pref.raggioMetri)
        let liberi = pref.filtro == .coperti ? [] : segnalazioni.prefix(3).map(punto)
        return (liberi + Parcheggi.filtra(parcheggi, pref.filtro).map(punto),
                "Nessun parcheggio entro \(testoRaggio(pref.raggioMetri))")
    }

    private func punto(_ s: Segnalazione) -> PuntoVicino {
        PuntoVicino(titolo: "Posto libero segnalato", testoElenco: "\(Parcheggi.eta(s.minutiFa)) · \(Logica.formattaDistanza(s.distanza))",
                    testoMappa: "\(Parcheggi.eta(s.minutiFa)) · \(Logica.formattaDistanza(s.distanza))",
                    etichetta: "L", colore: Self.verde, lat: s.lat, lon: s.lon, dettagli: [], conDettagli: false)
    }

    private func punto(_ p: Parcheggio) -> PuntoVicino {
        let distanza = Logica.formattaDistanza(p.distanza)
        var dettagli: [(String, String)] = [
            ("Tariffa", p.tariffa.nome),
            ("Distanza", "\(distanza) · circa \(Logica.minutiInAuto(p.distanza)) min in auto, \(Parcheggi.minutiAPiedi(p.distanza)) a piedi"),
            ("Tipo", p.tipo + (p.coperto ? " · coperto" : ""))
        ]
        if let posti = Parcheggi.posti(p) { dettagli.append(("Posti", posti + (p.disabili > 0 ? " · posti disabili" : ""))) }
        if let o = p.orari { dettagli.append(("Orari", o)) }
        if let s = p.sostaMassima { dettagli.append(("Sosta massima", s)) }
        let colore: UIColor = p.tariffa == .gratuito ? Self.blu : p.tariffa == .pagamento ? Self.giallo : .systemGray
        return PuntoVicino(titolo: Parcheggi.titolo(p), testoElenco: "\(distanza) · \(Parcheggi.riassunto(p))",
                           testoMappa: "\(distanza) · \(p.tariffa.nome)", etichetta: "P", colore: colore,
                           lat: p.lat, lon: p.lon, dettagli: dettagli)
    }

    override func sezioniScelte() -> [CPListSection] {
        let pref = PreferenzeParcheggi.attuali
        let filtri = FiltroParcheggi.allCases.map { f in
            voceScelta(f.nome, attiva: pref.filtro == f) { PreferenzeParcheggi.attuali.filtro = f }
        }
        let raggi = PreferenzeParcheggi.raggiDisponibili.map { r in
            voceScelta("Entro \(testoRaggio(r))", attiva: pref.raggioMetri == r) { PreferenzeParcheggi.attuali.raggioMetri = r }
        }
        return [
            CPListSection(items: filtri, header: "Mostra", sectionIndexTitle: nil),
            CPListSection(items: raggi, header: "Raggio di ricerca", sectionIndexTitle: nil)
        ]
    }
}
