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
    /// Per «Più vicino» e «€ Più basso»
    var distanza: Double = 0
    var prezzo: Double? = nil
    var fascia: Fascia = .nd
}

/// Errore con il testo da mostrare in auto.
struct ErroreSezione: Error { let testo: String }

/// Base delle sezioni Parcheggi e Colonnine su CarPlay, come Distributori. Due pagine iniziali possibili
/// (Scelte › Pagina iniziale, vedi PaginaIniziale):
/// - Elenco: l'Elenco a tutto schermo («Più vicino», e «€ Più basso» se la sezione ha i prezzi, a sinistra;
///   «Mappa» e «Scelte» a destra). Tocco su una riga: dettagli con Naviga e Mappa. Mappa secondaria con il solo punto scelto.
/// - Mappa + menu: la Mappa con fino a 6 punti numerati come nell'Elenco, gli stessi pulsanti a sinistra,
///   «Elenco» e «Scelte» a destra. Tocco su una riga: si torna alla Mappa con quel punto selezionato.
/// Prima riga dell'Elenco: la ricerca verso una destinazione (Colonnine lungo il percorso, Parcheggi a destinazione).
/// Segue la posizione e ricarica quando ti sposti o cambi le scelte.
@MainActor
class SezioneCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate {
    let scena: CPTemplateApplicationScene
    let controller: CPInterfaceController
    var riapri: (() -> Void)?
    private var mappa: CPPointOfInterestTemplate!
    private var elenco: CPListTemplate!
    private(set) var scelte: CPListTemplate!
    /// true: la sezione parte dalla Mappa + menu; false: dall'Elenco
    private var conMappa = false
    /// La prima pagina della sezione, sopra «Cosa cerchi?»
    private var radice: CPTemplate { conMappa ? mappa : elenco }
    /// Tutti i punti trovati, nell'ordine dell'Elenco (i numeri dei segnaposti sono gli stessi)
    private var trovati: [PuntoVicino] = []
    private var mostrati: [PuntoVicino] = []
    private var messaggioVuoto = ""
    /// Il punto scelto (riga toccata, «Più vicino», «€ Più basso»), all'inizio il primo.
    private var scelta: PuntoVicino?
    private var osservatore: UUID?
    /// Ridisegna la mappa ogni 30 secondi con «Tu» (vedi SeguiPosizione)
    private var segui: Task<Void, Never>?
    private var caricamento: Task<Void, Never>?
    private var centroRicerca: CLLocation?
    private let ricerca = RicercaDestinazione()
    /// La destinazione cercata con la prima riga dell'Elenco (nil: i punti attorno a te)
    private var destinazione: MKMapItem?
    private var nomeDestinazione: String { destinazione?.name ?? "destinazione" }

    // Da riempire nelle sottoclassi
    var titolo: String { "" }
    /// «Parcheggi», «Colonnine»: titolo delle pagine Elenco e Scelte
    var nomeSezione: String { "" }
    /// true: in testata anche «€ Più basso»
    var conPiuBasso: Bool { false }
    /// Punti sulla Mappa + menu: pochi, perché CarPlay raggruppa quelli vicini in cerchi numerati.
    var puntiSullaMappa: Int { 6 }
    var ricaricaDopoMetri: Double { 300 }
    var testoSenzaPosizione: String { "" }
    var testoErrore: String { "Dati non raggiungibili" }
    /// Prima riga dell'Elenco per cercare verso una destinazione; nil: niente riga.
    var rigaDestinazione: (testo: String, dettaglio: String)? { nil }
    /// Titolo dell'Elenco con una destinazione («Lungo il percorso verso Pavia»)
    func titoloVerso(_ nome: String) -> String { "Verso \(nome)" }
    /// Scarica i punti attorno al centro; il testo è il messaggio da mostrare se non ce ne sono.
    func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) { ([], "") }
    /// Scarica i punti per la destinazione scelta, partendo dalla posizione attuale.
    func caricaVerso(_ luogo: MKMapItem, nome: String, da qui: CLLocation) async throws -> ([PuntoVicino], String) { ([], "") }
    func sezioniScelte() -> [CPListSection] { [] }

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    /// «Parcheggi gratuiti», «Colonnine · Veloci»: il nome della sezione con le scelte, come la testata dell'app.
    private var titoloMappa: String { destinazione == nil ? titolo : titoloVerso(nomeDestinazione) }

    func avvia() {
        conMappa = PaginaIniziale.conMappa(scena)
        mappa = CPPointOfInterestTemplate(title: titoloMappa, pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self
        // Elenco come prima pagina su uno schermo stretto: niente titolo, così i 4 pulsanti in alto ci stanno interi
        let senzaTitolo = !conMappa && PaginaIniziale.pixel(scena).0 < Int(PaginaIniziale.pixelSchermoGrande)
        elenco = CPListTemplate(title: senzaTitolo ? nil : nomeSezione, sections: [])
        elenco.emptyViewTitleVariants = ["Cerco…"]

        var pulsanti: [CPBarButton] = []
        if conPiuBasso {
            pulsanti.append(CPBarButton(title: "€ Min") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: false) }
            })
        }
        pulsanti.append(CPBarButton(title: "Vicino") { [weak self] _ in
            Task { @MainActor in self?.scegli(piuVicino: true) }
        })
        let scelteBottone = CPBarButton(title: "Scelte") { [weak self] _ in
            Task { @MainActor in self?.apriScelte() }
        }
        if conMappa {
            mappa.leadingNavigationBarButtons = pulsanti
            mappa.trailingNavigationBarButtons = [
                CPBarButton(title: "Elenco") { [weak self] _ in
                    Task { @MainActor in self?.apriElenco() }
                },
                scelteBottone
            ]
        } else {
            elenco.leadingNavigationBarButtons = pulsanti
            elenco.trailingNavigationBarButtons = [
                CPBarButton(title: "Mappa") { [weak self] _ in
                    Task { @MainActor in self?.apriMappa() }
                },
                scelteBottone
            ]
        }
        scelte = CPListTemplate(title: "Scelte · \(nomeSezione)", sections: [])
        scelte.updateSections(tutteLeScelte())
        ricerca.scelto = { [weak self] luogo in self?.cercaVerso(luogo) }

        controller.pushTemplate(radice, animated: true, completion: nil)
        osservatore = Posizione.condivisa.osserva { [weak self] in self?.posizioneCambiata() }
        segui = SeguiPosizione.avvia { [weak self] in self?.ridisegnaMappa() }
        posizioneCambiata()
    }

    /// CarPlay (Fueling) accetta al massimo 3 schermate una sopra l'altra, altrimenti chiude l'app:
    /// «Cosa cerchi?» › prima pagina (Elenco o Mappa) › una sola fra le altre. Si toglie quella che c'era e si apre la nuova.
    private func sopraRadice(_ t: CPTemplate) {
        if controller.topTemplate === radice {
            controller.pushTemplate(t, animated: true, completion: nil)
        } else {
            controller.pop(to: radice, animated: false) { [weak self] _, _ in
                Task { @MainActor in self?.controller.pushTemplate(t, animated: true, completion: nil) }
            }
        }
    }

    private func apriMappa() {
        guard controller.topTemplate !== mappa else { return }
        if conMappa { controller.pop(to: mappa, animated: true, completion: nil) } else { sopraRadice(mappa) }
    }

    private func apriElenco() {
        aggiornaElenco()
        guard controller.topTemplate !== elenco else { return }
        if conMappa { sopraRadice(elenco) } else { controller.pop(to: elenco, animated: true, completion: nil) }
    }

    private func apriScelte() {
        scelte.updateSections(tutteLeScelte())
        guard controller.topTemplate !== scelte else { return }
        sopraRadice(scelte)
    }

    /// La pagina iniziale e le scelte della sezione.
    private func tutteLeScelte() -> [CPListSection] {
        // in cima: CarPlay mostra al massimo 12 righe, le ultime verrebbero tagliate
        [PaginaIniziale.sezioneScelte(scena) { [weak self] riaprire in
            guard let self else { return }
            if riaprire { self.riapri?() } else { self.scelte.updateSections(self.tutteLeScelte()) }
        }] + sezioniScelte()
    }

    /// Tocco su una riga dell'Elenco, o «Più vicino» / «€ Più basso».
    /// Elenco: si aprono i dettagli con Naviga (i posti liberi segnalati non hanno dettagli: subito il navigatore).
    /// Mappa + menu: si torna alla Mappa con il punto selezionato (CarPlay apre la sua scheda con Naviga).
    private func apri(_ p: PuntoVicino) {
        if conMappa {
            mostraSullaMappa(p)
            return
        }
        mettiSullaMappa(p)
        if p.conDettagli { mostraDettagli(p) } else { naviga(p) }
    }

    private func mostraSullaMappa(_ p: PuntoVicino) {
        mettiSullaMappa(p)
        if controller.topTemplate !== mappa { controller.pop(to: mappa, animated: true, completion: nil) }
    }

    func ferma() {
        segui?.cancel()
        if let osservatore { Posizione.condivisa.smetti(osservatore) }
        osservatore = nil
        caricamento?.cancel()
    }

    nonisolated func pointOfInterestTemplate(_ pointOfInterestTemplate: CPPointOfInterestTemplate,
                                             didChangeMapRegion region: MKCoordinateRegion) {}

    private func posizioneCambiata() {
        guard destinazione == nil else { return }   // si cerca verso la destinazione, non attorno a te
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

    /// Ricarica con le nuove scelte: attorno alla posizione attuale o verso la destinazione.
    func ricarica() {
        centroRicerca = nil
        scelte.updateSections(tutteLeScelte())
        mappa.title = titoloMappa
        if let destinazione {
            cercaVerso(destinazione, apriElenco: false)
        } else if let qui = Posizione.condivisa.ultima {
            cerca(attorno: qui)
        }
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

    // MARK: Destinazione (prima riga dell'Elenco)

    private func sezioneDestinazione() -> [CPListSection] {
        guard let r = rigaDestinazione else { return [] }
        let riga: CPListItem
        if destinazione != nil {
            riga = CPListItem(text: "✕ Esci: \(titoloVerso(nomeDestinazione))",
                              detailText: "Torna a quelli vicini", image: UIImage(systemName: "xmark.circle"))
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.esciDallaDestinazione()
                    fatto()
                }
            }
        } else {
            riga = CPListItem(text: r.testo, detailText: r.dettaglio, image: UIImage(systemName: "arrow.triangle.turn.up.right.diamond"))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    if let self { self.sopraRadice(self.ricerca.nuova()) }
                    fatto()
                }
            }
        }
        return [CPListSection(items: [riga])]
    }

    private func cercaVerso(_ luogo: MKMapItem, apriElenco: Bool = true) {
        if apriElenco {
            if conMappa { sopraRadice(elenco) } else { controller.pop(to: elenco, animated: true, completion: nil) }
        }
        guard let qui = Posizione.condivisa.ultima else {
            avviso("Posizione non disponibile")
            return
        }
        destinazione = luogo
        let nome = nomeDestinazione
        trovati = []
        scelta = nil
        messaggioVuoto = "Cerco: \(titoloVerso(nome))…"
        mappa.title = titoloMappa
        aggiornaElenco()
        caricamento?.cancel()
        caricamento = Task { [weak self] in
            guard let self else { return }
            do {
                let (punti, vuoto) = try await self.caricaVerso(luogo, nome: nome, da: qui)
                guard !Task.isCancelled else { return }
                self.mostra(punti, vuoto: vuoto)
            } catch {
                guard !Task.isCancelled else { return }
                self.esciDallaDestinazione()
                self.avviso((error as? ErroreSezione)?.testo ?? self.testoErrore)
            }
        }
    }

    private func esciDallaDestinazione() {
        caricamento?.cancel()
        destinazione = nil
        centroRicerca = nil
        trovati = []
        scelta = nil
        messaggioVuoto = ""
        mappa.title = titoloMappa
        aggiornaElenco()
        posizioneCambiata()
    }

    private func avviso(_ testo: String) {
        guard controller.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
        }
        controller.presentTemplate(CPAlertTemplate(titleVariants: [testo], actions: [ok]), animated: true, completion: nil)
    }

    // MARK: Mappa ed Elenco

    private func mostra(_ punti: [PuntoVicino], vuoto: String) {
        trovati = punti
        messaggioVuoto = vuoto
        mappa.title = punti.isEmpty ? vuoto : titoloMappa
        if let prima = punti.first(where: { stesso($0, scelta) }) {
            mettiSullaMappa(prima)
        } else if conMappa {
            scelta = nil
            disegnaMappa()
        } else if let prima = punti.first {
            mettiSullaMappa(prima)
        } else {
            mostrati = []
            mappa.setPointsOfInterest([], selectedIndex: NSNotFound)
        }
        aggiornaElenco()
    }

    private func stesso(_ a: PuntoVicino, _ b: PuntoVicino?) -> Bool { a.lat == b?.lat && a.lon == b?.lon }

    private func numero(_ p: PuntoVicino) -> Int { (trovati.firstIndex { stesso($0, p) } ?? 0) + 1 }

    /// Elenco: il punto scelto è l'unico sulla mappa (niente raggruppamenti).
    /// Mappa + menu: i primi punti dell'Elenco, con il punto scelto selezionato.
    private func mettiSullaMappa(_ p: PuntoVicino) {
        scelta = p
        if conMappa {
            disegnaMappa()
        } else {
            mostrati = [p]
            mappa.setPointsOfInterest(SeguiPosizione.conTu([puntoDiInteresse(p, numero: numero(p), evidenziato: true)]), selectedIndex: NSNotFound)
        }
    }

    /// Mappa + menu: fino a `puntiSullaMappa` punti con il numero dell'Elenco; quello scelto c'è sempre ed è selezionato.
    private func disegnaMappa() {
        var lista = Array(trovati.prefix(puntiSullaMappa))
        if let s = scelta, !lista.contains(where: { stesso($0, s) }) {
            if lista.count >= puntiSullaMappa { lista.removeLast() }
            lista.append(s)
        }
        mostrati = lista
        let selezionato = scelta.flatMap { s in lista.firstIndex { stesso($0, s) } }
        mappa.setPointsOfInterest(SeguiPosizione.conTu(lista.map { puntoDiInteresse($0, numero: numero($0), evidenziato: stesso($0, scelta)) }),
                                  selectedIndex: selezionato ?? NSNotFound)
    }

    /// «Più vicino» e «€ Più basso»: si apre il punto scelto.
    private func scegli(piuVicino: Bool) {
        let scelto = piuVicino ? trovati.min { $0.distanza < $1.distanza }
                               : trovati.filter { $0.prezzo != nil }.min { $0.prezzo! < $1.prezzo! }
        guard let scelto else { return }
        apri(scelto)
    }

    /// Pagina Elenco: la riga per la destinazione e tutti i punti trovati, con lo stesso numero e colore dei segnaposti.
    private func aggiornaElenco() {
        guard let elenco else { return }
        let massimo = min(12, CPListTemplate.maximumItemCount - 1)
        let righe = trovati.prefix(massimo).enumerated().map { i, p -> CPListItem in
            let riga = CPListItem(text: p.titolo, detailText: p.testoElenco, image: Disegni.numero(i + 1, colore: p.colore))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.apri(p)
                    fatto()
                }
            }
            return riga
        }
        elenco.emptyViewTitleVariants = [messaggioVuoto.isEmpty ? "Cerco…" : messaggioVuoto]
        let punti = righe.isEmpty ? [] : [CPListSection(items: righe, header: titoloMappa, sectionIndexTitle: nil)]
        elenco.updateSections(sezioneDestinazione() + punti)
    }

    /// I messaggi vanno al posto dell'Elenco e nel titolo della mappa.
    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        mappa?.title = titolo
        guard let elenco else { return }
        elenco.emptyViewTitleVariants = [titolo]
        elenco.emptyViewSubtitleVariants = sottotitolo.isEmpty ? [] : [sottotitolo]
        if trovati.isEmpty { elenco.updateSections(sezioneDestinazione()) }
    }

    /// Riga corta nel riquadro («1 · 59 c/kWh · 1,2 km») e segnaposto con lo stesso numero.
    private func puntoDiInteresse(_ p: PuntoVicino, numero: Int, evidenziato: Bool) -> CPPointOfInterest {
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
        luogo.name = p.titolo
        let punto = CPPointOfInterest(location: luogo, title: "\(numero) · \(p.testoMappa)", subtitle: nil, summary: nil,
                                      detailTitle: p.titolo, detailSubtitle: p.testoMappa, detailSummary: p.testoElenco,
                                      pinImage: Disegni.numero(numero, colore: p.colore, selezionato: evidenziato))
        punto.selectedPinImage = Disegni.numero(numero, colore: p.colore, selezionato: true)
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

    private func mostraDettagli(_ p: PuntoVicino) {
        let righe = p.dettagli.prefix(10).map { CPInformationItem(title: $0.0, detail: $0.1) }
        let naviga = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(p) }
        }
        let sullaMappa = CPTextButton(title: "Mappa", textStyle: .normal) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.conMappa { self.mostraSullaMappa(p) } else { self.apriMappa() }
            }
        }
        sopraRadice(CPInformationTemplate(title: p.titolo, layout: .leading, items: Array(righe), actions: [naviga, sullaMappa]))
    }

    /// Apre Mappe di Apple sul cruscotto con il percorso verso il punto
    /// (se Mappe sta già guidando, propone di aggiungerlo come tappa).
    private func naviga(_ p: PuntoVicino) {
        guard let url = URL(string: "maps://?daddr=\(p.lat),\(p.lon)&dirflg=d") else { return }
        scena.open(url, options: nil, completionHandler: nil)
    }

    /// Ogni 30 secondi: gli stessi punti più «Tu», così CarPlay riposiziona la mappa.
    private func ridisegnaMappa() {
        if conMappa { disegnaMappa() } else if let s = scelta { mettiSullaMappa(s) }
    }

    func prova(_ pagina: PaginaProva) {
        switch pagina {
        case .scelte: apriScelte()
        case .mappa: apriMappa()
        case .elenco: apriElenco()
        case .primo: if let p = trovati.first { apri(p) }
        }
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
    override var nomeSezione: String { "Colonnine" }
    override var conPiuBasso: Bool { true }
    override var testoSenzaPosizione: String { "e consenti l'accesso alla posizione per vedere le colonnine vicine." }
    override var testoErrore: String { "Colonnine non raggiungibili" }
    override var rigaDestinazione: (testo: String, dettaglio: String)? { ("Lungo il percorso", "Dove vai? Le colonnine sulla strada") }

    override func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) {
        let pref = PreferenzeColonnine.attuali
        let lista = try await ArchivioColonnine.condiviso.colonnine(lat: lat, lon: lon, raggio: pref.raggioMetri)
        let vicine = Colonnine.ordina(Colonnine.prepara(lista, lat: lat, lon: lon, raggio: pref.raggioMetri, filtro: pref.potenza),
                                      perPrezzo: pref.perPrezzo)
        return (vicine.map { punto($0) }, "Nessuna colonnina (\(pref.potenza.breve)) entro \(testoRaggio(pref.raggioMetri))")
    }

    /// Colonnine lungo il percorso in auto verso la destinazione: prima entro 2 km dalla strada, poi fino a 5 km.
    /// Ordine come nelle scelte: per prezzo, oppure nell'ordine in cui le incontri.
    override func caricaVerso(_ luogo: MKMapItem, nome: String, da qui: CLLocation) async throws -> ([PuntoVicino], String) {
        guard let tracciato = await RicercaDestinazione.tracciato(da: qui, verso: luogo) else {
            throw ErroreSezione(testo: "Non riesco a calcolare il percorso verso \(nome)")
        }
        let pref = PreferenzeColonnine.attuali
        for fascia in [2_000.0, 5_000.0] {
            let lista = try await ArchivioColonnine.condiviso.colonnine { passo in tracciato.tessere(fascia: fascia, passo: passo) }
            var visti = Set<String>()
            var lungo: [(c: ColonninaVicina, km: Double)] = []
            for col in lista where visti.insert(col.id).inserted {
                guard let v = tracciato.vicino(lat: col.lat, lon: col.lon, max: fascia) else { continue }
                let gruppi = col.gruppi.filter { Colonnine.passa($0, pref.potenza) }
                guard !gruppi.isEmpty else { continue }
                lungo.append((ColonninaVicina(colonnina: col, distanza: v.dist, gruppi: gruppi,
                                              posti: gruppi.reduce(0) { $0 + $1.posti },
                                              guasti: gruppi.reduce(0) { $0 + $1.guasti },
                                              kw: gruppi.map(\.kw).max() ?? 0,
                                              prezzo: gruppi.compactMap(\.prezzo).min()), v.lungo / 1000))
            }
            guard !lungo.isEmpty else { continue }
            var km: [String: Double] = [:]
            for x in lungo { km[x.c.colonnina.id] = x.km }
            let classificate = Colonnine.classifica(lungo.map(\.c))
            let ordinate = pref.perPrezzo ? Colonnine.ordina(classificate, perPrezzo: true)
                                          : classificate.sorted { (km[$0.colonnina.id] ?? 0) < (km[$1.colonnina.id] ?? 0) }
            return (ordinate.map { punto($0, km: km[$0.colonnina.id]) }, "")
        }
        return ([], "Nessuna colonnina (\(pref.potenza.breve)) lungo la strada verso \(nome)")
    }

    override func titoloVerso(_ nome: String) -> String { "Lungo il percorso verso \(nome)" }

    /// `km`: a che chilometro del percorso si trova (la distanza è quella dalla strada).
    private func punto(_ c: ColonninaVicina, km: Double? = nil) -> PuntoVicino {
        let col = c.colonnina
        let distanza = km.map { "km \(Int($0.rounded())) · \(Logica.formattaDistanza(c.distanza)) dalla strada" }
            ?? Logica.formattaDistanza(c.distanza)
        var dettagli: [(String, String)] = [
            ("Prezzo", Colonnine.testoPrezzo(c.prezzo)),
            km == nil ? ("Distanza", "\(distanza) · circa \(Logica.minutiInAuto(c.distanza)) min in auto")
                      : ("Sul percorso", distanza),
            ("Indirizzo", Colonnine.indirizzo(col).isEmpty ? "non indicato" : Colonnine.indirizzo(col)),
            ("Posti", Colonnine.testoPosti(c.posti) + (c.guasti > 0 ? " · \(c.guasti) guasti" : "") + (col.h24 ? " · aperta 24 ore" : ""))
        ]
        for (i, riga) in Colonnine.righeGruppi(c).enumerated() { dettagli.append((i == 0 ? "Prese" : "", riga)) }
        return PuntoVicino(
            titolo: Colonnine.titolo(col),
            testoElenco: "\(Colonnine.testoPrezzo(c.prezzo)) · \(distanza) · \(Colonnine.kw(c.kw)) · \(Colonnine.testoPosti(c.posti))",
            testoMappa: "\(Colonnine.testoPrezzo(c.prezzo)) · \(km.map { "km \(Int($0.rounded()))" } ?? distanza)",
            etichetta: Colonnine.centesimi(c.prezzo), colore: Disegni.colore(c.fascia),
            lat: col.lat, lon: col.lon, dettagli: dettagli,
            distanza: c.distanza, prezzo: c.prezzo, fascia: c.fascia)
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
    override var nomeSezione: String { "Parcheggi" }
    override var ricaricaDopoMetri: Double { 200 }
    override var testoSenzaPosizione: String { "e consenti l'accesso alla posizione per vedere i parcheggi vicini." }
    override var testoErrore: String { "OpenStreetMap non raggiungibile" }
    override var rigaDestinazione: (testo: String, dettaglio: String)? { ("A destinazione", "Dove vai? I parcheggi all'arrivo") }
    override func titoloVerso(_ nome: String) -> String { "Parcheggi a \(nome)" }

    override func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) {
        try await cerca(lat: lat, lon: lon, aDestinazione: false)
    }

    /// Parcheggi attorno alla destinazione (stesso raggio e filtro delle scelte), distanze dalla destinazione.
    override func caricaVerso(_ luogo: MKMapItem, nome: String, da qui: CLLocation) async throws -> ([PuntoVicino], String) {
        let c = luogo.placemark.coordinate
        let (punti, _) = try await cerca(lat: c.latitude, lon: c.longitude, aDestinazione: true)
        return (punti, "Nessun parcheggio entro \(testoRaggio(PreferenzeParcheggi.attuali.raggioMetri)) da \(nome)")
    }

    private func cerca(lat: Double, lon: Double, aDestinazione: Bool) async throws -> ([PuntoVicino], String) {
        let pref = PreferenzeParcheggi.attuali
        let (parcheggi, segnalazioni) = try await ArchivioParcheggi.condiviso.cerca(lat: lat, lon: lon, raggio: pref.raggioMetri)
        let liberi = pref.filtro == .coperti ? [] : segnalazioni.prefix(3).map { punto($0, aDestinazione: aDestinazione) }
        return (liberi + Parcheggi.filtra(parcheggi, pref.filtro).map { punto($0, aDestinazione: aDestinazione) },
                "Nessun parcheggio entro \(testoRaggio(pref.raggioMetri))")
    }

    private func punto(_ s: Segnalazione, aDestinazione: Bool) -> PuntoVicino {
        let dove = Logica.formattaDistanza(s.distanza) + (aDestinazione ? " dalla destinazione" : "")
        return PuntoVicino(titolo: "Posto libero segnalato", testoElenco: "\(Parcheggi.eta(s.minutiFa)) · \(dove)",
                           testoMappa: "\(Parcheggi.eta(s.minutiFa)) · \(Logica.formattaDistanza(s.distanza))",
                           etichetta: "L", colore: Self.verde, lat: s.lat, lon: s.lon, dettagli: [], conDettagli: false,
                           distanza: s.distanza)
    }

    /// `aDestinazione`: la distanza è quella dalla destinazione (a piedi), non da dove sei.
    private func punto(_ p: Parcheggio, aDestinazione: Bool = false) -> PuntoVicino {
        let distanza = Logica.formattaDistanza(p.distanza)
        var dettagli: [(String, String)] = [
            ("Tariffa", p.tariffa.nome),
            aDestinazione
                ? ("Dalla destinazione", "\(distanza) · circa \(Parcheggi.minutiAPiedi(p.distanza)) min a piedi")
                : ("Distanza", "\(distanza) · circa \(Logica.minutiInAuto(p.distanza)) min in auto, \(Parcheggi.minutiAPiedi(p.distanza)) a piedi"),
            ("Tipo", p.tipo + (p.coperto ? " · coperto" : ""))
        ]
        if let posti = Parcheggi.posti(p) { dettagli.append(("Posti", posti + (p.disabili > 0 ? " · posti disabili" : ""))) }
        if let o = p.orari { dettagli.append(("Orari", o)) }
        if let s = p.sostaMassima { dettagli.append(("Sosta massima", s)) }
        let colore: UIColor = p.tariffa == .gratuito ? Self.blu : p.tariffa == .pagamento ? Self.giallo : .systemGray
        return PuntoVicino(titolo: Parcheggi.titolo(p),
                           testoElenco: "\(distanza)\(aDestinazione ? " dalla destinazione" : "") · \(Parcheggi.riassunto(p))",
                           testoMappa: "\(distanza) · \(p.tariffa.nome)", etichetta: "P", colore: colore,
                           lat: p.lat, lon: p.lon, dettagli: dettagli, distanza: p.distanza)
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
