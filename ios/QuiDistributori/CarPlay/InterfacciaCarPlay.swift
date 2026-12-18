import CarPlay
import CoreLocation
import MapKit

/// La sezione Distributori di Qui Car su CarPlay (si apre da «Cosa cerchi?», vedi SceltaCarPlay).
///
/// Prima pagina: l'Elenco a tutto schermo, dal più economico, con «€ Più basso» e «Più vicino» a sinistra
/// e «Mappa» e «Scelte» a destra. Tocco su una riga (o «€ Più basso» / «Più vicino»): si apre «Tutti i prezzi»
/// con Naviga e Mappa. La mappa è una pagina secondaria con un solo punto: quello scelto.
/// Fueling ha al massimo 3 schermate impilate: «Cosa cerchi?» › Elenco › una fra Mappa, Scelte, Tutti i prezzi.
/// «Lungo il percorso» (prima riga dell'Elenco): ricerca di CarPlay «Dove vai?», poi l'Elenco mostra i distributori
/// lungo la strada (come il pulsante Percorso della web app e il comando Siri «Distributore sul percorso»).
/// In auto niente voce (scelta di paolo, 16/12): Siri e i Comandi Rapidi dell'iPhone restano com'erano.
@MainActor
final class InterfacciaCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate, CPSearchTemplateDelegate {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController

    private(set) var mappa: CPPointOfInterestTemplate!
    private var elenco: CPListTemplate!
    private var impostazioni: CPListTemplate!
    private var puntiMostrati: [Distributore] = []

    private var osservatore: UUID?
    private var caricamento: Task<Void, Never>?
    private var attesaRegione: Task<Void, Never>?

    /// true: la ricerca segue il GPS. false: l'utente ha spostato la mappa altrove.
    private var seguiPosizione = true
    private var centroRicerca: CLLocation?
    private var ignoraRegioneFinoA = Date.distantPast
    private var avvisoPosizioneMostrato = false
    private var distributori: [Distributore] = []

    /// Ricarica quando ti sposti di più di questi metri (ricaricaDopoMetri in config.js)
    private let ricaricaDopoMetri = 300.0
    /// Distributori sulla mappa: pochi, perché CarPlay raggruppa quelli vicini in cerchi numerati.
    private let puntiSullaMappa = 6
    /// Il distributore scelto con «€ Più basso» o «Più vicino»: numero 1, segnaposto evidenziato.
    private var scelto: String?
    /// La mappa mostra un solo distributore: quello scelto (riga toccata, «€ Più basso», «Più vicino»),
    /// all'inizio il più economico. Con un punto solo CarPlay non raggruppa e il riquadro ha una riga.
    private var sceltoD: Distributore?
    /// Righe della pagina Elenco (CarPlay ne accetta un numero limitato).
    private let righeElenco = 12

    /// Distributori lungo il percorso verso una destinazione (nil: quelli vicini)
    private struct PercorsoAttivo {
        let nome: String
        let lista: [Distributore]
        /// a che chilometro del percorso si trova ogni distributore
        let km: [String: Double]
    }
    private var percorso: PercorsoAttivo?
    private var ricerca: CPSearchTemplate!
    private var calcoloPercorso: Task<Void, Never>?

    /// I distributori dell'Elenco e di € Più basso / Più vicino: quelli sul percorso, se c'è, o quelli vicini.
    private var listaAttuale: [Distributore] { percorso?.lista ?? distributori }

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    // MARK: Avvio e chiusura

    func avvia() {
        // Mappa: pagina secondaria con il solo distributore scelto
        mappa = CPPointOfInterestTemplate(title: titoloSezione(), pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self

        // Elenco: la prima pagina della sezione
        elenco = CPListTemplate(title: "Distributori", sections: [])
        elenco.leadingNavigationBarButtons = [
            CPBarButton(title: "€ Più basso") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: false) }
            },
            CPBarButton(title: "Più vicino") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: true) }
            }
        ]
        elenco.trailingNavigationBarButtons = [
            CPBarButton(title: "Mappa") { [weak self] _ in
                Task { @MainActor in self?.apriMappa() }
            },
            CPBarButton(title: "Scelte") { [weak self] _ in
                Task { @MainActor in self?.apriImpostazioni() }
            }
        ]
        elenco.emptyViewTitleVariants = ["Cerco i distributori…"]
        impostazioni = CPListTemplate(title: "Scelte · Distributori", sections: [])
        ricerca = CPSearchTemplate()
        ricerca.delegate = self
        aggiornaImpostazioni()

        controller.pushTemplate(elenco, animated: true, completion: nil)

        osservatore = Posizione.condivisa.osserva { [weak self] in self?.posizioneCambiata() }
        Posizione.condivisa.avvia()
        posizioneCambiata()
    }

    func ferma() {
        if let osservatore { Posizione.condivisa.smetti(osservatore) }
        osservatore = nil
        caricamento?.cancel()
        attesaRegione?.cancel()
        calcoloPercorso?.cancel()
    }

    /// «Distributori · Benzina self»: il titolo della sezione, come la testata dell'app.
    private func titoloSezione() -> String { "Distributori · \(Preferenze.attuali.descrizione)" }

    // MARK: Posizione e mappa

    private func posizioneCambiata() {
        let pos = Posizione.condivisa
        if pos.negata {
            mostraMessaggio("Posizione non disponibile",
                            "Sull'iPhone: Impostazioni › Qui Car › Posizione › Mentre usi l'app.")
            avvisaPosizione()
            return
        }
        guard seguiPosizione, let qui = pos.ultima else {
            if pos.ultima == nil && !pos.autorizzata {
                mostraMessaggio("Apri Qui Car sull'iPhone", "e consenti l'accesso alla posizione.")
            }
            return
        }
        if let centro = centroRicerca, centro.distance(from: qui) < ricaricaDopoMetri { return }
        carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
    }

    nonisolated func pointOfInterestTemplate(_ pointOfInterestTemplate: CPPointOfInterestTemplate,
                                             didChangeMapRegion region: MKCoordinateRegion) {
        let centro = CLLocation(latitude: region.center.latitude, longitude: region.center.longitude)
        // Metà della diagonale della zona visibile, in metri
        let metaDiagonale = hypot(region.span.latitudeDelta * 111_320,
                                  region.span.longitudeDelta * 111_320 * cos(region.center.latitude * .pi / 180)) / 2
        Task { @MainActor in self.regioneCambiata(centro: centro, metaDiagonale: metaDiagonale) }
    }

    /// L'utente ha spostato o zoomato la mappa: cerca nella nuova zona (con un attimo di attesa).
    private func regioneCambiata(centro: CLLocation, metaDiagonale: Double) {
        // La mappa si sposta da sola quando mostriamo i nuovi distributori: quello non conta.
        guard Date() > ignoraRegioneFinoA else { return }
        let raggio = min(max(Preferenze.attuali.raggioMetri, metaDiagonale), 25_000)
        if let vecchio = centroRicerca, vecchio.distance(from: centro) < max(1_000, raggio * 0.4) { return }
        attesaRegione?.cancel()
        attesaRegione = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            // Se la mappa torna sulla tua posizione (tasto di CarPlay), la ricerca riprende a seguirti
            if let qui = Posizione.condivisa.ultima, qui.distance(from: centro) < max(self.ricaricaDopoMetri, raggio * 0.25) {
                self.seguiPosizione = true
                self.carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
                return
            }
            self.seguiPosizione = false
            self.carica(attorno: centro, raggio: raggio)
        }
    }

    // MARK: Dati

    private func carica(attorno centro: CLLocation, raggio: Double, forza: Bool = false) {
        centroRicerca = centro
        caricamento?.cancel()
        let lat = centro.coordinate.latitude, lon = centro.coordinate.longitude
        caricamento = Task { [weak self] in
            do {
                let impianti = try await ArchivioPrezzi.condiviso.impianti(lat: lat, lon: lon, raggio: raggio, forza: forza)
                guard let self, !Task.isCancelled else { return }
                let pref = Preferenze.attuali
                // Filtro MARCHI della web app dopo le fasce: i colori restano quelli di tutta la zona
                let lista = Logica.soloMarchi(Logica.prepara(impianti, lat: lat, lon: lon, raggio: raggio,
                                                             carburante: pref.carburante, modo: pref.modo), Preferenze.marchi)
                self.mostra(Logica.ordinaPerPrezzo(lista), raggio: raggio)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.centroRicerca = nil   // al prossimo spostamento si riprova
                self.mostraMessaggio("Prezzi non raggiungibili", "Controlla la connessione dell'iPhone e riprova.")
            }
        }
    }

    private func mostra(_ lista: [Distributore], raggio: Double) {
        distributori = lista
        let conPrezzo = lista.filter { $0.prezzo != nil }
        if conPrezzo.isEmpty {
            mostraMessaggio("Nessun prezzo \(Preferenze.attuali.descrizione.lowercased()) entro \(Logica.formattaDistanza(raggio))", "")
            mostraPunti([], selezionato: nil)
            aggiornaElenco()
            return
        }
        mappa.title = titoloSezione()
        if percorso == nil {
            let prima = conPrezzo.first { $0.impianto.id == sceltoD?.impianto.id } ?? conPrezzo[0]
            mettiSullaMappa(prima)
        }
        aggiornaElenco()
    }

    /// Il distributore scelto è l'unico punto sulla mappa, con il suo numero dell'Elenco.
    private func mettiSullaMappa(_ d: Distributore) {
        sceltoD = d
        scelto = d.impianto.id
        let numero = (listaAttuale.filter { $0.prezzo != nil }.firstIndex { $0.impianto.id == d.impianto.id } ?? 0) + 1
        puntiMostrati = [d]
        ignoraRegioneFinoA = Date().addingTimeInterval(2)
        mappa.setPointsOfInterest([puntoDiInteresse(d, numero: numero, evidenziato: true)], selectedIndex: NSNotFound)
    }

    private func mostraPunti(_ lista: [Distributore], selezionato: Int?) {
        puntiMostrati = lista
        ignoraRegioneFinoA = Date().addingTimeInterval(2)
        mappa.setPointsOfInterest(lista.enumerated().map { i, d in
            puntoDiInteresse(d, numero: i + 1, evidenziato: d.impianto.id == scelto)
        }, selectedIndex: selezionato ?? NSNotFound)
    }

    /// I messaggi vanno al posto dell'Elenco e nel titolo della mappa.
    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        mappa?.title = titolo
        guard let elenco else { return }
        elenco.emptyViewTitleVariants = [titolo]
        elenco.emptyViewSubtitleVariants = sottotitolo.isEmpty ? [] : [sottotitolo]
        if listaAttuale.isEmpty { elenco.updateSections([rigaPercorso()]) }
    }

    // MARK: € Più basso e Più vicino

    /// Come i pulsanti in basso a sinistra dell'app: sceglie il distributore, lo mette al numero 1
    /// con il segnaposto evidenziato e apre la sua scheda (con Naviga). Niente voce né domanda.
    private func scegli(piuVicino: Bool) {
        guard let d = piuVicino ? Logica.piuVicino(listaAttuale) : Logica.piuEconomico(listaAttuale) else {
            avviso("Nessun prezzo recente \(Preferenze.attuali.descrizione.lowercased()) \(percorso == nil ? "qui vicino" : "sul percorso")")
            return
        }
        mostraDettagli(d)
    }

    private func avviso(_ testo: String) {
        guard controller.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
        }
        controller.presentTemplate(CPAlertTemplate(titleVariants: [testo], actions: [ok]), animated: true, completion: nil)
    }

    private func avvisaPosizione() {
        guard !avvisoPosizioneMostrato, controller.presentedTemplate == nil else { return }
        avvisoPosizioneMostrato = true
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
        }
        let avviso = CPAlertTemplate(titleVariants: ["Consenti la posizione sull'iPhone per vedere i distributori vicini"],
                                     actions: [ok])
        controller.presentTemplate(avviso, animated: true, completion: nil)
    }

    // MARK: Elementi delle schermate

    private func testoPrezzo(_ d: Distributore) -> String {
        "\(Logica.formattaPrezzo(d.prezzo)) €/\(Preferenze.attuali.carburante.unita)"
    }

    /// «IP · Stazione Cava Manara»: marchio e nome dell'impianto, se il nome dice qualcosa in più.
    private func titoloScheda(_ imp: Impianto) -> String {
        let marchio = Logica.titolo(imp)
        let nome = Logica.capitalizza(imp.nomeImpianto.trimmingCharacters(in: .whitespaces))
        if nome.isEmpty || marchio.lowercased().contains(nome.lowercased()) || nome.lowercased().contains(marchio.lowercased()) {
            return nome.count > marchio.count ? nome : marchio
        }
        return "\(marchio) · \(nome)"
    }

    private func testoFascia(_ d: Distributore) -> String? {
        switch d.fascia {
        case .economico: return "Tra i più economici"
        case .caro: return "Tra i più cari"
        case .medio: return "Prezzo nella media"
        case .nd: return nil
        }
    }

    /// Con iOS 26 la scheda mostra titolo e sottotitolo, ma non un riassunto su più righe:
    /// ogni informazione va in una riga sola.
    private func puntoDiInteresse(_ d: Distributore, numero: Int, evidenziato: Bool = false) -> CPPointOfInterest {
        let imp = d.impianto
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: imp.lat, longitude: imp.lon)))
        let titolo = titoloScheda(imp)
        luogo.name = titolo
        let distanza = "\(Logica.formattaDistanza(d.distanza)) · circa \(Logica.minutiInAuto(d.distanza)) min"
        let prezzo = "\(testoPrezzo(d)) · \(Preferenze.attuali.descrizione)"
        let quando = [testoFascia(d), "prezzo \(Logica.quando(d.dataPrezzo))"].compactMap { $0 }.joined(separator: " · ")
        // Riga del riquadro corta, una sola riga: il numero del segnaposto, il prezzo e la distanza
        let punto = CPPointOfInterest(
            location: luogo,
            title: "\(numero) · \(Logica.formattaPrezzo(d.prezzo)) € · \(Logica.formattaDistanza(d.distanza))",
            subtitle: nil,
            summary: nil,
            detailTitle: titolo,
            detailSubtitle: "\(prezzo) · \(distanza)",
            detailSummary: "\(Logica.indirizzo(imp)) · \(quando)",
            pinImage: Disegni.numero(numero, colore: Disegni.colore(d.fascia), selezionato: evidenziato)
        )
        punto.selectedPinImage = Disegni.numero(numero, colore: Disegni.colore(d.fascia), selezionato: true)
        punto.primaryButton = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(verso: d) }
        }
        punto.secondaryButton = CPTextButton(title: "Tutti i prezzi", textStyle: .normal) { [weak self] _ in
            Task { @MainActor in self?.mostraDettagli(d) }
        }
        return punto
    }

    private func mostraDettagli(_ d: Distributore) {
        mettiSullaMappa(d)
        let imp = d.impianto
        var righe: [CPInformationItem] = [
            CPInformationItem(title: "Distanza",
                              detail: "\(Logica.formattaDistanza(d.distanza)) · circa \(Logica.minutiInAuto(d.distanza)) min in auto"),
            CPInformationItem(title: "Indirizzo", detail: Logica.indirizzo(imp) + (imp.autostrada ? " · Autostrada" : ""))
        ]
        for riga in Logica.tabellaPrezzi(imp) {
            var parti: [String] = []
            if let p = riga.prezzoSelf { parti.append("self \(Logica.formattaPrezzo(p))") }
            if let p = riga.prezzoServito { parti.append("servito \(Logica.formattaPrezzo(p))") }
            righe.append(CPInformationItem(title: riga.nome, detail: parti.joined(separator: " · ")))
        }
        righe.append(CPInformationItem(title: "Prezzo comunicato", detail: Logica.quando(d.dataPrezzo)))

        let naviga = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(verso: d) }
        }
        let sullaMappa = CPTextButton(title: "Mappa", textStyle: .normal) { [weak self] _ in
            Task { @MainActor in self?.apriMappa() }
        }
        let dettagli = CPInformationTemplate(title: Logica.titolo(imp), layout: .leading,
                                             items: Array(righe.prefix(10)), actions: [naviga, sullaMappa])
        sopraElenco(dettagli)
    }

    /// Apre Mappe di Apple sul cruscotto con il percorso verso il distributore.
    private func naviga(verso d: Distributore) {
        guard let url = URL(string: "maps://?daddr=\(d.impianto.lat),\(d.impianto.lon)&dirflg=d") else { return }
        scena.open(url, options: nil, completionHandler: nil)
    }

    // MARK: Pagina Elenco (la prima) e pagine sopra

    /// Fueling: CarPlay accetta al massimo 3 schermate una sopra l'altra, compresa «Cosa cerchi?»,
    /// altrimenti chiude l'app. Quindi «Cosa cerchi?» › Elenco › una sola fra Mappa, Scelte e Tutti i prezzi.
    private func apriMappa() {
        guard controller.topTemplate !== mappa else { return }
        sopraElenco(mappa)
    }

    /// Apre la schermata come terza, sopra l'Elenco, togliendo prima quella che c'era.
    private func sopraElenco(_ t: CPTemplate) {
        if controller.topTemplate === elenco {
            controller.pushTemplate(t, animated: true, completion: nil)
        } else {
            controller.pop(to: elenco, animated: false) { [weak self] _, _ in
                Task { @MainActor in self?.controller.pushTemplate(t, animated: true, completion: nil) }
            }
        }
    }

    /// Tutti i distributori trovati, dal più economico, con lo stesso numero e colore dei segnaposti.
    private func aggiornaElenco() {
        guard let elenco else { return }
        let massimo = min(righeElenco, CPListTemplate.maximumItemCount - 1)
        let righe = listaAttuale.filter { $0.prezzo != nil }.prefix(massimo).enumerated().map { i, d -> CPListItem in
            let imp = d.impianto
            let dove: String
            if let km = percorso?.km[imp.id] {
                dove = "km \(Int(km.rounded())) del percorso · \(Logica.formattaDistanza(d.distanza)) dalla strada"
            } else {
                dove = Logica.formattaDistanza(d.distanza)
            }
            let riga = CPListItem(text: "\(Logica.formattaPrezzo(d.prezzo)) € · \(Logica.titolo(imp))",
                                  detailText: "\(dove) · \(Logica.indirizzo(imp))",
                                  image: Disegni.numero(i + 1, colore: Disegni.colore(d.fascia)))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.mostraDettagli(d)
                    fatto()
                }
            }
            return riga
        }
        let dove = percorso.map { "sul percorso verso \($0.nome)" } ?? "qui vicino"
        elenco.emptyViewTitleVariants = ["Nessun prezzo \(Preferenze.attuali.descrizione.lowercased()) \(dove)"]
        let titolo = percorso.map { "Verso \($0.nome) · \(Preferenze.attuali.descrizione) · dal più economico" }
            ?? "\(Preferenze.attuali.descrizione) · dal più economico"
        elenco.updateSections([rigaPercorso(), CPListSection(items: righe, header: titolo, sectionIndexTitle: nil)])
    }

    // MARK: Lungo il percorso

    /// Prima riga dell'Elenco: «Lungo il percorso» apre la ricerca della destinazione; con un percorso
    /// attivo, toccandola si torna ai distributori vicini.
    private func rigaPercorso() -> CPListSection {
        let riga: CPListItem
        if let percorso {
            riga = CPListItem(text: "✕ Esci dal percorso verso \(percorso.nome)",
                              detailText: "Torna ai distributori vicini", image: UIImage(systemName: "xmark.circle"))
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.esciDalPercorso()
                    fatto()
                }
            }
        } else {
            riga = CPListItem(text: "Lungo il percorso", detailText: "Dove vai? I distributori sulla strada",
                              image: UIImage(systemName: "arrow.triangle.turn.up.right.diamond"))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    if let self { self.sopraElenco(self.ricerca) }
                    fatto()
                }
            }
        }
        return CPListSection(items: [riga])
    }

    private func esciDalPercorso() {
        calcoloPercorso?.cancel()
        percorso = nil
        sceltoD = nil
        if let primo = distributori.first(where: { $0.prezzo != nil }) { mettiSullaMappa(primo) }
        aggiornaElenco()
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                                    completionHandler: @escaping ([CPListItem]) -> Void) {
        Task { @MainActor in completionHandler(await self.luoghi(searchText)) }
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                                    completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            if let luogo = item.userInfo as? MKMapItem { self.percorsoVerso(luogo) }
            completionHandler()
        }
    }

    /// Destinazioni trovate con le mappe di Apple, preferendo quelle vicine.
    private func luoghi(_ testo: String) async -> [CPListItem] {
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

    /// Calcola il percorso in auto (Mappe di Apple) e mette nell'Elenco i distributori lungo la strada,
    /// come RicercaComando.sulPercorso del comando Siri: prima entro la distanza scelta nell'app, poi fino a 5 km.
    private func percorsoVerso(_ luogo: MKMapItem) {
        let nome = luogo.name ?? "destinazione"
        controller.pop(to: elenco, animated: true, completion: nil)
        guard let qui = Posizione.condivisa.ultima else {
            avviso("Posizione non disponibile")
            return
        }
        elenco.updateSections([rigaPercorso()])
        elenco.emptyViewTitleVariants = ["Cerco i distributori verso \(nome)…"]
        calcoloPercorso?.cancel()
        calcoloPercorso = Task { [weak self] in
            let richiesta = MKDirections.Request()
            richiesta.source = MKMapItem(placemark: MKPlacemark(coordinate: qui.coordinate))
            richiesta.destination = luogo
            richiesta.transportType = .automobile
            if Preferenze.evitaAutostrade { richiesta.highwayPreference = .avoid }
            guard let strada = try? await MKDirections(request: richiesta).calculate().routes.first else {
                self?.fallito("Non riesco a calcolare il percorso verso \(nome)")
                return
            }
            let linea = strada.polyline
            var coordinate = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: linea.pointCount)
            linea.getCoordinates(&coordinate, range: NSRange(location: 0, length: linea.pointCount))
            let tracciato = Percorso(coordinate.map { Percorso.Punto(lat: $0.latitude, lon: $0.longitude) })
            let pref = Preferenze.attuali
            let marchi = Preferenze.marchi
            let fascia = Preferenze.fasciaPercorso
            for f in [fascia, 2000, 5000].filter({ $0 >= fascia }) {
                guard let impianti = try? await ArchivioPrezzi.condiviso.impianti(scegli: { passo in
                    tracciato.tessere(fascia: f, passo: passo)
                }) else {
                    self?.fallito("Prezzi non raggiungibili")
                    return
                }
                guard let self, !Task.isCancelled else { return }
                let lungo = tracciato.distributori(impianti, fascia: f, carburante: pref.carburante, modo: pref.modo)
                    .filter { marchi == nil || marchi!.contains(Logica.gruppoMarchio($0.d.impianto.bandiera)) }
                if lungo.contains(where: { $0.d.prezzo != nil }) {
                    var km: [String: Double] = [:]
                    for x in lungo { km[x.d.impianto.id] = x.km }
                    self.percorso = PercorsoAttivo(nome: nome, lista: Logica.ordinaPerPrezzo(lungo.map(\.d)), km: km)
                    self.sceltoD = nil
                    if let primo = self.listaAttuale.first(where: { $0.prezzo != nil }) { self.mettiSullaMappa(primo) }
                    self.aggiornaElenco()
                    return
                }
            }
            self?.fallito("Lungo la strada verso \(nome) non trovo distributori con il prezzo")
        }
    }

    private func fallito(_ testo: String) {
        guard !Task.isCancelled else { return }
        percorso = nil
        aggiornaElenco()
        avviso(testo)
    }

    // MARK: Pagina Scelte

    private func apriImpostazioni() {
        aggiornaImpostazioni()
        guard controller.topTemplate !== impostazioni else { return }
        sopraElenco(impostazioni)
    }

    private func aggiornaImpostazioni() {
        let pref = Preferenze.attuali
        let carburanti = Carburante.allCases.map { c in
            voceScelta(c.nome, attiva: pref.carburante == c) { $0.carburante = c }
        }
        let modi = Modo.allCases.map { m in
            voceScelta(m.nome, attiva: pref.modo == m) { $0.modo = m }
        }
        let raggi = Preferenze.raggiDisponibili.map { r in
            voceScelta("Entro \(Logica.formattaDistanza(r))", attiva: pref.raggioMetri == r) { $0.raggioMetri = r }
        }
        impostazioni.updateSections([
            CPListSection(items: carburanti, header: "Carburante", sectionIndexTitle: nil),
            CPListSection(items: modi, header: "Rifornimento", sectionIndexTitle: nil),
            CPListSection(items: raggi, header: "Raggio di ricerca", sectionIndexTitle: nil)
        ])
    }

    private func voceScelta(_ testo: String, attiva: Bool, cambia: @escaping (inout Preferenze) -> Void) -> CPListItem {
        let voce = CPListItem(text: testo, detailText: nil, image: Disegni.spunta(attiva))
        voce.handler = { [weak self] _, fatto in
            Task { @MainActor in
                var pref = Preferenze.attuali
                cambia(&pref)
                Preferenze.attuali = pref
                self?.preferenzeCambiate()
                fatto()
            }
        }
        return voce
    }

    private func preferenzeCambiate() {
        aggiornaImpostazioni()
        aggiornaElenco()
        mappa.title = titoloSezione()
        if seguiPosizione, let qui = Posizione.condivisa.ultima {
            carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
        } else if let centro = centroRicerca {
            carica(attorno: centro, raggio: Preferenze.attuali.raggioMetri)
        }
    }
}
