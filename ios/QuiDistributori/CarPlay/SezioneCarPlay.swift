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
    /// Per «Più vicino», «€ Più basso» e la legenda delle fasce
    var distanza: Double = 0
    var prezzo: Double? = nil
    var fascia: Fascia = .nd
}

/// Base delle sezioni Parcheggi e Colonnine su CarPlay, come Distributori: tre pagine in fila aperte sopra
/// «Cosa cerchi?», Mappa › Elenco › Scelte. La freccia ‹ torna alla pagina prima, il pulsante in alto a destra
/// va alla pagina dopo. Niente schede (con iOS 26 nascondono i pulsanti in testata).
/// Mappa con al massimo 6 punti numerati; il titolo del riquadro è la legenda dei colori, le righe sono corte.
/// In testata «Più vicino» (e «€ Più basso» se la sezione ha i prezzi). Segue la posizione e ricarica quando
/// ti sposti o cambi le scelte.
@MainActor
class SezioneCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate {
    let scena: CPTemplateApplicationScene
    let controller: CPInterfaceController
    private var mappa: CPPointOfInterestTemplate!
    private var elenco: CPListTemplate!
    private(set) var scelte: CPListTemplate!
    /// Tutti i punti trovati (la mappa ne mostra al massimo 6)
    private var trovati: [PuntoVicino] = []
    private var mostrati: [PuntoVicino] = []
    private var messaggioVuoto = ""
    private var osservatore: UUID?
    private var caricamento: Task<Void, Never>?
    private var centroRicerca: CLLocation?

    // Da riempire nelle sottoclassi
    var titolo: String { "" }
    /// «Parcheggi», «Colonnine»: titolo delle pagine Elenco e Scelte
    var nomeSezione: String { "" }
    /// true: in testata anche «€ Più basso»
    var conPiuBasso: Bool { false }
    /// Prezzo scritto nella legenda («49 c»)
    func prezzoLegenda(_ p: Double) -> String { Logica.formattaPrezzo(p) }
    /// Punti sulla mappa: pochi, perché CarPlay raggruppa quelli vicini in cerchi numerati.
    var puntiSullaMappa: Int { 6 }
    var ricaricaDopoMetri: Double { 300 }
    var testoSenzaPosizione: String { "" }
    var testoErrore: String { "Dati non raggiungibili" }
    /// Scarica i punti attorno al centro; il testo è il messaggio da mostrare se non ce ne sono.
    func carica(lat: Double, lon: Double) async throws -> ([PuntoVicino], String) { ([], "") }
    func sezioniScelte() -> [CPListSection] { [] }

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    /// «Parcheggi gratuiti», «Colonnine · Veloci»: il nome della sezione con le scelte, come la testata dell'app.
    private var titoloMappa: String { titolo }

    /// Titolo del riquadro della mappa: la legenda dei colori. Di base le tre fasce di prezzo
    /// («🟢 ≤ 49 c  🟡 ≤ 69 c  🔴 oltre»); senza fasce il titolo della sezione.
    func legenda(_ punti: [PuntoVicino]) -> String {
        let conPrezzo = punti.filter { $0.prezzo != nil }
        let maxVerde = conPrezzo.filter { $0.fascia == .economico }.compactMap(\.prezzo).max()
        let maxGiallo = conPrezzo.filter { $0.fascia == .medio }.compactMap(\.prezzo).max()
        var parti: [String] = []
        if let maxVerde { parti.append("🟢≤\(prezzoLegenda(maxVerde))") }
        if let maxGiallo { parti.append("🟡≤\(prezzoLegenda(maxGiallo))") }
        if conPrezzo.contains(where: { $0.fascia == .caro }) { parti.append("🔴>") }
        return parti.count < 2 ? titoloMappa : parti.joined(separator: " ")
    }

    func avvia() {
        mappa = CPPointOfInterestTemplate(title: titoloMappa, pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self
        var pulsanti: [CPBarButton] = []
        if conPiuBasso {
            pulsanti.append(CPBarButton(title: "€ Più basso") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: false) }
            })
        }
        pulsanti.append(CPBarButton(title: "Più vicino") { [weak self] _ in
            Task { @MainActor in self?.scegli(piuVicino: true) }
        })
        mappa.leadingNavigationBarButtons = pulsanti
        mappa.trailingNavigationBarButtons = [CPBarButton(title: "Elenco ›") { [weak self] _ in
            Task { @MainActor in self?.apriElenco() }
        }]

        elenco = CPListTemplate(title: nomeSezione, sections: [])
        elenco.trailingNavigationBarButtons = [CPBarButton(title: "Scelte ›") { [weak self] _ in
            Task { @MainActor in self?.apriScelte() }
        }]
        scelte = CPListTemplate(title: "Scelte · \(nomeSezione)", sections: [])
        scelte.updateSections(sezioniScelte())

        controller.pushTemplate(mappa, animated: true, completion: nil)
        osservatore = Posizione.condivisa.osserva { [weak self] in self?.posizioneCambiata() }
        posizioneCambiata()
    }

    /// CarPlay (Fueling) accetta al massimo 3 schermate una sopra l'altra, altrimenti l'app si chiude:
    /// Elenco, Scelte e Dettagli sono tutte la terza, sopra la Mappa. Si toglie quella che c'era e si apre la nuova.
    private func sopraLaMappa(_ t: CPTemplate) {
        if controller.topTemplate === mappa {
            controller.pushTemplate(t, animated: true, completion: nil)
        } else {
            controller.pop(to: mappa, animated: false) { [weak self] _, _ in
                Task { @MainActor in self?.controller.pushTemplate(t, animated: true, completion: nil) }
            }
        }
    }

    private func apriElenco() {
        aggiornaElenco()
        guard controller.topTemplate !== elenco else { return }
        sopraLaMappa(elenco)
    }

    private func apriScelte() {
        scelte.updateSections(sezioniScelte())
        guard controller.topTemplate !== scelte else { return }
        sopraLaMappa(scelte)
    }

    /// Tocco su una riga dell'Elenco: torna alla Mappa con quel punto selezionato (si apre la sua scheda).
    private func mostraSullaMappa(_ p: PuntoVicino) {
        controller.pop(to: mappa, animated: true) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                var lista = self.mostrati
                if !lista.contains(where: { $0.lat == p.lat && $0.lon == p.lon }) {
                    lista.insert(p, at: 0)
                    if lista.count > self.puntiSullaMappa { lista.removeLast() }
                }
                self.mostraPunti(lista, selezionato: lista.firstIndex { $0.lat == p.lat && $0.lon == p.lon })
            }
        }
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

    /// Ricarica attorno alla posizione attuale (scelte cambiate).
    func ricarica() {
        centroRicerca = nil
        scelte.updateSections(sezioniScelte())
        mappa.title = titoloMappa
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
        trovati = punti
        messaggioVuoto = vuoto
        mappa.title = punti.isEmpty ? vuoto : legenda(punti)
        mostraPunti(Array(punti.prefix(puntiSullaMappa)), selezionato: nil)
        aggiornaElenco()
    }

    private func mostraPunti(_ punti: [PuntoVicino], selezionato: Int?) {
        mostrati = punti
        mappa.setPointsOfInterest(punti.enumerated().map { i, p in
            puntoDiInteresse(p, numero: i + 1, evidenziato: i == selezionato)
        }, selectedIndex: selezionato ?? NSNotFound)
    }

    /// «Più vicino» e «€ Più basso»: il punto scelto va al numero 1, evidenziato, e si apre la sua scheda.
    private func scegli(piuVicino: Bool) {
        let scelto = piuVicino ? trovati.min { $0.distanza < $1.distanza }
                               : trovati.filter { $0.prezzo != nil }.min { $0.prezzo! < $1.prezzo! }
        guard let scelto else { return }
        var lista = mostrati.filter { !($0.lat == scelto.lat && $0.lon == scelto.lon) }
        lista.insert(scelto, at: 0)
        if lista.count > puntiSullaMappa { lista.removeLast() }
        mostraPunti(lista, selezionato: 0)
    }

    /// Pagina Elenco: tutti i punti trovati, con lo stesso numero e colore dei segnaposti.
    private func aggiornaElenco() {
        guard let elenco else { return }
        let massimo = min(12, CPListTemplate.maximumItemCount)
        let righe = trovati.prefix(massimo).enumerated().map { i, p -> CPListItem in
            let riga = CPListItem(text: p.titolo, detailText: p.testoElenco, image: Disegni.numero(i + 1, colore: p.colore))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.mostraSullaMappa(p)
                    fatto()
                }
            }
            return riga
        }
        elenco.emptyViewTitleVariants = [messaggioVuoto.isEmpty ? "Cerco…" : messaggioVuoto]
        elenco.updateSections([CPListSection(items: righe, header: titoloMappa, sectionIndexTitle: nil)])
    }

    /// Senza l'elenco, i messaggi vanno nel titolo della mappa.
    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        mappa?.title = titolo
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
    override var nomeSezione: String { "Colonnine" }
    override var conPiuBasso: Bool { true }
    override func prezzoLegenda(_ p: Double) -> String { "\(Colonnine.centesimi(p)) c" }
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
    /// Qui i colori non sono fasce di prezzo ma tipi di parcheggio
    override func legenda(_ punti: [PuntoVicino]) -> String { "🟢 libero 🔵 gratis 🟡 €" }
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
                    etichetta: "L", colore: Self.verde, lat: s.lat, lon: s.lon, dettagli: [], conDettagli: false,
                    distanza: s.distanza)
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
